# App Privacy answers, and what still needs a person

This is what the code shows. It is **not legal advice** and not a replacement for the privacy policy. Anything that depends on how the server is run is marked OWNER.

## Evidence (read from `APIClient.swift` and `database.py` in this branch)

| Request | What leaves the phone |
|---|---|
| `POST /vin/decode` | the VIN the person typed, scanned or read from the car |
| `POST /trims` | year, make, model |
| `GET /recalls` | make, model, year |
| `POST /vehicle-image` | year, make, model, trim, color |
| `POST /interpret` | vehicle id built from year/make/model, trim, transmission, color; trouble codes; engine speed, vehicle speed, coolant temperature, and what the car reports of engine load, intake air, air flow, fuel pressure, voltage, mileage, fuel trims, pending and permanent codes, freeze frames, monitor results, other readings and what it could not report (`CarReadings.requestFields`); an `obd_source` label |
| `POST /followup` | the question text, the earlier turns, a context string from the result, optional scan id |
| `POST /feedback` | scan id and a rating |
| `GET /obd/*` | only the legacy server-side adapter path, which no screen opens; no phone data. The `/demo/*` calls are not in a release build |

Nothing else: no device id, advertising id, name, email, location, contacts, photos or pictures. No third-party SDK is linked. The VIN picture and the car photo are never uploaded.

On the server (`database.py`): `scans`, `followups`, `feedback`, and `research_scans`, which stores the vehicle profile, the codes, the readings, **the full prompt and the model's reply**, a rating and a latency, with `user_id_hash = 'anonymous'` and `consent_version = 'pre-consent'`.

## App Store Connect > App Privacy

| Question | Answer | Basis |
|---|---|---|
| Do you or your third-party partners collect data from this app? | **Yes** | The list above leaves the device and is kept by the server |
| Data type: Other Data Types (vehicle details, VIN, trouble codes, readings) | Collected | `/vin/decode`, `/trims`, `/interpret` |
| Data type: Other User Content (follow-up questions, ratings) | Collected | `/followup`, `/feedback` |
| Contact info, health and fitness, financial, location, sensitive info, contacts, browsing history, search history, identifiers (user id, device id), purchases, usage data, diagnostics (crash and performance) | Not collected | Nothing of these is sent. OWNER: the server's access logs and Cloudflare keep IP addresses; Apple counts IP as collected only if you keep or use it. Decide and answer the same way as the policy |
| Linked to the user's identity? | **No** | There is no account and the server writes `anonymous`. OWNER: if the IP address is kept with scans, reconsider |
| Used for tracking? | **No** | Nothing is shared with advertisers or data brokers; no tracking domains |
| Purposes | App Functionality; and Other Purposes | Used to write the result. The research log keeps prompts and replies to evaluate and improve the model, which is not app functionality |

`PrivacyInfo.xcprivacy` is written to match this table. If one changes, change both.

## What still needs the owner or Austin (nobody else can do these)

1. **Research logging and consent.** `research_scans` keeps prompts, replies and codes for every scan, marked `pre-consent`. There is no consent screen, no retention period and no way to ask for removal. The privacy policy, the App Privacy answers and the in-app summary must all say this truthfully. Austin: decide retention, whether a consent step comes before the first scan, and a removal route (an email address is enough to start).
2. **`GET /history` is open.** It returns the most recent scans from anyone without sign-in. It is not called by the app, but it is on the public server and exposes other people's scan text. It should be closed or removed before release. Austin.
3. **Delete everything.** The in-app "Delete everything" removes what is on the phone. It cannot remove what the server already holds, because there is no account to find it by. State that in the policy and Help screen, and offer the removal route from item 1.
4. **Policy text.** The Termly policy and terms linked from Settings must be read against this file. They were generated separately and may describe an account, analytics or ads that do not exist, or omit the research log.
5. **Server availability for review.** The server is a home machine behind a Cloudflare tunnel. App Review needs it up for days. Owner.
6. **CarsXE image rights are unresolved.** Vehicle pictures come through the server from CarsXE (`/vehicle-image`, `/image-proxy`). Their terms for showing, caching and republishing in an app and in store listings have not been confirmed in writing. Until they are: no CarsXE picture in screenshots or marketing, and the owner decides whether the release build shows them at all or falls back to the owner's own photo, then brand mark and name. Owner.
7. **Vehicle makers' marks.** 36 marks (Simple Icons) are shown next to a car's name. Simple Icons are not a licence to use a maker's trademark. They are used here only to say which car it is, with a no-affiliation line in About. Owner decides whether to keep them in release; the switch is `Brand.isEnabled`.
8. **Apple Developer account items.** Bundle id, signing team, App Store Connect record, age rating questionnaire, tax and banking (not needed for a free app), export compliance, support URL, copyright line, review contact. Owner.
9. **iCloud backup.** Needs the iCloud + CloudKit capability, a container and `CloudBackup.isConfigured`. The Settings row must read "Not set up" until then. Owner.
10. **Sign in with Apple.** Optional and off until set up (needs the capability and a server check). Do not show a dead button. Owner and Austin.
11. **A real car and a real phone.** Nothing here has been tried on a vehicle or a physical iPhone: the scan, the Bluetooth permission flow, the VIN camera in daylight and in a footwell, push of notifications. Owner.
12. **iPad.** The project targets iPad. 13" screenshots of the Sample car and the car-free pages are taken (`screenshots.md`). Owner chooses them, or changes the project to iPhone only.
13. **Release wording.** The Release binary was searched: no "Demo Mode", "Test Scenarios", scenario call or log line is in it. "Test scenario. Synthetic data" stays: it is the label over any made-up scan, the Sample's included.
14. **Clearing codes stays off** (`ClearCodes.isEnabled = false`). The review notes say so; keep them in step.
