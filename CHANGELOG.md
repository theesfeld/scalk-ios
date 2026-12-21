# Changelog

All notable changes to `scalk-ios` are documented here.
Format: [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/) · [SemVer 2.0.0](https://semver.org/).

## [Unreleased]

## [1.2.4] - 2026-12-21

### Changed
- **Store, Persistence & Dynamic Island Performance**:
  - Moved `NSFileCoordinator` iCloud Drive / Files folder sync off `@MainActor` onto `Task.detached(priority: .userInitiated)` with single-flight coalescing and edit-during-sync reconciliation (`ScalkSessionStore.syncLinkedFolder` / `syncLinkedFolderAsync`).
  - Eliminated cold-launch duplicate `applyPersonalLibrary` evaluation and redundant Keychain writes, serialized `ScalkDocumentIO` disk writes on `saveQueue` with in-memory `[NotebookIndexRecord]` diffing, and made clean `.background` / `flushPersistence()` transitions O(1) no-ops.
  - Flipped Keychain upserts (`ScalkWidgetSnapshot` & `ScalkPersonalLibraryStore`) to `SecItemUpdate`-first (halving `securityd` XPC), deduplicated `persistWidgetSnapshot` by logical content to protect WidgetKit's daily reload budget, and removed the dead legacy `AppGroupSharedState` write.
  - Replaced FIFO `LiveActivityManager` update chaining with a single coalesced latest-state slot, skipped logically unchanged Dynamic Island updates, and bounded history payload strings to stay safely under ActivityKit's 4 KiB cap.
  - Eliminated `@Observable` churn on unchanged `userBindings`, added `ScalkSessionStore.hasBuffer` for `ScalkSceneCommandContext.canClearTape`, and debounced `bufferText` -> `notebooks` syncing during scratchpad typing.
- **Audio & Theme Engine Optimizations**:
  - Moved `AVAudioSession` activation/deactivation and `AVAudioEngine` setup/start/stop onto a dedicated serial `.userInteractive` background queue in `SoundEngine`, eliminating main-thread XPC stalls on first touch-down and post-background resume.
  - Added a lock-free static preset fast path, bounded `OSAllocatedUnfairLock` memoization, and canonical-key `Equatable` to `ScalkPalette.resolve`, plus a static `UIFontMetrics` cache in `ScalkFonts`.
- **iOS 27 SDK Compliance & Privacy**:
  - Gated `.scalkTrailingSheet(enabled:)` so iOS 27 trailing placement and background interaction apply only on regular-width layouts.
  - Migrated `ScalkExportDocument` from deprecated `FileDocument` to `Transferable` (`DataRepresentation`, specific UTTypes before `.plainText`).
  - Removed the `text/plain` MIME collision on `com.theesfeld.scalk.notebook` in `Info.plist`, updated `PrivacyInfo.xcprivacy` file-timestamp reason declarations across `ScalkApp` (`+3B52.1`), `ScalkWidgets`, and `ScalkActionExtension`, added `.privacySensitive()` to Lock Screen / StandBy widgets and Live Activities, set `authenticationPolicy = .requiresAuthentication` on `CopyLatestResultIntent`, and updated `project.yml` (`xcodeVersion: "27.0"`, `MARKETING_VERSION: "1.2.4"`) and `screenshots.yml` (`iOS-27`) while preserving `IPHONEOS_DEPLOYMENT_TARGET: "26.0"`.

## [1.2.3] - 2026-12-21

### Added
- **iPadOS Menu Bar Commands (`.commands`)**: Added native scene-focused menu bar commands (`New Notebook` `⌘N`, `Unit Converter…` `⇧⌘U`, `Functions & Templates…` `⇧⌘F`, `Toggle Scratchpad Mode` `⇧⌘E`, `Copy Last Answer` `⇧⌘C`, destructive `Clear Tape`, and `Appearance & Settings…` `⌘,`) working on iPadOS 26 and tailored for iPadOS 27's permanent menu bar.
- **Side-Docked iPad Sheets (`iOS 27+`)**: Added `#available(iOS 27, *)` `.scalkTrailingSheet()` using `presentationPlacement(.trailing)` with `presentationBackgroundInteraction(.enabled)` on `AppearanceSheet`, `UnitConverterSheet`, `FunctionDrawerSheet`, and `ParameterSlidersSheet` so users can adjust themes, units, functions, and live parameter sliders while watching the tape update.
- **Landscape Dynamic Island Width Adaptation (`iOS 27+`)**: Added `#available(iOS 27, *)` `@Environment(\.isDynamicIslandLimitedInWidth)` adaptation in `ScalkLiveActivity` collapsing `compactLeading` to `"λ"` and tightening `compactTrailing` (`<= 5` chars) so answers never clip in landscape Dynamic Island or multi-activity layouts.
- **Native Swipe Actions Container (`iOS 27+`)**: Adopted `#available(iOS 27, *)` `.swipeActionsContainer()` on the tape `ScrollView` with native trailing `Delete` / `Copy` and leading `Insert ans` / `Insert Value` / `Load Input` swipe actions on tape cards, preserving the custom iOS 26 swipe gesture fallback.

### Changed
- **Xcode 27 / iOS 27 SDK (`ITMS-90725`)**: Built with Xcode 27 / iOS 27 SDK while strictly maintaining `IPHONEOS_DEPLOYMENT_TARGET = 26.0` backward compatibility with `#available(iOS 27, *)` guards on all iOS 27-only APIs.
- **License Migration (`MITNC-1.0`)**: Relicensed `scalk-ios` to the MIT + NO CLAUDE License (`MITNC-1.0`, `SPDX-License-Identifier: LicenseRef-MITNC-1.0`, `Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net>`) across `LICENSE`, `NOTICE`, `Core/scalk-core/Cargo.toml` (`license-file = "../../LICENSE"`), source SPDX headers, in-app About/Settings/Guide views, and repository documentation.

## [1.2.2] - 2026-12-19

### Fixed
- **Vector Copyleft Symbol Rendering**: Replaced raw Unicode `U+1F12F` (`🄯`, unsupported in iOS system fonts and rendering as a tofu square `□`) across `AboutSheet`, `AppearanceSheet`, and `HelpReferenceSheet` with a crisp native vector `ScalkCopyleftSymbol` (horizontally mirrored `c.circle` SF Symbol).

## [1.2.1] - 2026-12-19

### Fixed
- **iPadOS 26 & iPhone Landscape Layout Hang**: Eliminated the `@State keypadGridWidth` `.onGeometryChange` layout feedback loop in `PrefixKeypadView` when the scientific prefix column is active (`showScientificColumn == true`), replacing it with a deterministic single-pass `GeometryReader`.
- **iOS 26 Liquid Glass HIG Compliance**: Removed nested `.scalkGlassSurface` around `PrefixKeypadView` on iPadOS and iPhone Landscape floating decks so inner `GlassEffectContainer` keys refract cleanly without nested glass overdraw.

### Added
- Automated `ScalkScreenshotUITests` + `screenshots.yml` GitHub Actions workflow capturing verified flat-RGB App Store screenshots on real iOS 26 iPhone 6.9" and iPad 13" Simulators.

## [1.2.0] - 2026-12-18

### Added
- **Rust Math Core v4.0**:
  - Process-cached immutable prelude (`OnceLock` + `Arc<Closure>`) for O(1) engine startup and opt-in `scalk_analyze_fn_opts_json` cutting plot compute by 60–75%.
  - Natural percentage & relative tolerance arithmetic (`200 + 15%`, `200 - 20%`, `15% of 80`, `4.7kOhm ± 5%`, `pct-change`, `pct-diff`).
  - Simultaneous systems of equations `solve([eq1, eq2], [x, y])` (exact rational linear + bounded damped multi-D Newton-Raphson nonlinear).
  - Programmer bitwise infix operators (`<<`, `>>`, `&`, `|`, `~`, `xor`), fixed-width casts (`u8..u64`, `i8..i64`, `bswap`, `popcnt`, `clz`), and expandable 8/16/32/64-bit **Interactive Bit-Grid Card** with Signed/Unsigned/Hex insert.
  - Mixed-number fractions & imperial feet-inches construction math (`3' 7 3/8" + 1' 11 1/2"` → `5' 6 7/8"`, nearest-`1/16"` tape-measure snap chip).
  - First-class infix parallel operator `||` (`10k || 10k`), standard resistor snapping (`e12`/`e24`/`e96`/`r-pair`), `colebrook`, and HVAC psychrometrics (`dew-point`, `wet-bulb`, `air-enthalpy`).
  - Parametric sweep `table(f, start, end, step)` & interactive financial schedules `amort(principal, rate, months [, extra])` and `invest(...)` rendered as scrollable **Function Table Cards** with headline summary pills, payoff/growth charts, and CSV export.
  - Offline-first 30-currency ISO unit dimension (`USD`, `EUR`, `GBP`, `JPY`, …) + strictly opt-in zero-tracking ECB FX refresh (`CurrencyFXService` + `scalk_set_fx_rates_json` / `scalk_reset_fx_rates`).
  - Buffer-aware `; --- Title` section dividers and live block `subtotal` (long-press `+` with `Σ` glyph, auto-committing pending input).
- **Flagship Visual Chrome & Tactile Craft**:
  - **Pure-Black OLED Mode** (`#000000` canvas on any dark theme) and **Liquid Glass Optical Finish** (`Clear` / `Frosted` / `Matte`) + dark-mode specular top rim.
  - **Synthesized Tactile Key Click Sounds** (`Off` / `Glass` / `Mechanical` via procedural `<12ms` `AVAudioEngine`, honoring Silent Switch).
  - **9 Theme-Matched Alternate App Icons** (Light/Dark/Tinted) with optional `"Match App Icon to Theme"` auto-sync.
  - **Presentation-Only Thousands Grouping** (`Off` / `Comma` / `Thin Space`) across tape, widgets, Dynamic Island, and Action Extension.
  - **Kinetic Tape Print-In** + gliding `matchedGeometryEffect` 2pt focal bar, **Live Syntax-Highlighted Scratchpad** with line-aligned `; =>` margin, and **Typeset Math Inspector** (stacked fractions/radicals/matrices + Copy LaTeX + PNG/PDF export).
  - **iPadOS Pointer Magnetism** (`.hoverEffect`) + Magic Keyboard keycap press echo, bespoke iPhone Landscape floating Liquid Glass deck, **StandBy Giant Editorial Readout** + unit-badged Live Activity, and `Intel One Mono` + Liquid Glass parity in Widgets & Action Extension.
- **Everyday Workflow Superpowers**:
  - **Global Personal Library** (`My Library` in `fx`) auto-loaded across all notebooks, Widgets, Siri, and Action Extension.
  - **Live "What-If" Parameter Sliders Dashboard**, **Scenario Snapshots & Side-by-Side Diff** ("Option A vs B"), **Pinned Notebooks**, and pure-CoreImage **QR / `scalk://import` template sharing**.
  - **50-Step Per-Notebook Undo/Redo** (Shake-to-Undo, `⌘Z`/`⇧⌘Z`, `λ` menu, coalesced scrubs), **Themed Visual Tape Receipt Card** (PNG/PDF, This Section/Full Tape, Theme/Light Paper), 1-hold quick-run menus on `cv` & `fx`, **Interactive Home Screen Quick-Transform Widget** (`+15%`, `+18%`, `÷2`, `°F→°C`, `USD→EUR`), and **Control Center `Copy Last Answer` / `Quick Calculate`** + full Siri/Shortcuts registration.

### Fixed
- Eliminated `ScalkBridge` unsynchronized `JSONDecoder` concurrency race, main-thread cold-start `bird` XPC stall, per-keystroke root SwiftUI re-render cascade, per-row `body` Levenshtein/plot parsing, and Action Extension per-keystroke engine recreation.
- Rewrote `HelpReferenceSheet`, updated `PRIVACY.md` & `AboutSheet`, fixed Light-mode WCAG AA error contrast, VoiceOver labels, Dynamic Type sizing, and gesture isolation.

## [1.1.1] - 2026-12-18

### Fixed
- **Dynamic Island Auto-Show on App Switch**: Eliminated the 180ms debounce race that cancelled `Activity.request()` when swiping away immediately after `=`, started the 15-second stale/fade countdown at app-switch time instead of eval time, preserved manual Pin override when an Auto session is already armed, and migrated legacy Build 16 `"manual"` installs to `.auto` default.

## [1.1.0] - 2026-12-18

### Added
- **Rust Math Core v3.0**:
  - Natural inline unit literals (`5ft`, `120V`, `4.7kOhm`, `100nF`, `25m/s`, `60mph`), bare EE SI suffixes (`4.7k`, `22u`, `100n`, `10M`), inline conversion arrows (`5ft + 18in -> cm`), and auto-scaled SI prefixes in global `Eng` mode (`250 μs`, `4.7 kΩ`).
  - Unified equation solver `solve(lhs = rhs, x)` handling linear, quadratic, polynomial, rational, and auto-bracketed nonlinear equations.
  - Native complex phasor literals (`120∠0°`, `10@60°`) + automatic relative-error `%` chips (`±2.83%`) on GUM `+-` uncertainty results.
  - Compound duration literals (`2h30m + 45m` with `3h 15m` chip) and zero-crate Gregorian calendar date arithmetic (`@2026-05-01 + 90d`, `date-diff`, `today`).
  - C FFI `scalk_analyze_fn_json` computing exact roots, local extrema, y-intercept, definite integral, and derivative samples for smart plots.
- **Flagship iOS 26 Chrome & Motion**:
  - Whole-key Liquid Glass press compression, touch-down Taptic Engine prep, light-mode top specular rim separation, and alternate-glyph bloom pulse on hold.
  - Focal `ans` tape hierarchy with reactive cascade glow + `.contentTransition(.numericText())` rolls.
  - Live input bar horizontal edge-fade masks, rainbow-matched ghost closing `)`, and invalid-eval micro-shake.
  - Editorial smart 2D plots (soft area gradient, root/extrema/intercept magnetic snap, `f'(x)` derivative overlay, shaded `∫` area readout, multi-curve `g(x)` compare + intersections) plus inline Data & Signal plots (vector sparklines/histograms, `linreg` scatter+OLS+`R²`, `fft`, `ode-table`).
  - 220ms theme/accent cross-dissolve, unified modal corner radii, animated `⇄` swap spin, iPadOS `720pt` reading measure + floating Liquid Glass keypad deck, and iOS 26 Clear/Tinted Home Screen widget materiality.
- **Everyday Creature Comforts & Share Sheet Extension**:
  - Smart sanitized paste (`$1,482.35`, `1,200 × 3.5`, `−40°F`, multi-line sums) via native `PasteButton`.
  - Symmetric swipe-right tape flick to copy (matching swipe-left delete), keyboard-free `"Store as Variable"`, 1-tap Smart Error Fix pills under `; !` rows, polar/rect chip swap, and type-aware Matrix/Quantity row hold actions + compact `2×2..4×4` Matrix Builder in `fx`.
  - Sticky & recent unit pairs in `cv` with entry-bar & quantity prefill.
  - **`"Calculate in scalk"` iOS Action Extension** (`com.theesfeld.scalk.action`) evaluating selected math directly from Safari, Mail, Notes, and PDFs.
  - Dedicated **About scalk** sheet (`🄯 COPYLEFT 2027 william@theesfeld.net`, GNU GPLv3-or-later, GitHub links, version diagnostics).

## [1.0.0] - 2026-12-18

### Added
- **Pure-Rust `scalk-core` XCFramework** (`dashu` arbitrary-precision integers, exact rationals, floats, complex numbers, GUM uncertainty, hybrid prefix/PEMDAS/equation/Lisp parser, `;`/`#`/`//` comments, ~100 SI/HVAC/engineering units with `cv`/`conv`/`convert`, 31 CODATA 2022 constants, 118 IUPAC elements, symbolic CAS, linear algebra, FFT, numerical calculus/ODEs, stats, and RFC 8259 JSON / RFC 4180 CSV / Markdown export).
- **2027 iOS 26 / iPadOS 26 Liquid Glass SwiftUI App**: Hybrid Prefix Keypad (auto-space operators + thumb `␣` key + swipe-down Scratchpad Editor), Live Scratchpad Tape with clickable exact/approx chips, 10 WCAG 2.1 AA/AAA themes + 8 adaptive Output Colors + custom `#RRGGBB`, bundled `Intel One Mono` font, `CoreHaptics`, and App Group persistence.
- **Universal iPadOS & Multitasking**: Adaptive Split View, Slide Over, Stage Manager two-pane workspace, multi-notebook iCloud/Files sync, and hardware keyboard Emacs shortcuts (`Ctrl+J`, `Option+;`, `Cmd+,`).
- **Widgets, Control Center & Dynamic Island**: Home/Lock Screen `WidgetKit` widgets, Control Center / Action Button `ControlWidget`, and `ActivityKit` Dynamic Island Live Activity pinning live calculation results.
- **Automated `macos-26` CI & TestFlight Pipeline**: Rust lint/test, XCFramework build, XcodeGen, iPhone & iPad Simulator tests, and App Store Connect API automatic cloud-signed TestFlight uploads.
