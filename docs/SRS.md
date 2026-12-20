# Software Requirements Specification (SRS) — `scalk-ios`

## 1. Purpose & Scope
`scalk-ios` is a universal iOS 26 / iPadOS 26 mathematical, scientific, and engineering scratchpad calculator combining an uncluttered tactile Prefix Keypad with a pure-Rust arbitrary-precision evaluation engine (`ScalkCore.xcframework`).

## 2. Functional Requirements
- **`REQ-IOS-001` Hybrid Language Engine**: Support bare prefix (`* 5 6`, `cv 100 fpm m/s`), PEMDAS (`(2 + 3) * 4 + 2^10`), algebraic equations (`f(x) = x^2 + 2*x + 1`), Lisp-1 S-expressions, and first-class `;`/`;;`/`#`/`##`/`//`/`///` comments with `toggle-comment`.
- **`REQ-IOS-002` Pure-Rust Exact & Scientific Math**: Arbitrary-precision integers/rationals (`dashu`), floats, complex numbers, GUM uncertainties, 8-axis SI dimensional analysis with affine temperatures, 31 CODATA 2022 constants, 118 IUPAC elements, symbolic differentiation/simplification, linear algebra, FFT, numerical calculus, statistics, and engineering/finance/bitwise primitives.
- **`REQ-IOS-003` Zero-Clutter iOS 26 Liquid Glass UX**: Tactile Prefix Keypad with auto-space after operators and dedicated `␣` space key, Live Scratchpad Tape with clickable dual-preview chips, swipe-down Scratchpad Editor, 10 WCAG 2.1 AA/AAA themes, 8 adaptive Output Color accents + custom `#RRGGBB` + live WCAG contrast badge, bundled `Intel One Mono`, and `CoreHaptics`.
- **`REQ-IOS-004` Universal iPhone & iPad Multitasking**: Responsive iPhone portrait/landscape, iPad Split View / Slide Over / Stage Manager (`UIApplicationSupportsMultipleScenes = true`), multi-notebook iCloud Drive / Files persistence, `.scalk`/`.md`/`.json`/`.csv` import-export, and hardware keyboard Emacs shortcuts.
- **`REQ-IOS-005` Widgets, Control Center & Dynamic Island**: Shared App Group (`group.com.theesfeld.scalk`) powering Home/Lock Screen `WidgetKit` widgets, Control Center / Action Button `ControlWidget`, and `ActivityKit` Dynamic Island Live Activities.
- **`REQ-IOS-006` Safety, Bounds & Privacy**: `#![forbid(unsafe_code)]` across the Rust math core, isolated audited C FFI boundary, bounded evaluator steps/depth, Swift 6 `SWIFT_STRICT_CONCURRENCY = complete`, zero telemetry/network calls, and MIT + NO CLAUDE License (`MITNC-1.0`, `SPDX-License-Identifier: LicenseRef-MITNC-1.0`, `Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net>`).
