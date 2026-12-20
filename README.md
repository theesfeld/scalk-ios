<div align="center">

<img src="ScalkApp/Assets.xcassets/AppIcon.appiconset/AppIcon-Light.png" alt="scalk iOS 26 Liquid Glass App Icon" width="128" />

# 𝛌 `scalk` for iOS & iPadOS

**A flagship 2027 iOS 26 / iPadOS 26 prefix Lisp math, science & engineering calculator — pure-Rust arbitrary-precision engine + native Swift 6 & SwiftUI Liquid Glass.**

*Tactile Prefix Keypad (`× 5 ␣ 6 =`) · Live Scratchpad Tape · PEMDAS · Algebraic Equations (`f(x) = x^2 + 2*x + 1`) · Full Lisp-1 · Widgets & Dynamic Island*

[![iOS 26 CI](https://github.com/theesfeld/scalk-ios/actions/workflows/ci.yml/badge.svg)](https://github.com/theesfeld/scalk-ios/actions/workflows/ci.yml)
[![iOS 26+](https://img.shields.io/badge/iOS%20%2F%20iPadOS-26.0%2B-0A84FF?logo=apple&logoColor=white)](https://developer.apple.com/ios/)
[![Swift 6](https://img.shields.io/badge/Swift-6.0%20Strict%20Concurrency-F05138?logo=swift&logoColor=white)](https://swift.org/)
[![Rust Core](https://img.shields.io/badge/Core-Pure%20Rust%20XCFramework-orange?logo=rust&logoColor=white)](Core/scalk-core)
[![License: MITNC-1.0](https://img.shields.io/badge/License-MITNC--1.0-red.svg)](https://github.com/the-shop/mitnc/blob/main/LICENSE)

`Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net>`

</div>

---

## Why `scalk` on iPhone & iPad?

Desktop [`scalk`](https://github.com/theesfeld/scalk) brought Emacs `*scratch*` operator-first math (`* 5 6` → `30`) to Linux. **`scalk-ios`** reimagines that workflow natively for **iOS 26 & iPadOS 26**:

- **Zero-Clutter Hybrid Prefix Keypad + Live Scratchpad Tape**:
  - Tap **`×`** (auto-inserts `* `), **`5`**, thumb **`␣`** (Space), **`6`**, **`=`** → **`30`**.
  - Top live tape shows exact rationals with clickable Liquid Glass dual-preview chips (`355/226` `[≈ 1.57079646017699]` `[0x...]` `[0b...]`), italic `;`/`#`/`//` comments, and tap-to-insert `ans`.
  - Swipe down on the keypad (or tap `⌨`) to expand into full multi-line **Scratchpad Editor Mode** with a Liquid Glass keyboard accessory bar (`(`, `)`, `␣`, `cv`, `f(x)=`, `;`, `Eval`).
- **2027 iOS 26 / iPadOS 26 Native Craft**:
  - Native **Liquid Glass** (`.glassEffect`, `GlassEffectContainer`) with automatic Reduce Transparency & High Contrast fallbacks.
  - **10 WCAG 2.1 AA/AAA Themes** (`Auto`, `Noctalia`, `Daylight`, `Catppuccin`, `Gruvbox`, `Nord`, `Dracula`, `Sol Dark`, `Sol Light`, `High Contrast`) + **8 Adaptive Output Color Swatches** + custom `#RRGGBB` with live WCAG contrast badge + bundled **Intel One Mono** font.
  - **Universal iPhone & iPad Multitasking**: iPhone Portrait & Landscape (expanded scientific bank), iPad Split View, Slide Over, Stage Manager dual-pane notebooks, and full **hardware keyboard Emacs parity** (`Ctrl+J`, `Cmd+Return`, `Option+;`, `Cmd+,`).
  - **Widgets, Control Center & Dynamic Island**: Home Screen & Lock Screen `WidgetKit` widgets, Control Center / Lock Screen / Action Button `ControlWidget` quick-launch, and **Dynamic Island Live Activity** pinning live calculations (`λ  355/226`).
  - **100% Offline, Zero Tracking, Multi-Notebook iCloud & Files I/O**: Import/Export `.scalk`, Markdown `.md` notebooks, RFC 8259 `.json`, and RFC 4180 `.csv`.

## Pure-Rust Core Architecture

```mermaid
flowchart LR
    UI["Swift 6 / SwiftUI Liquid Glass<br/>iPhone · iPad · Widgets · Dynamic Island"] --> Bridge["ScalkBridge (Sendable C ABI)<br/>Core/ScalkCore.xcframework"]
    Bridge --> Parser["Hybrid Lexer & Parser<br/>Prefix · PEMDAS · f(x) · Lisp · ;/#///"]
    Parser --> Eval["Iterative CEK Evaluator<br/>dashu Exact Int/Rat/Float + Complex + GUM"]
    Eval --> Sci["SI Units (cv/conv) · CODATA 2022 · IUPAC 118<br/>Symbolic CAS · LinAlg · FFT · ODE · Stats · Export"]
```

## Build, CI & TestFlight

- **Rust Core Verification (Linux or macOS)**:
  ```bash
  make core-lint && make core-test
  ```
- **iOS 26 XCFramework + XcodeGen + Simulator CI**: Runs automatically on GitHub Actions **`macos-26`** ([`.github/workflows/ci.yml`](.github/workflows/ci.yml)).
- **TestFlight Release**: See [docs/IOS_SETUP_GUIDE.md](docs/IOS_SETUP_GUIDE.md) and [`.github/workflows/testflight.yml`](.github/workflows/testflight.yml).

## Documentation & License

- [Setup & TestFlight Guide](docs/IOS_SETUP_GUIDE.md) · [Privacy Policy](PRIVACY.md)
- [SRS](docs/SRS.md) · [SDD](docs/SDD.md) · [Verification Matrix](docs/VERIFICATION.md) · [Changelog](CHANGELOG.md)
- **License**: `Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net>` — Source-Available under the [MIT + NO CLAUDE License (MITNC-1.0)](LICENSE) (`SPDX-License-Identifier: LicenseRef-MITNC-1.0`, upstream spec: [the-shop/mitnc](https://github.com/the-shop/mitnc); see [NOTICE](NOTICE)).
