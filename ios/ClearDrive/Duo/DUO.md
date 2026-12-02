# iPhone Duo

How the app lays itself out for a screen that folds, and what is left to add once Xcode 27.1 can
build it. This file is outside the app target; nothing here ships.

## What is there now (builds with Xcode 26.2)

Everything comes from the size of the container, never from the device, the screen or an idiom.

| Container | Kind | What it looks like |
|---|---|---|
| under 640 wide (Duo closed 466x678, phones upright, narrow split) | `narrow` | One column, capsule at the bottom |
| 640 or wider, wider than tall (Duo open 951x669, iPad, Duo closed and turned 678x466, phones on their side) | `beside` | Car, scale and verdict on one side, the answer and rows on the other, capsule up the trailing side |
| 640 or wider, taller than wide (Duo open and turned 669x951, iPad upright) | `stacked` | Car above the middle, answer and rows in two columns under it, capsule at the bottom |

Under 540 high is `isShort`: a closed Duo on its side or a phone, which does not fold across, so its two sides share what the side capsule leaves and the gutter is narrower. At accessibility sizes a side with under 320 points for words becomes one column.

- `ClearDrive/DesignSystem/WideLayout.swift`
  - `WidePlan`: the decision and the rectangles. `primary`, `secondary`, `gutter`. The gutter is in the container's exact middle (except `isShort`), because that is where the fold is.
  - `WideLayout`: the seam. Takes `primary`, `secondary` and a `foldGap` (zero).
  - `PaneLayout` and `PanePage`: one scroll view whose parts are placed by the plan. The tree of views is the same in every kind, so a size change only moves things. `StaysPut` keeps the car's side still while the words scroll.
  - `WideColumns` / `.wideColumns(width)`: pages of rows.
  - `EnvironmentValues.foldGap`, `.capsuleRoom`, `.sideRoom`.
- `AppRoot`: picks the capsule's side from the whole container and gives the screens the safe area it leaves.
- `WideGarage.swift`: the deep garage.
- `Debug/ContainerSize.swift`: `-containerSize 951x669`, `-containerSizeCycle`, `-containerFold 40`.

Third-party sizes used for testing only: outer 466x678, inner 951x669 and 669x951. None is written into a layout.

## To add with Xcode 27.1

Names below are from Apple's preparing guide; check each signature against the 27.1 SDK before typing it. All of it goes behind `if #available(iOS 27.1, *)`.

1. **The fold's real place and width.** In `AppRoot.body`, inside the `GeometryReader`, read the container's `reservedRegions`, find the fold's, and
   - set `.environment(\.foldGap, width of the region across the fold)` on the `ZStack`;
   - if the region is not in the middle, give `WidePlan` the region's rectangle (add a `fold: CGRect?` to its init and use its mid-point for `middleX` / `middleY`). `WideLayoutTests.testAFoldsOwnWidthMovesBothSidesAway` is the test to extend.
   Covers and sheets are containers of their own: set it in `AdvancedPages`, `CarPhotoFlow`, `ResultsView` (when presented) and `OnboardingView` the same way, or in `appDark()` once for all of them.
2. **Which way it folds.** `WidePlan.kind` takes the fold's direction from the container's shape. With the region known, use the region's: wider than tall means a level fold, so `stacked`; taller than wide means upright, so `beside`.
3. **`ArrangementView`.** `WideLayout.body` is the only place to change: hand `primary` and `secondary` to `ArrangementView` when available, keep `HalvesLayout` otherwise. Do not use it for `PanePage` screens: those have one scroll view on purpose, so nothing is lost in a fold, and the car stays still by moving in the same pass as the scroll.
4. **Bars at the side.** The app draws its own capsule. Where the system would put a toolbar at the side, read `toolbarVerticalEdge` in `AppRoot`, use it instead of `plan.hasSideBar` for `TabCapsule(isAtSide:)`, and put the capsule on that edge (`alignment: .trailing` and `.safeAreaPadding(.trailing, ...)` become that edge). Give the system bars in the report's sheets (`MechanicSheet`, `FollowUpView`) the same edge.
5. **Half open.** In `stacked` with a fold, the upper half holds no tap target except the verdict (Home) and Done. If the guide asks for none at all, move `home.verdict`'s tap to the rows (Last scan opens the same report).
6. **Capture sizes.** Replace the third-party test sizes in `WideLayoutTests` and `WideUITests` with the simulator's own.

## To check on the simulator once there is one

Open and close it: during a scan's every stage, while the needle swings, with the ruler held, with a row open and scrolled, with the adapter sheet up, while typing a car, in the camera step, with Advanced streaming. Half open, both ways round, on every tab. The status bar and the camera cut-out on both displays. Hitch numbers for opening and closing.

## Review findings F1, F3, F12

Looked at on an iPhone 17 Pro Max on its side (956x440) and an iPad mini both ways (744x1133, 1133x744).

| Screen | iPhone on its side | iPad |
|---|---|---|
| Home, connected, scan, failed, typing a car | Fixed | Fixed |
| Results and its pages | Fixed | Fixed |
| Garage | Fixed (one line in `GarageScreen`) | Fixed |
| Vehicle, Car health | Fixed | Fixed |
| History | One readable column, nothing cut | List beside the report |
| Advanced | Fixed | Fixed |
| Adapter | A sheet, laid out in its own size; not opened on its side | Opened upright only |
| First run, Settings, Service, Help, About | Fixed only with `callsites.patch` | Fixed only with `callsites.patch` |
| Mileage, oil and log sheets, Recalls, Logbook, VIN, Account, Your data, Restore, Compare, report PDF, Sample readings, Privacy Policy, Terms | Not fixed: still one middle column. Not checked on its side | Not fixed: still one middle column |

F3: fixed on Home, History, Settings and first launch (`endsAboveCapsule`: what scrolls ends above the capsule, and nothing is drawn behind it). The upright Garage is the garage agent's; it can take the same modifier. Pages pushed inside Settings end above it too.

F2 (hidden screens listed to assistive technology), F4 (Settings under the clock when scrolled) and F10 are not changed here. Vehicle's Done stays in place in every wide layout, but still scrolls away upright on a phone.

## Call sites outside this package

`callsites.patch` beside this file holds all of them, built; tried on both devices except its last line (first-run pages fading fully), which is only built: `Views/Forms/FormParts.swift` (3 lines: `VStack` to `WideColumns`, the column's `frame` to `.wideColumns(width)`, the wall 120 wider each side), `Features/Support/ToolsKit.swift` (the first 2), `Features/Onboarding/OnboardingView.swift` (plan, stage side, words side, top bar, pages that land where safe areas are at the sides). `Views/App/GarageScreen.swift` has one: `.wideGarage(proxy, ...)` before its background. Pages with a column of their own that still stand in the middle of a wide container, and so across an upright hinge: Recalls, Logbook, VIN, Account, Your data, Restore, Compare scans, Mechanic report, Sample readings. Each takes `.wideColumns(proxy.size.width)` in place of its column's `frame`, or `WordsSide`.
