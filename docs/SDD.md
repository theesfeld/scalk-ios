# Software Design Description (SDD) — `scalk-ios`

## 1. Architecture Overview
`scalk-ios` splits cleanly into two compiled layers connected by a 12-function UTF-8 JSON C ABI (`Core/scalk-core/include/scalk_core.h`):
1. **`Core/scalk-core` (Rust 2024)**: Pure-Rust arbitrary-precision engine (`dashu-int`, `dashu-ratio`, `dashu-float`) compiled via `scripts/build-xcframework.sh` into static `Core/ScalkCore.xcframework` (`aarch64-apple-ios` + `aarch64-apple-ios-sim`).
2. **`ScalkApp` & `ScalkWidgets` (Swift 6.0 / SwiftUI, iOS 26.0+)**:
   - `ScalkApp/Design/`: `ScalkTheme.swift` (10 WCAG palettes + 8 dual-mode output accents + `.glassEffect` / `GlassEffectContainer` helpers), `HapticsEngine.swift`, `AppPreferences.swift` (App Group persisted).
   - `ScalkApp/App/`: `ScalkBridge.swift` (`Sendable` lock-guarded FFI wrapper), `ScalkSessionStore.swift` (`@Observable @MainActor`), `ScalkDocumentIO.swift` (iCloud/Files `.scalk`/`.md`/`.json`/`.csv`), `LiveActivityManager.swift`, `ScalkApp.swift`.
   - `ScalkApp/Views/`: `ScalkRootView.swift`, `ScratchpadTapeView.swift`, `PrefixKeypadView.swift`, `ScalkSyntaxHighlighter.swift`, and 5 interactive sheets (`UnitConverterSheet`, `FunctionDrawerSheet`, `AppearanceSheet`, `NotebookSidebarView`, `HelpReferenceSheet`).
   - `ScalkWidgets/`: `ScalkQuickWidget`, `ScalkControlWidget`, `ScalkLiveActivity`, `ScalkIntents`.

## 2. Governing Standards & Verified Versions
- **Swift**: Swift 6.0 strict concurrency (`SWIFT_STRICT_CONCURRENCY = complete`), iOS/iPadOS 26.0 SDK (`macos-26` GitHub Actions runner).
- **Rust**: Rust 2024 edition (`#![forbid(unsafe_code)]` on `src/engine/`), `dashu` pure-Rust arbitrary-precision arithmetic.
- **Formats & Accessibility**: RFC 8259 (JSON), RFC 4180 (CSV), RFC 3339 UTC, WCAG 2.1 AA/AAA, Apple iOS 26 Liquid Glass HIG, SemVer 2.0.0, Keep a Changelog 1.1.0, MITNC-1.0 (`LicenseRef-MITNC-1.0`, `Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net>`).
