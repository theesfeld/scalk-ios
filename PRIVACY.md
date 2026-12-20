# Privacy Policy — `scalk` for iOS & iPadOS

**Effective Date:** December 19, 2026  
**Copyright & License:** Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net> · MITNC-1.0 (`LicenseRef-MITNC-1.0`)

`scalk` is offline-first, source-available ([MITNC-1.0](LICENSE)), and collects **zero user data**.

- **No Data Collection:** `scalk` does not collect, transmit, sell, or share any personal information, usage telemetry, analytics, crash reports, advertising identifiers, or calculation history.
- **No Third-Party Tracking or Ads:** `scalk` contains zero third-party analytics SDKs and zero advertising networks. By default, `scalk` makes **zero network requests**.
- **Strictly Opt-In Live Currency FX Rates (Off by Default):** Currency conversions use bundled offline reference rates by default. Only if you explicitly turn on **Live ECB Rates** (in *Appearance & Settings* or the *Unit Converter → Currency* tab) does `scalk` perform an anonymous, cookie-less, uncached `GET` request to the public European Central Bank mirror `https://api.frankfurter.app/latest?from=USD` (using an ephemeral `URLSession` with cookies and disk cache disabled). No expressions, identifiers, or personal data are ever sent. Turning Live ECB Rates off immediately reverts the math engine to bundled offline rates.
- **On-Device & Optional iCloud Storage:** Your scratchpad notebooks, scenario snapshots, global personal library, preferences, themes, and calculation history are stored locally on your device (and shared privately between `scalk` and its own Widgets, Live Activities, and Share Sheet Action Extension via the device Keychain). If you explicitly link an iCloud Drive or Files folder, plain-text `.scalk` notebooks sync privately through your personal Apple iCloud Drive container, governed solely by Apple's iCloud privacy policy.
- **Contact & Support:** Questions or issues can be filed at https://github.com/theesfeld/scalk-ios/issues.
