# App Store metadata (draft)

Draft for the owner to read and edit. Nothing here has been entered into App Store Connect.
Everything below is written to be true of the app as built. If a feature is not in the shipped build, remove its line.

## Name and subtitle

| Field | Limit | Draft | Length |
|---|---|---|---|
| Name | 30 | ClearDrive | 10 |
| Subtitle | 30 | Plain-English car check | 23 |
| Promotional text (can change without review) | 170 | Plug in a Bluetooth OBD-II adapter and read what your car's trouble codes mean, in plain words, with a note to take to your mechanic. | 134 |

The name is the app's own. It uses no vehicle maker's name, no adapter brand and no other app's name.

## Keywords (100 characters, commas, no spaces after commas)

```
obd2,obd,diagnostic,check engine,trouble code,dtc,scanner,code reader,car health,mechanic,elm327
```

Length 96. Notes:
- No competitor app names, no vehicle makers, no "Apple" or other trademarks.
- "elm327" names a common adapter chip, not a company's product. Drop it if you prefer to be strict.
- Words already in the name or subtitle ("ClearDrive", "car", "plain") are left out because they are counted anyway.

## Description (4000 limit; this draft is about 1,900)

```
ClearDrive turns your car's trouble codes into plain English.

Plug a Bluetooth OBD-II adapter into your car's diagnostic port (usually under the dashboard), open ClearDrive, and tap Scan. ClearDrive reads the codes your car has stored, then tells you in everyday words:

- Whether it looks safe to keep driving, and why
- What the code means for your car
- What the usual causes are, and what to ask your mechanic to check
- What the repair commonly costs, as a range

Everything it could not read is marked Unavailable. ClearDrive never fills a gap with a guess, and it never says a problem is fixed: it can only say a code was not found this time.

WHAT YOU CAN DO
- Scan your car and read the result at your own pace
- Ask follow-up questions about a result
- Keep your cars in a garage, each with its own photo and scan history
- See what changed between two scans
- Write down fuel fill-ups and expenses, with totals
- Set service reminders on your phone
- Read a VIN with the camera, a photo, or by typing it. The picture is read on your phone and is never sent anywhere.
- Hand a one-page summary to your mechanic

NO ADAPTER YET?
Open the sample car to see exactly what a result looks like. It is labeled Sample on every screen and is never saved.

WHAT YOU NEED
- A Bluetooth OBD-II adapter that works with iPhone (ELM327-compatible)
- A car made for sale in the United States after 1995, or another market's OBD-II equivalent

PRIVACY
There is no account. Your cars, scans, logbook and pictures stay on your phone. To write a result, ClearDrive sends your car's year, make, model and trim, its VIN when the car reports one or you enter it, the trouble codes and readings from the scan, and any question you ask or rating you give to the ClearDrive server. Your privacy policy is in the app and on our website.

IMPORTANT
ClearDrive explains trouble codes. It is not a replacement for a mechanic, and its explanations can be wrong. If a warning light is red, or the car drives differently, have it looked at.

ClearDrive is not affiliated with any vehicle maker. Makers' names and marks are shown only to say which car is yours.
```

Claims deliberately not made: "accurate", "reliable", "trusted by", "diagnoses any problem", "saves you money", "certified", "official", "AI-powered" as a quality claim, any ranking or award, any mention of a model name.
"Post-1995" is the US OBD-II requirement; keep it only if it matches the support page.

## Category

- Primary: Utilities (as set in the project, `public.app-category.utilities`)
- Secondary: Lifestyle (or none)

## Age rating (answers for the questionnaire)

Expected result: 4+. Answer from what the app does, and read each question again at submission because the questionnaire changes.

| Question | Answer | Why |
|---|---|---|
| Violence, sexual content, nudity, horror, profanity, alcohol, drugs, gambling, contests | None / No | None in the app |
| Medical or treatment information | None | Vehicle information only |
| Unrestricted web access | No | The app has no web view. The two legal pages open in the system browser sheet, and the NHTSA link in the browser |
| User-generated content shared with other people | No | Nothing is posted or shared with other users |
| Chat or messaging between users | No | Follow-up questions go to the ClearDrive server and back to the same person |
| Generated text | Answer Yes where the questionnaire asks about AI-generated or model-written content | Explanations and follow-up answers are written by a language model. Answer honestly; this does not raise the age rating by itself |
| In-app purchases, subscriptions, ads | None | Subscription and beta wording must not appear in the release build |
| Made for Kids | No | |

## Other fields

| Field | Value |
|---|---|
| Support URL | Owner: needs a live page. Not invented here. The in-app contact is support@cleardriveapp.com |
| Minimum system | iOS 26.0 (nothing in the app needs a later one) |
| Devices | iPhone and iPad (`TARGETED_DEVICE_FAMILY = 1,2`) |
| Bundle ID | com.cleardriveapp.ClearDrive |
| Price | Owner. The app has no purchase or subscription code |
| Marketing URL | Owner decision, optional |
| Privacy policy URL | https://app.termly.io/policy-viewer/policy.html?policyUUID=77ebe3fd-30c3-42f8-a4f8-e3aaa220edd7 (the one Settings opens). Owner: confirm its text matches `privacy-answers.md` |
| Copyright | Owner: name or company, year |
| Version / build | Marketing 1.0; build number in the project is 2 |
| What's New (first version) | First release. |
| App Review contact | Owner: name, phone, email |

## Do not

- Do not show or name a vehicle maker in the name, subtitle, keywords, screenshots' captions or promotional text.
- Do not use a car photo in screenshots or marketing unless its rights are cleared. The vehicle pictures that come from CarsXE have unresolved image rights (see `privacy-answers.md`, item 6). Use the Sample car with the app's own artwork, or the owner's own photos.
- Do not say the app "fixes", "clears" or "resets" anything. Clearing codes is switched off.
