# Qube

iOS speedcube timer for **GAN smart cubes** and **manual timing**. Scramble, solve, track history, review stats, and practice CFOP algorithms — with optional Bluetooth state from a physical smart cube.

**Bundle ID:** `com.evanlowry.qube`  
**Repo:** [github.com/Evan-Lowry/Qube](https://github.com/Evan-Lowry/Qube)

---

## Requirements

| | |
|---|---|
| Xcode | 16+ (26.x tested) |
| iOS | 17.0+ |
| Device | Physical iPhone for Bluetooth; Simulator is fine for **manual** timer mode only |

---

## Open & run

```bash
open Qube.xcodeproj
```

1. Select your **Team** under Signing & Capabilities  
2. Run on a device (smart cube) or Simulator (manual mode)  
3. Allow **Bluetooth** when prompted if using a smart cube  

---

## Features

### Timer
- Centisecond or millisecond display (LCD / rounded / heavy typefaces)
- **Smart cube mode** — GAN Gen2 / Gen3 / Gen4 over BLE; start/stop from cube motion; facelets heal for missed turns
- **Manual mode** — Settings → **Use smart cube** off; hold-to-start (black → red → green)
- Scramble generation (configurable length); previous / repeat scramble; wrap chips with progress
- Optional live 2D sticker net of the tracked model
- Optional inspection countdown (8 / 12 / 15s) after scramble complete
- Full-screen solve view; optionally hide running time
- Post-solve gestures: **← delete** (swipe twice to confirm), **→ DNF**, **↓ +2**
- Ao5 / Ao12 under the timer when idle; PB celebration
- Ignore short solves under a configurable threshold (manual + smart cube)
- Multi-session support with cube/event tags (3×3, OH, BLD, …)

### Times
- Searchable solve list with sort and filters
- Summary chips (best, Ao5, Ao12, today)
- Detail sheet: notes, favorites, penalties, solution moves (smart cube), export / share
- Swipe to delete (with undo), copy result / scramble
- WCA-style **+2 / DNF** (affects averages)

### Stats
- PB, median, mean, Ao5 / Ao12 / Ao50 / Ao100, consistency
- Next-solve targets (beat PB / improve Ao5)
- Recent-times chart (smooth curve, accent color)
- Dynamic time-distribution histogram
- Pace and activity summaries

### Practice
- Quick untimed scrambles
- Full CFOP case catalog (OLL, PLL, F2L, triggers) with case diagrams
- Preferred algorithm per case (dropdown of presets)
- Timed sets (pick 3 / 5 / 10 / 25 reps); cube auto-counts full algs when connected
- Per-case PBs by set size (e.g. 5-rep vs 10-rep)
- Favorites; slice / wide / rotation notation supported in the cube model

### Settings
- Smart cube on/off, battery, reconnect
- Inspection, hold-to-start, hide time, averages, precision, fonts
- Ignore solves under *N* seconds
- Export / csTimer-style copy; delete under / over threshold; clear session
- Appearance (theme, accent)
- Acknowledgments for open-source & community sources

---

## Project layout

```
Qube/
├── QubeApp.swift                 # App entry
├── ContentView.swift             # Tabs + timer chrome + gestures
├── SolveSession.swift            # Session phases & scramble tracking
├── QubeBluetoothManager.swift    # CoreBluetooth + connect UI
├── GanProtocol.swift             # Gen2/3/4 decode, AES, facelets
├── Cube333.swift                 # Cubie model, notation, scrambles
├── CubeNetView.swift / CaseIconView.swift
├── SolveHistory.swift            # Sessions, records, stats, persistence
├── TimesView.swift / StatsView.swift / SettingsView.swift
├── PracticeView.swift            # Scrambles, CFOP drills, timed sets
├── CFOPCatalog.swift             # Catalog + preferred-alg prefs
├── CFOPAlgorithms.json           # Bundled OLL / PLL / F2L / triggers
└── Assets.xcassets
```

Rough scale: ~7.5k lines of Swift plus the CFOP JSON catalog.

---

## Smart cube notes

- **Gen2** (e.g. GAN356 i Carry), **Gen3** (i Carry 2), **Gen4** (newer ui cubes)  
- Encryption keys and bit layouts follow reverse-engineered GAN protocols — see [gan-web-bluetooth](https://github.com/afedotov/gan-web-bluetooth)  
- Fast turns can drop BLE packets; the app recovers from move history windows and facelets when possible  
- Prefer **Resync** / **Calibrate as solved** if the on-screen net drifts  
- Cube connection does **not** work in Simulator  
- Timer only consumes the move stream on the **Timer** tab (Practice uses it while drilling)

### Manual mode (no smart cube)

Settings → **Use smart cube** → off  

1. Scramble (or tap when scrambled)  
2. Hold to ready (green), release to start — or tap if hold-to-start is off  
3. Tap to stop  
4. Tap for next scramble; swipe for +2 / DNF / delete  

---

## Architecture (short)

| Piece | Role |
|--------|------|
| `SolveSession` | Phases: waiting → scramble → ready → solving → finished |
| `Cube333` | Cubie model; faces, slices, wide moves, rotations |
| Facelets | Confirm solved / heal gaps mid-stream |
| `SolveHistory` | Sessions, penalties, aggregates, UserDefaults |
| `CFOPCatalog` | Bundled cases + preferred-alg selection |

**Persistence keys (selected):**  
`solveHistory.v2`, `practiceDrillPBs.v1`, `practicePreferredAlgs.v1`, plus `@AppStorage` preferences for timer/UI.

---

## Acknowledgments / open source

Qube stands on community reverse-engineering and cubing resources:

| Source | Use in Qube |
|--------|-------------|
| [gan-web-bluetooth](https://github.com/afedotov/gan-web-bluetooth) | GAN Gen2/3/4 BLE protocol, AES keys, facelets layout |
| [Kociemba](https://github.com/hkociemba/RubiksCube-TwophaseSolver) cubie model conventions | Move tables, facelet mapping, scramble representation |
| [SpeedSolving Wiki](https://www.speedsolving.com/wiki/) | OLL/PLL naming and standard case ordering |
| Community CFOP alg lists (e.g. [Cube-Solver data](https://github.com/d4m4s74/Cube-Solver)) | Seed data for bundled `CFOPAlgorithms.json` |
| Apple **SwiftUI** / **Swift Charts** / **CoreBluetooth** | UI, charts, BLE |

Algorithms and case names come from the global cubing community; presentations and defaults in Qube may differ from any single site. See **Settings → Acknowledgments** in the app for a short in-app note and links.

---

## Development tips

- Prefer a real device for BLE work  
- Signing team is set in the Xcode project; change as needed  
- History: UserDefaults `solveHistory.v2` (migrates older `solveHistory.v1`)  
- iOS 26: tab bar uses system minimize behavior when available  

---

## License

See [LICENSE](LICENSE). Third-party protocol and algorithm resources remain under their respective terms; Qube’s original code is covered by this project’s license.
