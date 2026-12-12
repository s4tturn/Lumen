##  Lumen Agent Instructions

## General Guidelines

- Use **sosumi** and all relevant skills thoroughly for all code changes and research.
- For debugging, testing, etc., **never use simulator** — only ever rely on building and running the Mac Catalyst version instead. Do not attempt to debug or test on physical device either; physical devices are used only for deployment and human testing.

## Xcode Commands

Use the following commands only to work with Xcode. Do not make up your own commands. If installing or locating a physical device fails, just return that it failed and move on — do not try to go hunting for it.

### Build iOS Version
```bash
xcodebuild -project Lumen.xcodeproj -scheme Debug -destination "generic/platform=iOS" -derivedDataPath ./build -allowProvisioningUpdates build
```

### Install on Physical Device
```bash
xcrun devicectl device install app --device "00008030-00122930119A802E" ./build/Build/Products/Debug-iphoneos/Lumen.app
```

### Build Mac Catalyst Version
```bash
xcodebuild -project Lumen.xcodeproj -scheme Debug -destination "platform=macOS,variant=Mac Catalyst" -derivedDataPath ./build -allowProvisioningUpdates build
```

### Run Mac Catalyst Version (for Diagnostics & Debugging)
```bash
open ./build/Build/Products/Debug-maccatalyst/Lumen.app
```

## Codebase Exploration

**DO NOT EXPLORE THE CODEBASE ON NEW CHATS UNLESS NECESSARY.** Instead, use the following codebase map to understand the project.

---

# Lumen Codebase Map

**App**: Personal wellness/reflection app with 5 pages in a 2D spatial pager.

## Navigation (`CoreNavigation.swift`)

- **`LumenPage`**: 5 pages in grid — `.memory(0,0)`, `.home(1,0)`, `.breathe(2,0)`, `.collections(1,1)`, `.room(1,-1)`
- **`NavigationController`** (`@Observable`): drag tracking, rubber-band physics, page settling with haptics
- **`FocusSystem`**: 3 states (`.visible`, `.subdued`, `.hidden`) controlling blur/scale/opacity per layer
- **`FocusLayer`**: `.greeting`, `.navigation`, `.ambient`, `.prompt` — global store via `Focus.state(for:)`

## Pages

| Page | View | Key Systems |
|------|------|-------------|
| **Memory** | `MemoryView` | `CollectionStore` entries → glass cards in `GlassEffectContainer` |
| **Home** | `HomeView` → `DotMatrixView` | Animated `Canvas` dot field with wave ripple; static fallback for Reduce Motion |
| **Breathe** | `BreatheView` | `BreatheEngine` (procedural blob), `BreathingState`, `HoldRamp`/`BreathFeedback` (CHHapticEngine), `BreathPromptView` |
| **Collections** | `CollectionsView` | `CollectionsModel` (orbit rotation), `DiskView` + `OrbitCard` (expand on tap), `CollectionTaskPager` |
| **Room** | `RoomView` | `SceneKitView` (UIViewRepresentable) loading `Room.usdz`, 4 `CameraConfig` presets, dynamic wall hiding via `RoomDirection` |

## Core Systems

- **`BreatheEngine`** (`BreatheEngine.swift`): 12-layer procedural wave generator (SplitMix64), precomputed sines/cosines, real-time ring radii
- **`AmbientEngine`** (`AmbientEngine.swift`): `AVAudioEngine` + `AVAudioPlayerNode` + mixer, 3 sources (Rain/Forest/Wind .m4a), background/interruption handling
- **`CollectionStore`** (`CollectionStore.swift`): `@Observable`, Keychain persistence (`KeychainStore`), `entries` + `earnedTaskIDs`
- **`CollectionCatalog`** (`CollectionCatalog.swift`): 6 collections × 5 tasks each, static data with `LocalizedStringResource`
- **`RoomConfig`** (`RoomConfig.swift`): USDZ node names, `CameraConfig` (position/euler/scale/visibleNodes/walls), `RoomMotion` tuning

## UI Foundation

- **`UIConstants`**: Animation curves (`.dwell`, `.commit`, `.releaseSpring`), Breathe timings, screen radius
- **`ConcentricRectangle`**: Shape matching device screen corner radius (used everywhere for glass/clip)
- **`GlassEffectContainer`** + `.glassEffect(.regular/.clear)`: iOS 26+ material
- **`.equatable()`** on layer views for diffing optimization
- **`#if DEBUG`** borders via `debugSurfaceBorder()`

## Data Flow

- **`@Environment`**: `BreathingState`, `CollectionStore`, `CollectionFocus` (current task ID)
- **`@State`/`@Observable`**: per-view controllers (`NavigationController`, `CollectionsModel`, `BreatheView` state)
- **Keychain**: `KeychainStore` (generic password, syncable, `kSecAttrAccessibleWhenUnlocked`)
