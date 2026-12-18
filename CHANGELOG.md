# Changelog

All notable changes to `scalk-ios` are documented here.
Format: [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/) · [SemVer 2.0.0](https://semver.org/).

## [1.0.0] - 2026-12-18

### Added
- **Pure-Rust `scalk-core` XCFramework** (`dashu` arbitrary-precision integers, exact rationals, floats, complex numbers, GUM uncertainty, hybrid prefix/PEMDAS/equation/Lisp parser, `;`/`#`/`//` comments, ~100 SI/HVAC/engineering units with `cv`/`conv`/`convert`, 31 CODATA 2022 constants, 118 IUPAC elements, symbolic CAS, linear algebra, FFT, numerical calculus/ODEs, stats, and RFC 8259 JSON / RFC 4180 CSV / Markdown export).
- **2027 iOS 26 / iPadOS 26 Liquid Glass SwiftUI App**: Hybrid Prefix Keypad (auto-space operators + thumb `␣` key + swipe-down Scratchpad Editor), Live Scratchpad Tape with clickable exact/approx chips, 10 WCAG 2.1 AA/AAA themes + 8 adaptive Output Colors + custom `#RRGGBB`, bundled `Intel One Mono` font, `CoreHaptics`, and App Group persistence.
- **Universal iPadOS & Multitasking**: Adaptive Split View, Slide Over, Stage Manager two-pane workspace, multi-notebook iCloud/Files sync, and hardware keyboard Emacs shortcuts (`Ctrl+J`, `Option+;`, `Cmd+,`).
- **Widgets, Control Center & Dynamic Island**: Home/Lock Screen `WidgetKit` widgets, Control Center / Action Button `ControlWidget`, and `ActivityKit` Dynamic Island Live Activity pinning live calculation results.
- **Automated `macos-26` CI & TestFlight Pipeline**: Rust lint/test, XCFramework build, XcodeGen, iPhone & iPad Simulator tests, and App Store Connect API automatic cloud-signed TestFlight uploads.
