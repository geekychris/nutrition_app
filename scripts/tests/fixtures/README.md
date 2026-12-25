# `devicectl` JSON fixtures

Taken from `xcrun devicectl` 699.4 (`jsonVersion` 6) and trimmed: capabilities, CPU types,
software versions and local paths are removed.

| File | Origin |
|------|--------|
| `list_simulators_only.json` | Recorded (`list devices`, simulators only) |
| `apps_absent.json` | Recorded (`device info apps`, against a simulator without the app) |
| `apps_failed.json` | Recorded (`device info apps`, unknown device) |
| `apps_installed.json` | Derived: the recorded app entry shape with fields edited. The test stub replaces `BUILD_NUMBER` |
| other `list_*.json` | Derived: a recorded simulator entry edited to look like a physical phone |

No phone was paired when these were made, so the physical-device values (`fidelity`,
`udid`, `tunnelState`/`state`, `pairingState`, `developerModeStatus`) are **unverified**
until the first real run.
