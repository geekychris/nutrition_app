#!/usr/bin/env python3
"""JSON, plist and log reading for scripts/install_device.sh.

pick LIST_JSON WANT                    print "udid<TAB>name" of the phone to install on
verify APPS_JSON PLIST BUNDLE_ID STAMP print "version<TAB>build" if the phone has this build
classify build|install LOG             explain a failed build or install

Errors go to stderr; the exit code says which (table in scripts/README.md).
"""
import json
import plistlib
import re
import sys

OTHER = 1
NO_PHONE = 10
SEVERAL = 11
LOCKED_OR_AWAY = 12
DEVELOPER_MODE = 13
KEYCHAIN = 14
SIGNING = 15
HEALTHKIT = 16
PROVISIONING = 17
BUILD = 18
INSTALL = 19
VERIFY = 20


def fail(code, message):
    print("install_device: " + message, file=sys.stderr)
    sys.exit(code)


def load(path, code):
    """A devicectl --json-output file whose command succeeded."""
    try:
        with open(path) as f:
            data = json.load(f)
        outcome = data["info"]["outcome"]
        result = data["result"] if outcome == "success" else None
    except (OSError, ValueError, KeyError, TypeError) as e:
        fail(code, "cannot read devicectl output %s: %s" % (path, e))
    if outcome != "success":
        fail(code, "devicectl reported outcome '%s' (%s)" % (outcome, path))
    return result


def get(record, *paths):
    """The first of the dotted paths that has a value: new devicectl keys first, then old."""
    for path in paths:
        value = record
        for key in path.split("."):
            value = value.get(key) if isinstance(value, dict) else None
        if value is not None:
            return value
    return None


def device(record):
    return {
        "reality": get(record, "properties.hardware.fidelity", "properties.hardware.reality",
                       "hardwareProperties.reality"),
        "platform": get(record, "properties.hardware.platform", "hardwareProperties.platform"),
        "kind": get(record, "properties.hardware.deviceType", "hardwareProperties.deviceType"),
        "udid": get(record, "properties.hardware.udid", "hardwareProperties.udid"),
        "id": record.get("identifier") or "",
        "name": get(record, "properties.state.name", "deviceProperties.name") or "",
        "paired": get(record, "properties.connection.pairingState",
                      "connectionProperties.pairingState") == "paired",
        # "disconnected" is normal for a reachable Wi-Fi phone: the tunnel opens on use.
        "away": get(record, "properties.connection.state",
                    "connectionProperties.tunnelState") == "unavailable",
        "developer_mode_off": get(record, "properties.state.developerModeStatus",
                                  "deviceProperties.developerModeStatus") == "disabled",
    }


def listing(devices):
    return "".join("\n  %s  udid %s%s" % (d["name"], d["udid"], "  (unavailable)" if d["away"] else "")
                   for d in devices) or "\n  (none)"


def plain(name):
    """iOS puts a typographic apostrophe in "Name's iPhone"; people type the plain one."""
    return name.replace("\u2019", "'")


def pick(path, want):
    records = load(path, OTHER).get("devices") or []
    devices = [device(r) for r in records]
    devices = [d for d in devices if d["reality"] == "physical" and d["platform"] == "iOS"
               and d["kind"] in ("iPhone", "iPad") and d["udid"]]
    pair_first = ("Pair it with this Mac by cable, tap Trust, and turn on 'Connect via network' "
                  "in Xcode > Window > Devices and Simulators.")
    away = ("Unlock the phone, keep it awake and on the same network as this Mac, "
            "then run this again.")
    if want:
        matches = [d for d in devices
                   if want.lower() in (d["udid"].lower(), d["id"].lower()) 
                   or plain(want) == plain(d["name"])]
        if not matches:
            fail(NO_PHONE, "no device matches '%s'. Devices seen:%s" % (want, listing(devices)))
        if len(matches) > 1:
            fail(SEVERAL, "several devices match '%s'; use the udid:%s" % (want, listing(matches)))
        chosen = matches[0]
        if not chosen["paired"]:
            fail(NO_PHONE, "%s is not paired. %s" % (chosen["name"], pair_first))
    else:
        paired = [d for d in devices if d["kind"] == "iPhone" and d["paired"]]
        if not paired:
            fail(NO_PHONE, "no paired iPhone. " + pair_first)
        ready = [d for d in paired if not d["away"]]
        if not ready:
            fail(LOCKED_OR_AWAY, "the phone is not reachable:%s\n%s" % (listing(paired), away))
        if len(ready) > 1:
            fail(SEVERAL, "several iPhones are available; name one (argument or DEVICE_ID, "
                          "as name or udid):%s" % listing(ready))
        chosen = ready[0]
    if chosen["away"]:
        fail(LOCKED_OR_AWAY, "%s is not reachable. %s" % (chosen["name"], away))
    if chosen["developer_mode_off"]:
        fail(DEVELOPER_MODE, "Developer Mode is off on %s: turn it on in Settings > Privacy & "
                             "Security > Developer Mode." % chosen["name"])
    print("%s\t%s" % (chosen["udid"], chosen["name"]))


def verify(apps_path, plist_path, bundle_id, stamp):
    try:
        with open(plist_path, "rb") as f:
            built = plistlib.load(f)
        version = built["CFBundleShortVersionString"]
        build = built["CFBundleVersion"]
    except Exception as e:  # plistlib raises several unrelated types
        fail(VERIFY, "cannot read the built app's Info.plist: %s" % e)
    if build != stamp:
        fail(VERIFY, "the built app has build number %s, not %s" % (build, stamp))
    apps = load(apps_path, VERIFY).get("apps") or []
    found = [a for a in apps if a.get("bundleIdentifier") == bundle_id]
    if not found:
        fail(VERIFY, "%s is not on the phone after the install" % bundle_id)
    have = (found[0].get("version"), found[0].get("bundleVersion"))
    if have != (version, build):
        fail(VERIFY, "the phone has version %s (build %s), expected %s (build %s)"
             % (have + (version, build)))
    print("%s\t%s" % (version, build))


# First match wins. Only an error line that names HealthKit blames HealthKit: the app has
# other entitlements that a profile can lack.
RULES = (
    (KEYCHAIN, r"errSecInternalComponent|errSecInteractionNotAllowed|User interaction is not allowed",
     "codesign could not use the signing key: the login keychain is locked, or this user "
     "(the Jenkins agent) may not use the key. Unlock the keychain and allow codesign."),
    (HEALTHKIT, r"error:.*provisioning profile.*(HealthKit|com\.apple\.developer\.healthkit)",
     "the provisioning profile does not allow HealthKit: enable HealthKit for "
     "com.hitorro.NutritionTracker in the Apple Developer account, then run this again."),
    (DEVELOPER_MODE, r"Developer Mode (is )?disabled|enable Developer Mode",
     "Developer Mode is off: turn it on in Settings > Privacy & Security > Developer Mode."),
    (LOCKED_OR_AWAY, r"device is locked|device was locked|Unlock .* to (continue|proceed)|DeviceLocked"
                     r"|Unable to find a (destination|device) matching|specified device was not found",
     "the phone is locked or away: unlock it, keep it on the same network and run this again. "
     "If Xcode gives another reason above (such as an iOS version it cannot build for), fix that."),
    (SIGNING, r"No signing certificate|No Accounts|No Account for Team|no signing identity",
     "no usable signing identity or Xcode account for the project's team: add the account in "
     "Xcode > Settings > Accounts and create an Apple Development certificate."),
    (PROVISIONING, r"error:.*(provisioning profile|No profiles for)",
     "provisioning failed; see Xcode's message above."),
)


def classify(stage, log_path):
    with open(log_path, errors="replace") as f:
        lines = f.read().splitlines()
    text = "\n".join(lines)
    errors = [l for l in lines if "error" in l.lower()]
    shown = errors[-10:] or lines[-10:]
    print("\n".join(shown), file=sys.stderr)
    see = " Full log: %s" % log_path
    # A compile error prints source lines, which may contain any of the phrases below.
    if stage == "build" and re.search(r"\.swift:\d+:\d+: error:", text):
        fail(BUILD, "the app did not compile." + see)
    if stage == "install" and re.search(
            r"MismatchedApplicationIdentifierEntitlement|application-identifier entitlement"
            r"|signatures? (do not|don't) match", text, re.I):
        fail(INSTALL, "the app on the phone was signed by another team. Do NOT delete the app from "
                      "the phone: that erases its data; sign with the same team instead." + see)
    for code, pattern, message in RULES:
        if re.search(pattern, text, re.I | re.M):
            fail(code, message + see)
    fail(BUILD if stage == "build" else INSTALL, "the %s failed.%s" % (stage, see))


def main(argv):
    commands = {"pick": (pick, 2), "verify": (verify, 4), "classify": (classify, 2)}
    if not argv or argv[0] not in commands or len(argv) - 1 != commands[argv[0]][1]:
        fail(2, "usage: install_device.py pick|verify|classify ...")
    commands[argv[0]][0](*argv[1:])


if __name__ == "__main__":
    main(sys.argv[1:])
