<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="ScalkApp/Assets.xcassets/AppIcon.appiconset/AppIcon-Dark.png">
  <img src="ScalkApp/Assets.xcassets/AppIcon.appiconset/AppIcon-Light.png" alt="scalk app icon" width="112" />
</picture>

# scalk

operator-first prefix & algebraic calculator for iOS & iPadOS

[![CI](https://github.com/theesfeld/scalk-ios/actions/workflows/ci.yml/badge.svg)](https://github.com/theesfeld/scalk-ios/actions/workflows/ci.yml)
[![iOS & iPadOS 26+](https://img.shields.io/badge/iOS%20%2F%20iPadOS-26%2B-0A84FF?logo=apple&logoColor=white)](https://developer.apple.com/ios/)
[![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)](https://swift.org/)
[![Rust Core](https://img.shields.io/badge/Core-Rust-orange?logo=rust&logoColor=white)](Core/scalk-core)
[![License: MITNC-1.0](https://img.shields.io/badge/License-MITNC--1.0-red.svg)](https://github.com/the-shop/mitnc/blob/main/LICENSE)
[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-theesfeld-FFDD00?logo=buymeacoffee&logoColor=111111)](https://buymeacoffee.com/theesfeld)
[![GitHub Sponsors](https://img.shields.io/badge/Sponsor-theesfeld-ea4aaa?logo=githubsponsors&logoColor=white)](https://github.com/sponsors/theesfeld)

[theesfeld.net](https://theesfeld.net)

</div>

---

i built `scalk` because i wanted a calculator where i can hit the operator first and then the numbers — like `* 5 6` → `30` — without fighting parentheses on quick one-off math, while still being able to write normal algebra, functions like `f(x) = x^2 + 2*x + 1`, unit conversions, and multi-line scratchpad work when i need it.

it's free forever, runs 100% offline on device (zero tracking, zero accounts, zero ads), and uses a pure-Rust arbitrary-precision math core under a native SwiftUI interface for iPhone and iPad.

## screenshots

<table>
  <tr>
    <td align="center"><img src="docs/screenshots/01-prefix-tape.png" alt="Prefix keypad and live tape" width="220" /><br /><sub>prefix keypad &amp; tape</sub></td>
    <td align="center"><img src="docs/screenshots/02-unit-converter.png" alt="Unit converter" width="220" /><br /><sub>unit conversions (cv)</sub></td>
    <td align="center"><img src="docs/screenshots/03-calculus-plot.png" alt="Symbolic math and inline plot" width="220" /><br /><sub>symbolic math &amp; plots</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/04-amortization-table.png" alt="Amortization schedule table" width="220" /><br /><sub>schedules &amp; tables</sub></td>
    <td align="center"><img src="docs/screenshots/05-scratchpad-editor.png" alt="Full scratchpad editor" width="220" /><br /><sub>multi-line scratchpad</sub></td>
    <td align="center"></td>
  </tr>
</table>

## what it does

- **prefix, algebra, or lisp**: type `* 5 6`, `(2 + 3) * 4`, `f(x) = x^2 + 1`, or full s-expressions on the same tape.
- **exact math**: arbitrary-precision integers & rationals via `dashu`, with optional decimal, hex, binary, and octal readouts toggled in settings.
- **unit conversions**: `cv 100 fpm m/s`, `conv`, `convert`, or the converter sheet — length, velocity, pressure, power, temperature, currencies, and custom units.
- **scientific & engineering stuff**: symbolic derivatives/integrals, equation solving, matrices, FFT, stats, amortization/investment schedules, bitwise ops, and inline plots.
- **built for iOS & iPadOS**: home & lock screen widgets, control center launch, automatic dynamic island handoff for your last answer when you switch apps, share sheet extension, multi-notebook iCloud/Files sync, themes, and bundled `Intel One Mono`.

## building locally

you can lint and run the entire Rust math engine on Linux or macOS without Xcode:

```sh
make lint
make test
make man-lint
```

to build the iOS/iPadOS app on macOS (Xcode 26 + XcodeGen + Rust iOS targets):

```sh
./scripts/build-xcframework.sh
xcodegen generate
open scalk.xcodeproj
```

## docs & privacy

- [privacy policy](PRIVACY.md) (collects zero user data)
- [setup & TestFlight notes](docs/IOS_SETUP_GUIDE.md)
- [SRS](docs/SRS.md) · [SDD](docs/SDD.md) · [verification](docs/VERIFICATION.md) · [changelog](CHANGELOG.md)
- [contributing](CONTRIBUTING.md) · [security](SECURITY.md)

## license

`Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net>`

source-available under the [MIT + NO CLAUDE License (MITNC-1.0)](LICENSE) (`SPDX-License-Identifier: LicenseRef-MITNC-1.0`, see [the-shop/mitnc](https://github.com/the-shop/mitnc) and [NOTICE](NOTICE)).
