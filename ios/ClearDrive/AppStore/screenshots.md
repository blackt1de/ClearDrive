# Screenshots (shot list)

Taken 2026-12-01 from the app's own screens by `AppStoreShotsUITests` (run with `TEST_RUNNER_APP_STORE_SHOTS=1` on a fresh install): first run, the Sample car and its Advanced pages, Home and Garage with no car, Help and Your privacy. 6.9" at 1320 x 2868 and 13" iPad at 2064 x 2752. No fixture car and no maker's picture is in them, and "Sample, made-up data, not a real car" is in every Sample frame. They are outside the repo until chosen.

**Not taken, because it cannot be done honestly yet:** a scan in progress, a garage with cars, history with two scans and a logbook with totals. The only cars in the test data carry CarsXE pictures and made-up scans that a picture would show as real; the Sample is never saved, so it has no garage, history or logbook. These need the owner's own car and photo on a phone. The shot list below says which.

## Sizes

| Device class | Pixels (portrait) | Needed? |
|---|---|---|
| iPhone 6.9" (16 Pro Max, 17 Pro Max) | 1320 x 2868 | Required if no 6.5" set |
| iPhone 6.5" | 1284 x 2778 or 1242 x 2688 | Only if you want to supply it; Apple scales the 6.9" set down |
| iPad 13" | 2064 x 2752 | **Required, because the project targets iPhone and iPad** (`TARGETED_DEVICE_FAMILY = 1,2`). Either shoot iPad or change the project to iPhone only. Owner decision |

Up to 10 per size; 3 to 6 are enough. Appearance: the app has one dark look in both system appearances, so shoot once.

## Shots, in order

| # | Screen | Caption (short, plain, no accuracy claim) |
|---|---|---|
| 1 | Result for the Sample car, top: the scale and the verdict | Know in a minute if it is safe to drive |
| 2 | Result, "what to ask your mechanic" | Know what to tell the mechanic |
| 3 | Scan in progress (owner's own car) | One tap to scan |
| 4 | Garage (owner's own car and photo) | Keep your cars in one place |
| 5 | History, two scans compared (owner's own) | See what changed between scans |
| 6 | Logbook with totals (owner's own) | Track fuel and costs |
| 7 | VIN screen (typed or photo) | Read your VIN with the camera |

Add: a one-page "for your mechanic" shot if the report ships.

## Rules

- Captions: no "accurate", "reliable", "#1", "AI-powered" as a claim, no prices or savings promised, no maker or competitor names.
- Every Sample screen must show its "Sample" label in the frame.
- No real license plate, VIN, name, address or owner photo of someone else. Plates stay visible in the app, so use a sample car without a real plate, or crop.
- **No CarsXE vehicle pictures.** Their image rights are unresolved (see `privacy-answers.md`, owner checklist). Use the owner's own photo or the Sample car's artwork.
- No device frame that is not Apple's, no status bar showing a carrier, battery below 100% or odd time (use 9:41).
- Capture on the simulator through `simrun`; keep the originals out of the repo until chosen.

## App preview video (optional)

Up to 30 seconds, from the Sample car: tap Scan, watch the verdict arrive. No sound needed. Do not show a real car's codes.
