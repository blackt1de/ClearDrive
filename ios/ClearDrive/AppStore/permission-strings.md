# Every permission string, and whether the copy is accurate

Source: `ios/ClearDrive/ClearDrive.xcodeproj/project.pbxproj` build settings (`INFOPLIST_KEY_*`, Debug and Release) and `ClearDrive-Info.plist`. Only the integrator edits those. This list says what to change.

## Strings that exist today

| Key | Current text | What the app does | Accurate? | Suggested text |
|---|---|---|---|---|
| `NSBluetoothAlwaysUsageDescription` | "ClearDrive uses Bluetooth to connect to your OBD-II adapter and read your car's trouble codes. It does not connect to anything else." | Scans for and connects to the user's ELM327 adapter (`OBDManager.swift`, CoreBluetooth central) | Accurate | As it is |
| `NSCameraUsageDescription` | "ClearDrive uses the camera to take a picture of your car and to read the VIN printed on it. The picture stays on your phone." | Car photo (`CarCamera.swift`) and live text reading of a VIN (`VINCamera.swift`) | Accurate | As it is |

"The picture stays on your phone" is true: neither the car photo nor the VIN picture is sent. The VIN text is sent to look the car up, and the string above says the picture is not sent, which is accurate.

**When the Bluetooth prompt appears.** `OBDManager` makes its `CBCentralManager` when an adapter is first looked for, not at launch. The first-run Bluetooth page or the adapter screen says why first.

Both strings are set in `project.pbxproj`, Debug and Release.

## Strings that do not exist, and whether one is needed

| Capability | In the app | String needed? |
|---|---|---|
| Photo library, picking a picture (`PhotosPicker`, car photo flow and VIN photo) | Yes | **No.** The system picker runs out of process and gives the app only the chosen picture |
| Saving to the photo library | No (`CarCamera.swift` says nothing is written) | No. If that ever changes, `NSPhotoLibraryAddUsageDescription` is required |
| Notifications (`UNUserNotificationCenter`, service reminders) | Yes | No Info.plist string. The permission prompt is shown by the system. The app should explain first (onboarding / Service screen) |
| Motion (`CMMotionManager`, car tilt on results) | Yes (`Tilt.swift`) | No. Device motion needs no usage string on iPhone. Do not use the pedometer or motion-activity APIs without `NSMotionUsageDescription` |
| Location | No. No Core Location use, and Bluetooth scanning does not need it on iOS | No. Do not add one |
| Local network | No. The server is the HTTPS address the build was made with (`CLEARDRIVE_SERVER_URL`). No screen changes it; a `serverURL` value saved by an earlier build or given at launch is still used | Only if the app ever browses or connects to a LAN device by Bonjour |
| Microphone, contacts, calendars, tracking (`NSUserTrackingUsageDescription`), Face ID | No | No |
| Siri / App Shortcuts (`NSSiriUsageDescription`) | App Intents that carry no personal data and use no Siri-specific request | No |

## Other Info.plist items that matter for review

- `UIBackgroundModes`: none today. A scan keeps the Bluetooth link only while the app is in front. If background Bluetooth is wanted later, it needs the `bluetooth-central` mode and a reason in review notes.
- App Transport Security: no exceptions today. Do not add one for a release.
- `ITSAppUsesNonExemptEncryption`: not set, on purpose. Besides HTTPS the app encrypts backups with the system's own AES-256-GCM (CryptoKit) and PBKDF2 (CommonCrypto). Which answer is right is the owner's to give; both are written out in the owner list.
- Privacy manifest: `ClearDrive/PrivacyInfo.xcprivacy` (new, this package). It declares UserDefaults `CA92.1`, file timestamp `C617.1` (VehiclePhoto reads a photo file's modification date inside the app's own container), no tracking, and the two data types sent to the server.
