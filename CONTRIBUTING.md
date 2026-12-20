# Contributing to `scalk-ios`

Thank you for your interest in contributing to **scalk** for iOS & iPadOS!

## Ways to Contribute
- **Report bugs** using the [Bug Report](https://github.com/theesfeld/scalk-ios/issues/new?template=bug_report.yml) form.
- **Suggest enhancements** using the [Feature Request](https://github.com/theesfeld/scalk-ios/issues/new?template=feature_request.yml) form.
- **Submit pull requests** for bug fixes, math/unit additions, accessibility improvements, or tests.

## Local Development & Verification

### 1. Rust Math Core (`Core/scalk-core`)
You can build, lint, and run the entire Rust math test suite on Linux or macOS without Xcode:

```sh
cd Core/scalk-core
cargo clippy --all-targets -- -D warnings
cargo test
```

### 2. iOS / iPadOS App (macOS + Xcode 26)
```sh
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
./scripts/build-xcframework.sh
xcodegen generate
open scalk.xcodeproj
```

## Pull Request Guidelines
1. Fork the repository and create a descriptive branch (`feat/...`, `fix/...`, `docs/...`, `test/...`).
2. Keep changes focused and minimal; include unit tests for any math, parser, or state changes.
3. Use [Conventional Commits](https://www.conventionalcommits.org/) (`feat:`, `fix:`, `perf:`, `docs:`, `test:`, `refactor:`).
4. Ensure all CI checks (`Rust Core & iOS 26 Universal Build/Test`) pass before requesting review.
5. Never commit signing keys, `.p8` files, provisioning profiles, or personal credentials.

## Licensing
All contributions to `scalk-ios` are licensed under the **MIT + NO CLAUDE License (MITNC-1.0)** (`SPDX-License-Identifier: LicenseRef-MITNC-1.0`, see [LICENSE](LICENSE) and [NOTICE](NOTICE)).
