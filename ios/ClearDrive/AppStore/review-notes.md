# App Review notes (draft)

Paste the text between the lines into "Notes" in App Store Connect. Fill in the contact fields. Nothing here has been entered.

---

ClearDrive reads trouble codes from a car through a Bluetooth OBD-II adapter and explains them in plain English.

NO ADAPTER OR CAR IS NEEDED TO REVIEW THE APP
1. Open the app. The first screens explain the adapter. Continue to the last one ("not now" on Bluetooth is fine) and tap "See a sample car". After the first screens, the same sample is on the Car tab while there is no car ("No adapter yet? See a sample car") and in Settings > Help > "See a sample car".
2. The sample car shows a full result: the verdict, what to ask a mechanic, the follow-up question box, and the Advanced pages. It is labeled "Sample" on every screen. It is not saved to the garage or history and makes no network call.

WHY BLUETOOTH
The app asks to use Bluetooth only so it can connect to the user's OBD-II adapter and read the car's stored trouble codes. It connects to nothing else. The phone asks only after a screen that says why: the Bluetooth page of the first screens, or the adapter screen if that page was skipped.

WHY THE CAMERA AND PHOTOS
- Camera: to take a picture of the user's own car, and to read the VIN printed on it. Only while those screens are open. Pictures are processed on the device (Apple Vision) and are not uploaded.
- Photos: only the single picture the user picks, through the system picker. The app cannot see the rest of the library.

NOTIFICATIONS
Optional, off until the user turns on service reminders. Reminders are scheduled on the device.

ACCOUNTS
There is no account and no sign-in in this build.

SERVER
Results are written by a server operated by the developer at https://api.cleardriveapp.com. It must be reachable during review. [Owner: the server runs on a home machine behind a Cloudflare tunnel. Confirm it is up and monitored for the whole review window, including nights and weekends. If it is down, the sample car still opens but follow-up questions and new lookups fail.]

DATA SENT TO THE SERVER
Vehicle year, make, model and trim; the VIN the car reports in a scan or the user enters; trouble codes and readings from the scan; follow-up questions; a rating of a result. No name, email, location or contacts. See the privacy policy and Settings > Your privacy in the app.

VEHICLE MAKERS' LOGOS
Makers' marks are shown beside the user's own car's name to say which car it is. ClearDrive is not affiliated with any maker, and says so in Settings > About.

NOT MEDICAL OR SAFETY-CRITICAL CLAIMS
The app explains trouble codes. It states that explanations can be wrong and recommends a mechanic for anything affecting safety. It does not clear codes or send any command that changes the car. Clearing codes is switched off in this build: there is no button for it, and no code in the app sends that command.

CONTACT
[Owner: name, phone, email]

---

## Before submitting

- Check the sample-car steps above on a fresh install (delete the app first).
- Confirm no "Subscription", "Beta", "TestFlight", "Demo Mode" or "Test Scenarios" wording is visible in the release build.
- If `AccountFeature.isSwitchedOn` is turned on before release, rewrite ACCOUNTS above and "No account" in `SupportContent.swift`.
- Confirm the server answers `/health` from outside your network.
