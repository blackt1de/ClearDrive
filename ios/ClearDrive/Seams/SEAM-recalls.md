# Recalls: what the integrator adds

New files only: `Features/Recalls/*.swift`, `recalls_api.py`, `test_recalls_api.py`, `ClearDriveTests/Features/RecallsTests.swift`. No project-file edit (synchronized groups).

## Server (main.py, one place)
```python
import recalls_api                       # with the other imports
app.include_router(recalls_api.router)   # after `app = FastAPI(...)`
```
Additive endpoint `GET /recalls?make&model&year` -> `{status: ok|unavailable, source, retrieved_at, count, results}`. `results` and `count` are null when `unavailable`; an extra `reason` string says why. Not used by `/interpret`, `knowledge.py` or any prompt (a test checks no server file mentions `recalls_api`). Needs `httpx` and `fastapi`, both already in requirements. Until it is deployed the app gets 404 and shows "Could not check".
Run: `python -m unittest test_recalls_api -v` (pytest is not installed; the file also runs under pytest).

## App (one line where the car's page lists things)
```swift
NavigationLink { RecallsView(carID: car.id.uuidString, vehicle: car.vehicle) } label: { /* row: "Recalls" */ }
```
`carID` must be the stable id of the garage car; the cache is keyed on it and on year, make, model. Works pushed or in a sheet (it forces the dark scheme itself).
Server address: reads the same `serverURL` default as `APIClient`. To share the object instead, change `RecallsModel.init` default to `RecallsClient(baseURL: { APIClient.shared.baseURL })`.

## Data and delete
- Cache file `Application Support/recalls-cache.json`, derived data. Leave it out of backups. "Delete everything" should remove it: `try? FileManager.default.removeItem(at: RecallsCache().url)`; deleting one car: `RecallsCache().remove(carID:)`.
- Sends make, model and year only. Never the VIN. The VIN link opens `https://www.nhtsa.gov/recalls` and carries nothing.
- Privacy manifest: no required-reason API used. Network content is make/model/year to the user's own server.

## Depends on (existing, move with them)
`PageFrame` (Views/Results/ResultPages.swift), `Prose`, `Hairline`, `LinkButton`, `MainButtonStyle`, `Measure`, `Palette`, `Motion.fade`.
