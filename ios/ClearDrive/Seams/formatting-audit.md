# S7: hardcoded unit, date and currency formatting (report only)

Found by reading the snapshot in this folder (the pre-join UI tree). Nothing outside the new files was edited. Line numbers are the snapshot's, so re-check after the join. English only was the S7 scope, so wording is not listed; only units, dates, numbers and money.

Root cause for most of these: the app stores imperial values and converts for display through a manual `useMetricUnits` switch (`@AppStorage`, default `false`) in `SettingsView`, `HomeView`, `VehiclesView`, not the phone's region. A person in Germany sees miles until they find the switch.

## Units

| Where | What | Problem | Fix |
|---|---|---|---|
| `Models/Models.swift:15-59` (`UnitConverter`) | `speed`, `distance`, `temperature` with `1.60934`, `"km/h"`, `"mph"`, `"mi"`, `"°C"`, `"°F"` | Literal factors and symbols; `Int(kmh)` truncates (99.9 km/h shows 99) | `Measurement` + `.formatted(...)` with `usage`, round not truncate |
| `Models/Models.swift:72-102` | `String(format: "%.1f/%.1f")` L/100 km, `"L"`/`"gal"`, `"\(km) km"`/`"\(miles) mi"` | `String(format:)` always writes a point; units are literals; "gal" is US gallon with no label for UK | `FloatingPointFormatStyle` with locale; unit from `Locale.measurementSystem` |
| `Models/Models.swift:760, :777` | `"Oil change ... \(n) miles"` | Unit baked into a sentence; ignores the metric switch | Build from `UnitConverter` |
| `Models/Models.swift:773` | `daysUntil * 50 < remaining // Assume ~50 miles/day` | An invented rate: this is a prediction made from nothing, against the spec ("no prediction"). Not only formatting | Remove |
| `Models/ScanResult+Display.swift:130` | `"Mileage: \(mileage.formatted()) mi"` (mechanic note) | "mi" literal, ignores the switch | Use the converter |
| `Views/Results/MechanicSheet.swift:69` | `"\(mileage.formatted()) mi"` | Same | Same |
| `Views/Results/ResultPages.swift:470-474` | `String(format: "%.1f L/100km", 235.215 / mpg)` and `"\(mpg.formatted()) MPG"` | Point decimal always; unit text literal; UK mpg differs | Format style, unit by region |
| `Views/Results/ResultPages.swift:480` | `String(format: "%.1f %@", units.volume($0), units.volumeUnit())` | `String(format:)` not locale-aware | Format style |
| `Views/HomeView.swift:738-740` | Takes a displayed range string, strips `" mi"`, multiplies by `1.60934`, appends `" km"` | Parses its own display text; breaks if the text changes | Keep the number, format at the edge |
| `Views/HomeView.swift:757-785` | `String(format: "%.1f %@ tank")` | As above | As above |
| `Views/HomeView.swift:791` | `"--"` for a missing odometer | A placeholder in place of "Unavailable" | `Reading.unavailable` |
| `Views/VehiclesView.swift:1217` | `String(format: "%.0f mi", mileage)` | Literal "mi", ignores switch | Converter |
| `Views/VehiclesView.swift:1298` | `saved.vehicle.tankCapacity ?? "15"` and `?? 15.0 // Default 15 gal if unknown`, then a range estimate | **A default substituted for a missing measurement** (CLAUDE.md Never #2) and a derived estimate shown from it | Missing is `nil`, show Unavailable |
| `Views/VehiclesView.swift:1817, :1976` | "convert back to miles for storage" with the literal factor | Round trips lose precision | Store SI or keep original unit |
| `Views/VehiclesView.swift:1858, :2016` | `String(format: "%.0f", ...)` into an edit field | Point decimal; thousands never grouped; a comma-locale person cannot re-read it | Format style with locale |
| `Views/VehiclesView.swift:1962` | `"8,000 km"` / `"5,000 miles"` | Literal interval strings, and the numbers are unsourced shop intervals | Converter; label as a common interval |
| `Services/VehicleStore.swift:276` | Comment: 5,000 conventional, 7,500 synthetic | Unsourced defaults in miles | Add `intervalSource` (M9) |
| `Views/ServiceView.swift:126` | `Text("miles")` | Unit label ignores the switch | Converter |
| `Views/ServiceView.swift:287, :407-416` | `"... in \(n) miles"`, `"miles remaining"`, `"Due in ... miles"` | Same, including the notification body | Converter |
| `Services/OBDManager.swift:526-569` | Converts at parse time to mph, °F and miles (`* 0.621371`, `* 9/5 + 32`), with `Int(...)` truncation | Imperial baked into the data layer; `Int(Double(kmh) * 0.621371)` then back to km later loses up to 1 per round trip | Keep SI from the adapter, convert at display |

## Dates

All of these use `.formatted(date:time:)`, `.dateTime...` or `DateFormatter.dateStyle`, which follow the region. They are fine and need no change: `Verdict.swift:120, :138`, `ResultPages.swift:348, :401`, `MechanicSheet.swift:70`, `ScanResult+Display.swift:131`, `VehiclesView.swift:822, :1095, :1266, :1283`, `ServiceView.swift:630`, `Models.swift:769`. One note: dates are stored and displayed as the phone's local time; nothing records a time zone, so a scan taken before a trip and read after shows the local clock.

## Currency and numbers

| Where | What | Problem | Fix |
|---|---|---|---|
| `Views/ServiceView.swift:621` | `Text("$\(Int(cost))")` | Dollar sign literal; cents dropped (a $42.99 service shows $42) | `.formatted(.currency(code:))`, and store the currency |
| `Views/ServiceView.swift:251-255, :435, :636` | `NumberFormatter` with `.decimal` | Region aware by default; fine | none |
| `Services/APIClient.swift` (prices come as server text) | Cost ranges arrive as strings written by the model | Not formatted by the app; shown as sent (correct, per spec) | none |
| `DesignSystem/BrandMark.swift:49` | `Locale(identifier: "en_US")` | Only to fold a make's name into a key; not display | none |

## Not an issue

`Debug/` (`String(format:)` in the hitch meter, DEBUG only) and `ClearDrive/Features/` (new code; units and money follow the region, files use `en_US_POSIX`).
