# Deployment Scripts - Quick Reference

This directory contains helper scripts for building, deploying, and extending the Nutrition Tracker app.

## Scripts Overview

| Script | Purpose | When to Use |
|--------|---------|-------------|
| `archive_and_export.sh` | Archive app for distribution | Before uploading to App Store/TestFlight |
| `export_adhoc.sh` | Export IPA for ad hoc distribution | Sharing with specific devices |
| `install_device.sh` | Build, install on your iPhone and check the installed version | Putting the app on your phone, by Wi-Fi or cable |
| `increment_build.sh` | Increment build number | Before each new release |
| `add_nutrition_data.py` | Add nutrition data from CSV | Extending the food/drink database |

## CI gate

`ci-xcode.sh` runs the unit tests, then builds the Release configuration and fails if the
debug-only Scenario Lab (`NutritionTracker/ScenarioLab/`) or its `*.scenario.json` files are in
the Release app. A new built-in scenario means updating the file count in the script.

The UI tests are opt-in: `XCODE_TESTS=ui bash scripts/ci-xcode.sh` runs only them and
`XCODE_TESTS=all` runs everything. By default (`unit`) they are skipped.

Before that it checks the syntax of the shell scripts and runs the tests of `install_device.sh`
(`python3 -m unittest discover -s scripts/tests`), which need no phone. The Xcode lock that both
scripts use is in `xcode-lock.sh`.

## Usage

### 1. Archive for Distribution

Creates an archive for TestFlight or App Store submission.

```bash
./scripts/archive_and_export.sh
```

**Output**: `build/NutritionTracker.xcarchive`

**Next Steps**:
1. Open Xcode → Window → Organizer
2. Select the archive
3. Click "Distribute App"
4. Choose distribution method

### 2. Export Ad Hoc IPA

Exports an IPA file for installing on specific devices (requires registered UDIDs).

```bash
# First, create an archive
./scripts/archive_and_export.sh

# Then export the IPA
./scripts/export_adhoc.sh
```

**Prerequisites**:
- Apple Developer Program membership
- Devices registered in Apple Developer Portal
- Update YOUR_TEAM_ID in the script

**Output**: `build/adhoc/NutritionTracker.ipa`

**Distribution**:
- Share IPA file with testers
- Install via Finder (Mac) or Apple Configurator

### 3. Install on Your iPhone

Builds the app signed for your phone, installs it over the existing app (Wi-Fi or cable) and
reads the version and build number back from the phone. It prints `SUCCESS` only if they match
the build it just made.

```bash
./scripts/install_device.sh                      # the only available paired iPhone
./scripts/install_device.sh "My iPhone"          # by name or udid
DEVICE_ID="My iPhone" ./scripts/install_device.sh
CONFIGURATION=Debug ./scripts/install_device.sh  # default: Release
```

`xcrun devicectl list devices` shows the names. With several iPhones available and none named,
the script lists them and stops. An iPad is used only when named.

**One-time setup** (on the Mac that installs, `m1`):
1. Connect the phone by cable and tap **Trust** on it
2. Turn on Settings → Privacy & Security → **Developer Mode**
3. In Xcode → Window → Devices and Simulators, select the phone and tick **Connect via network**
4. In Xcode → Settings → Accounts, sign in with an account of the project's team and create an
   **Apple Development** certificate, for the user that runs the script (for Jenkins, the agent
   user, whose keychain must let `codesign` use the key without a prompt)
5. In the Apple Developer account, enable **HealthKit** for `com.hitorro.NutritionTracker`

**Your data**: the script installs over the app and never removes it. Do not delete the app
from the phone to fix a signing error: that erases the meals and everything else it stored.

Each install gets the current time as its build number (the project file is not changed).

| Exit code | Meaning |
|-----------|---------|
| 0 | Installed, and the phone reports this version and build |
| 1 | Another failure (the device list failed, or the Xcode lock stayed held) |
| 2 | Wrong usage |
| 10 | No paired phone, or no device with that name |
| 11 | Several devices: name one |
| 12 | Phone locked or away |
| 13 | Developer Mode off |
| 14 | Keychain locked, or `codesign` may not use the key |
| 15 | No signing identity or Xcode account |
| 16 | The provisioning profile does not allow HealthKit |
| 17 | Another provisioning error |
| 18 | Build failed |
| 19 | Install failed |
| 20 | The phone does not report this version and build |

Logs are in `build/device-install/`.

**From Jenkins**: `Jenkinsfile.install` installs `main` from the `macos` agent, with an optional
`DEVICE_ID` parameter. Create a "Pipeline script from SCM" job with that script path and no
triggers; start it by hand or through the API. It is never run for a pull request.

**Not yet run on a phone**: the script is tested with recorded and derived `devicectl` output
only. The first real install is still to be done.

**Note**: Development builds expire:
- 7 days (free Apple ID)
- 1 year (paid Apple Developer account)

### 4. Increment Build Number

Automatically increment the app's build number before a new release.

```bash
./scripts/increment_build.sh
```

**When to use**:
- Before archiving for a new TestFlight build
- Before submitting to App Store
- When resubmitting after rejection

**Tip**: Commit the change to version control after incrementing.

### 5. Add Nutrition Data

Generate Swift code from CSV files to extend the nutrition database.

#### Create Sample CSV

```bash
# For foods
python3 scripts/add_nutrition_data.py --sample food

# For drinks
python3 scripts/add_nutrition_data.py --sample drink
```

This creates `sample_foods.csv` or `sample_drinks.csv` with example data.

#### Process CSV File

```bash
# For foods
python3 scripts/add_nutrition_data.py foods.csv --type food

# For drinks
python3 scripts/add_nutrition_data.py drinks.csv --type drink
```

**Output**: Swift code printed to console

**Next Steps**:
1. Copy the generated Swift code
2. Open `NutritionDatabase.swift`
3. Paste into the appropriate array (`foods` or `drinks`)
4. Build and test

#### CSV Format

**Foods** (foods.csv):
```csv
name,carbohydrates,protein,calories,category
Chicken Thigh,0.0,18.0,209,Protein
Broccoli,7.0,2.8,34,Vegetables
```

**Drinks** (drinks.csv):
```csv
name,carbohydrates,protein,calories,category,is_alcoholic
Green Tea,0.0,0.0,1,Tea,false
IPA Beer,5.0,0.7,60,Beer,true
```

## Common Workflows

### First-Time Device Testing

Do the one-time setup under [Install on Your iPhone](#3-install-on-your-iphone), then:

```bash
./scripts/install_device.sh
```

### Preparing for TestFlight

```bash
# Increment build number
./scripts/increment_build.sh

# Archive the app
./scripts/archive_and_export.sh

# Then use Xcode Organizer to upload
```

### Distributing to Beta Testers (Ad Hoc)

```bash
# Register device UDIDs in Apple Developer Portal first
# Edit export_adhoc.sh to set your Team ID

# Archive
./scripts/archive_and_export.sh

# Export IPA
./scripts/export_adhoc.sh

# Share build/adhoc/NutritionTracker.ipa with testers
```

### Adding New Foods

```bash
# Create a CSV file with nutrition data
cat > new_foods.csv << EOF
name,carbohydrates,protein,calories,category
Shrimp,0.2,24.0,99,Protein
Couscous,23.0,3.8,112,Carbs
EOF

# Generate Swift code
python3 scripts/add_nutrition_data.py new_foods.csv --type food

# Copy output and paste into NutritionDatabase.swift
```

## Troubleshooting

### Archive Script Fails

**Issue**: Code signing errors

**Solution**:
1. Open Xcode → Preferences → Accounts
2. Sign in with your Apple ID
3. Download signing certificates
4. Try again

### Export Ad Hoc Fails

**Issue**: "No matching provisioning profiles"

**Solution**:
1. Go to Apple Developer Portal
2. Register device UDIDs
3. Create/update ad hoc provisioning profile
4. Download and install in Xcode

### Install Device Fails

The script says what is wrong and exits with a code from the table in
[Install on Your iPhone](#3-install-on-your-iphone).

- **No paired phone** (10): pair it by cable and allow network connection
- **Locked or away** (12): unlock it and keep it on the same network as the Mac. Xcode also
  refuses a phone it cannot build for (such as a too-new iOS version): read its reason above
- **Developer Mode** (13): Settings → Privacy & Security → Developer Mode
- **Keychain** (14): unlock the login keychain of the user that runs the script, and allow
  `codesign` to use the signing key
- **Signing** (15, 17): check the account and certificate in Xcode → Settings → Accounts
- **HealthKit** (16): enable HealthKit for `com.hitorro.NutritionTracker` in the Apple
  Developer account

Never remove the app from the phone to get an install through: its data goes with it.

### Python Script Errors

**Issue**: "Missing required column"

**Solution**: Check your CSV has all required columns:
- Foods: `name`, `carbohydrates`, `protein`, `calories`, `category`
- Drinks: `name`, `carbohydrates`, `protein`, `calories`, `category`, `is_alcoholic`

**Issue**: "Invalid numeric value"

**Solution**: Ensure numeric values don't have text (except column headers)

## Tips

### Automation

Create a deployment script combining multiple steps:

```bash
#!/bin/bash
# deploy.sh
./scripts/increment_build.sh
./scripts/archive_and_export.sh
echo "✅ Ready for upload! Open Xcode Organizer."
```

### Version Control

Always commit changes after:
- Incrementing build number
- Adding nutrition data
- Modifying scripts

### Data Sources

For nutrition data:
- **USDA FoodData Central**: https://fdc.nal.usda.gov/
- **Nutritionix API**: https://www.nutritionix.com/business/api
- **Open Food Facts**: https://world.openfoodfacts.org/

### Batch Processing

To add many items:
1. Create spreadsheet with nutrition data
2. Export as CSV
3. Process with Python script
4. Paste all at once into NutritionDatabase.swift

## Requirements

- **macOS**: 13.0+
- **Xcode**: 15.0+
- **Python**: 3.6+ (for CSV script)
- **Bash**: Any recent version

## Support

For issues with scripts:
1. Check script has execute permissions: `chmod +x scripts/*.sh`
2. Verify you're in the project root directory
3. Check Xcode command line tools: `xcode-select --install`
4. See [DEVELOPER_GUIDE.md](../DEVELOPER_GUIDE.md) for more help

## Contributing

Improvements to scripts are welcome! Please:
1. Test thoroughly before submitting
2. Update this README with any changes
3. Keep scripts POSIX-compliant where possible
4. Add error handling for common failures
