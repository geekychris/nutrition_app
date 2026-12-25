"""Tests for scripts/install_device.sh with stubbed xcrun, xcodebuild and security.

No phone, keychain, Xcode build or real lock is touched: each test runs a copy of scripts/
in a temporary project with its own HOME and stubs first on PATH.
Run: python3 -m unittest discover -s scripts/tests
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parent.parent
FIXTURES = Path(__file__).resolve().parent / "fixtures"
PHONE_UDID = "00008000-000100000000001E"
PHONE_ID = "11111111-0000-0000-0000-000000000001"
SECOND_UDID = "00008000-000200000000001E"
BUNDLE_ID = "com.hitorro.NutritionTracker"
IDENTITY = '  1) EXAMPLE "Apple Development: Example Person (EXAMPLE)"\n     1 valid identities found\n'

# One stub serves xcrun, xcodebuild and security. It records each call and reads what to do
# from $STUB_DIR/config.json.
STUB = r'''
import json, os, plistlib, sys

stub_dir = os.environ["STUB_DIR"]
tool = os.path.basename(sys.argv[0])
args = sys.argv[1:]
with open(os.path.join(stub_dir, "config.json")) as f:
    config = json.load(f)
with open(os.path.join(stub_dir, "calls.jsonl"), "a") as f:
    f.write(json.dumps([tool] + args) + "\n")

def after(flag):
    return args[args.index(flag) + 1]

def built():
    return os.path.join(stub_dir, "built.plist")

if tool == "security":
    sys.stdout.write(config["identities"])
elif tool == "xcodebuild":
    sys.stdout.write(config["build_log"])
    if config["build_exit"] == 0 and config["build_makes_app"]:
        stamp = [a.split("=", 1)[1] for a in args if a.startswith("CURRENT_PROJECT_VERSION=")][0]
        app = os.path.join(after("-derivedDataPath"), "Build", "Products",
                           after("-configuration") + "-iphoneos", "NutritionTracker.app")
        os.makedirs(app, exist_ok=True)
        info = {"CFBundleShortVersionString": "1.0", "CFBundleVersion": stamp}
        for path in (os.path.join(app, "Info.plist"), built()):
            with open(path, "wb") as f:
                plistlib.dump(info, f)
    sys.exit(config["build_exit"])
elif args[:3] == ["devicectl", "list", "devices"]:
    with open(after("--json-output"), "w") as f:
        f.write(config["list_json"])
    sys.stderr.write(config["list_log"])
    sys.exit(config["list_exit"])
elif args[:4] == ["devicectl", "device", "install", "app"]:
    sys.stdout.write(config["install_log"])
    sys.exit(config["install_exit"])
elif args[:4] == ["devicectl", "device", "info", "apps"]:
    text = config["apps_json"]
    if os.path.exists(built()):
        with open(built(), "rb") as f:
            text = text.replace("BUILD_NUMBER", plistlib.load(f)["CFBundleVersion"])
    with open(after("--json-output"), "w") as f:
        f.write(text)
    sys.exit(config["apps_exit"])
else:
    sys.stderr.write("unexpected stub call: %s %s\n" % (tool, args))
    sys.exit(99)
'''


def fixture(name):
    return (FIXTURES / (name + ".json")).read_text()


class Result:
    def __init__(self, proc, calls):
        self.code = proc.returncode
        self.out = proc.stdout
        self.calls = calls

    def kinds(self):
        """The calls in order, as short names."""
        names = []
        for call in self.calls:
            if call[0] == "xcrun":
                names.append(" ".join(a for a in call[2:5] if not a.startswith("-")))
            else:
                names.append(call[0])
        return names

    def args_of(self, tool):
        return [c for c in self.calls if c[0] == tool]


class InstallDeviceTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name).resolve()
        self.project = root / "project"
        self.home = root / "home"
        self.stubs = root / "stubs"
        shutil.copytree(SCRIPTS, self.project / "scripts",
                        ignore=shutil.ignore_patterns("tests", "__pycache__"))
        self.home.mkdir()
        self.stubs.mkdir()
        for tool in ("xcrun", "xcodebuild", "security"):
            path = self.stubs / tool
            path.write_text("#!%s\n%s" % (sys.executable, STUB))
            path.chmod(0o755)
        self.lock = self.home / ".cloudstack-xcode.lock"

    def run_script(self, *argv, env=None, **config):
        settings = {
            "identities": IDENTITY,
            "list_json": fixture("list_one_phone"), "list_exit": 0, "list_log": "",
            "build_exit": 0, "build_log": "** BUILD SUCCEEDED **\n", "build_makes_app": True,
            "install_exit": 0, "install_log": "App installed:\n",
            "apps_json": fixture("apps_installed"), "apps_exit": 0,
        }
        unknown = set(config) - set(settings)
        self.assertFalse(unknown, "unknown stub settings")
        settings.update(config)
        (self.stubs / "config.json").write_text(json.dumps(settings))
        calls_file = self.stubs / "calls.jsonl"
        if calls_file.exists():
            calls_file.unlink()
        clean = {k: v for k, v in os.environ.items()
                 if not k.startswith("CWS_") and k not in ("DEVICE_ID", "CONFIGURATION", "BUILD_TAG")}
        clean.update(HOME=str(self.home), STUB_DIR=str(self.stubs),
                     PATH="%s:%s" % (self.stubs, os.environ["PATH"]))
        clean.update(env or {})
        proc = subprocess.run(
            ["bash", str(self.project / "scripts" / "install_device.sh"), *argv],
            env=clean, cwd=str(self.home), text=True, timeout=60,
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        calls = []
        if calls_file.exists():
            calls = [json.loads(line) for line in calls_file.read_text().splitlines()]
        return Result(proc, calls)

    def assertFailed(self, result, code, *, built=False):
        self.assertEqual(result.code, code, result.out)
        self.assertNotIn("SUCCESS", result.out)
        if not built:
            self.assertEqual(result.args_of("xcodebuild"), [], result.out)

    def destination(self, result):
        build = result.args_of("xcodebuild")[0]
        return build[build.index("-destination") + 1]

    def test_syntax(self):
        for name in ("install_device.sh", "xcode-lock.sh", "ci-xcode.sh"):
            proc = subprocess.run(["bash", "-n", str(SCRIPTS / name)],
                                  stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            self.assertEqual(proc.returncode, 0, proc.stdout)

    def test_success(self):
        result = self.run_script()
        self.assertEqual(result.code, 0, result.out)
        self.assertEqual(result.kinds(),
                         ["list devices", "security", "xcodebuild",
                          "device install app", "device info apps"])
        build = result.args_of("xcodebuild")[0]
        self.assertIn("-allowProvisioningUpdates", build)
        self.assertEqual(self.destination(result), "id=" + PHONE_UDID)
        self.assertEqual(build[build.index("-configuration") + 1], "Release")
        stamps = [a.split("=")[1] for a in build if a.startswith("CURRENT_PROJECT_VERSION=")]
        self.assertEqual(len(stamps), 1)
        self.assertTrue(stamps[0].isdigit())
        self.assertFalse([a for a in build if a.startswith(("DEVELOPMENT_TEAM", "CODE_SIGNING"))])
        self.assertNotIn("clean", build)
        for call in result.calls[-2:]:
            self.assertEqual(call[call.index("--device") + 1], PHONE_UDID)
        self.assertEqual(result.out.count("SUCCESS"), 1)
        self.assertIn("SUCCESS: installed version 1.0 (build %s) on Example iPhone" % stamps[0],
                      result.out)

    def test_configuration_override(self):
        result = self.run_script(env={"CONFIGURATION": "Debug"})
        self.assertEqual(result.code, 0, result.out)
        build = result.args_of("xcodebuild")[0]
        self.assertEqual(build[build.index("-configuration") + 1], "Debug")
        install = [c for c in result.calls if c[2:4] == ["device", "install"]][0]
        self.assertIn("Debug-iphoneos", install[-1])

    def test_usage(self):
        self.assertFailed(self.run_script("a", "b"), 2)
        self.assertFailed(self.run_script("-h"), 2)

    def test_no_paired_phone(self):
        for name in ("list_simulators_only", "list_unpaired"):
            with self.subTest(name):
                self.assertFailed(self.run_script(list_json=fixture(name)), 10)
        self.assertFailed(self.run_script("Example iPhone", list_json=fixture("list_unpaired")), 10)
        # A simulator cannot be named either.
        self.assertFailed(self.run_script("iPhone 18 Pro"), 10)

    def test_several_devices(self):
        result = self.run_script(list_json=fixture("list_two_phones"))
        self.assertFailed(result, 11)
        for text in ("Example iPhone", "Second iPhone", PHONE_UDID, SECOND_UDID):
            self.assertIn(text, result.out)

    def test_ipad_is_not_picked_unless_named(self):
        data = json.loads(fixture("list_two_phones"))
        pad = data["result"]["devices"][1]
        pad["properties"]["hardware"]["deviceType"] = "iPad"
        pad["hardwareProperties"]["deviceType"] = "iPad"
        listing = json.dumps(data)
        result = self.run_script(list_json=listing)
        self.assertEqual(result.code, 0, result.out)
        self.assertEqual(self.destination(result), "id=" + PHONE_UDID)
        result = self.run_script("Second iPhone", list_json=listing)
        self.assertEqual(self.destination(result), "id=" + SECOND_UDID)

    def test_named_device(self):
        two = fixture("list_two_phones")
        for want in ("Second iPhone", SECOND_UDID.lower(), PHONE_ID[:-1] + "2"):
            with self.subTest(want):
                for result in (self.run_script(want, list_json=two),
                               self.run_script(env={"DEVICE_ID": want}, list_json=two)):
                    self.assertEqual(result.code, 0, result.out)
                    self.assertEqual(self.destination(result), "id=" + SECOND_UDID)
        result = self.run_script("Example iPhone", env={"DEVICE_ID": "Second iPhone"}, list_json=two)
        self.assertEqual(self.destination(result), "id=" + PHONE_UDID)
        result = self.run_script(env={"DEVICE_ID": ""})
        self.assertEqual(result.code, 0, result.out)
        self.assertFailed(self.run_script("Nobody's iPhone", list_json=two), 10)

    def test_name_with_typographic_apostrophe(self):
        # iOS names a phone with U+2019; a keyboard or a Jenkins parameter gives U+0027.
        listing = fixture("list_one_phone").replace("Example iPhone", "Example\u2019s iPhone")
        for want in ("Example's iPhone", "Example\u2019s iPhone"):
            with self.subTest(want):
                result = self.run_script(want, list_json=listing)
                self.assertEqual(result.code, 0, result.out)
                self.assertEqual(self.destination(result), "id=" + PHONE_UDID)

    def test_old_json_keys_still_read(self):
        data = json.loads(fixture("list_one_phone"))
        for device in data["result"]["devices"]:
            del device["properties"]
        result = self.run_script(list_json=json.dumps(data))
        self.assertEqual(result.code, 0, result.out)
        self.assertEqual(self.destination(result), "id=" + PHONE_UDID)

    def test_availability(self):
        result = self.run_script(list_json=fixture("list_one_available_one_away"))
        self.assertEqual(result.code, 0, result.out)
        self.assertEqual(self.destination(result), "id=" + PHONE_UDID)
        away = fixture("list_phone_unavailable")
        self.assertFailed(self.run_script(list_json=away), 12)
        self.assertFailed(self.run_script("Example iPhone", list_json=away), 12)

    def test_developer_mode_off(self):
        for argv in ((), ("Example iPhone",)):
            result = self.run_script(*argv, list_json=fixture("list_devmode_off"))
            self.assertFailed(result, 13)
            self.assertIn("Developer Mode", result.out)

    def test_list_failure(self):
        cases = {
            "command fails": {"list_exit": 1, "list_log": "ERROR: CoreDeviceService unavailable\n"},
            "outcome failed": {"list_json": fixture("apps_failed")},
            "not JSON": {"list_json": "not json"},
        }
        for name, config in cases.items():
            with self.subTest(name):
                self.assertFailed(self.run_script(**config), 1)

    def test_no_identity(self):
        result = self.run_script(identities="     0 valid identities found\n")
        self.assertFailed(result, 15)
        self.assertIn("signing identity", result.out)

    def test_build_failures(self):
        profile = 'error: Provisioning profile "iOS Team Provisioning Profile: %s" ' % BUNDLE_ID
        # As Xcode prints it for a destination it cannot reach (exit 70).
        no_device = ("xcodebuild: error: Unable to find a device matching the provided destination "
                     "specifier:\n\t\t{ id:%s }\n\n\tThe requested device could not be found because "
                     "no available devices matched the request.\n" % PHONE_UDID)
        cases = [
            ("away", 12, no_device),
            ("away, developer mode", 13,
             no_device + "\t\t{ platform:iOS, name:Example iPhone, error:Developer Mode disabled }\n"),
            ("keychain", 14, "App.app: errSecInternalComponent\nCommand CodeSign failed\n"),
            ("healthkit capability", 16, profile + "doesn't include the HealthKit capability.\n"),
            ("personal team", 16,
             'error: Cannot create a iOS App Development provisioning profile for "%s". Personal '
             "development teams do not support the HealthKit capability.\n" % BUNDLE_ID),
            ("no account", 15, 'error: No Account for Team "EXAMPLE". Add a new account.\n'
                               "error: No profiles for '%s' were found\n" % BUNDLE_ID),
            ("locked", 12, "xcodebuild: error: Unable to find a destination matching the provided "
                           "destination specifier\n{ error:Example iPhone is busy: the device is locked }\n"),
            ("developer mode", 13, "xcodebuild: error: Unable to find a destination matching the "
                                   "provided destination specifier\n{ error:Developer Mode disabled }\n"),
            ("iCloud", 17, profile + "doesn't include the iCloud capability.\n"),
            ("compile", 18,
             "    com.apple.developer.healthkit = 1;\n"
             "/src/HealthKitReader.swift:3:1: error: cannot find 'x' in scope\n"
             "    // provisioning profile: the device is locked\n** BUILD FAILED **\n"),
        ]
        for name, code, log in cases:
            with self.subTest(name):
                result = self.run_script(build_exit=65, build_log=log)
                self.assertFailed(result, code, built=True)
                self.assertNotIn("device install app", result.kinds())
                self.assertFalse(self.lock.exists())
                advice = "\n".join(l for l in result.out.splitlines() if l.startswith("install_device:"))
                self.assertTrue(advice, result.out)
                self.assertEqual("HealthKit" in advice, code == 16, advice)

    def test_install_failure(self):
        cases = [
            ("other", 19, "ERROR: Failed to install the app on the device.\n"),
            ("locked", 12, "ERROR: The device is locked. (kAMDMobileImageMounterDeviceLocked)\n"),
            ("signature", 19, "ERROR: MismatchedApplicationIdentifierEntitlement\n"),
        ]
        for name, code, log in cases:
            with self.subTest(name):
                result = self.run_script(install_exit=1, install_log=log)
                self.assertFailed(result, code, built=True)
                self.assertNotIn("device info apps", result.kinds())
                self.assertEqual("Do NOT delete" in result.out, name == "signature", result.out)

    def test_version_readback(self):
        installed = fixture("apps_installed")
        cases = {
            "older build": {"apps_json": installed.replace("BUILD_NUMBER", "2")},
            "other version": {"apps_json": installed.replace('"version": "1.0"', '"version": "0.9"')},
            "app absent": {"apps_json": fixture("apps_absent")},
            "outcome failed": {"apps_json": fixture("apps_failed")},
            "command fails": {"apps_exit": 1},
        }
        for name, config in cases.items():
            with self.subTest(name):
                self.assertFailed(self.run_script(**config), 20, built=True)

    def test_stale_app_not_installed(self):
        app = self.project / "build/device-install/DerivedData/Build/Products/Release-iphoneos/NutritionTracker.app"
        app.mkdir(parents=True)
        (app / "Info.plist").write_text("stale")
        result = self.run_script(build_makes_app=False)
        self.assertFailed(result, 18, built=True)
        self.assertNotIn("device install app", result.kinds())

    def test_never_uninstalls(self):
        result = self.run_script()
        for call in result.calls:
            self.assertNotIn("uninstall", " ".join(call))
        for name in ("install_device.sh", "lib/install_device.py"):
            self.assertNotIn("uninstall", (SCRIPTS / name).read_text().lower(), name)

    def test_lock(self):
        self.lock.mkdir()
        holder = "id=other\npid=%d\nstart=0\n" % os.getpid()
        (self.lock / "holder").write_text(holder)
        result = self.run_script(env={"CWS_STAGE_TIMEOUT_SECONDS": "2"})
        self.assertFailed(result, 1)
        self.assertIn("timed out", result.out)
        self.assertEqual((self.lock / "holder").read_text(), holder)
        shutil.rmtree(self.lock)
        self.assertEqual(self.run_script().code, 0)
        self.assertFalse(self.lock.exists())
        self.assertNotEqual(self.run_script(build_exit=65).code, 0)
        self.assertFalse(self.lock.exists())


if __name__ == "__main__":
    unittest.main()
