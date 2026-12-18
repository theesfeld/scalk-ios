# Verification & Validation Matrix — `scalk-ios`

| Requirement | Verification Method | Gate / Test Artifact |
| --- | --- | --- |
| `REQ-IOS-001` Hybrid Language Engine | Automated Rust Unit & FFI Tests | `Core/scalk-core` `cargo test` + `ScalkTests/ScalkBridgeTests.swift` |
| `REQ-IOS-002` Pure-Rust Math & Science | Automated Rust Unit Tests | `Core/scalk-core` `cargo test` (prefix, PEMDAS, equations, units, CODATA, IUPAC, CAS, LinAlg, FFT, ODE, JSON/CSV/MD) |
| `REQ-IOS-003` iOS 26 Liquid Glass & Themes | Automated WCAG Tests + Xcode 26 Build | `ScalkTests/ScalkBridgeTests.swift` + `xcodebuild test` on iOS 26 Simulator |
| `REQ-IOS-004` Universal iPhone/iPad & I/O | iPhone & iPad Simulator Builds + Tests | `.github/workflows/ci.yml` (`macos-26` iPhone + iPad destinations) |
| `REQ-IOS-005` Widgets & Dynamic Island | Extension Target Compilation + Snapshot Tests | `project.yml` `ScalkWidgets` target + `ScalkBridgeTests.swift` |
| `REQ-IOS-006` Bounds, Safety & Concurrency | Zero-Warning Clippy + Swift 6 Strict Mode | `cargo clippy --all-targets -- -D warnings`, `SWIFT_STRICT_CONCURRENCY = complete`, `agy-harness audit` |
