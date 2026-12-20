# `scalk-ios` — Baby-Steps Setup Guide (Everything *You* Need to Do)

Follow these steps in order. You do **not** need a Mac or Xcode — GitHub Actions (`macos-26`) handles the Rust XCFramework build, Xcode 26 compilation, signing, archiving, and TestFlight upload automatically.

---

## Step 1: Flip `theesfeld/scalk-ios` to Public (10 seconds)

Once the repo is created and pushed, run this single command in your terminal (our local safety hook creates new repos private by default):

```bash
gh repo edit theesfeld/scalk-ios --visibility public --accept-visibility-change-consequences
```

---

## Step 2: Register the App IDs & App Group in Apple Developer Portal (2 minutes)

1. Go to **[developer.apple.com/account](https://developer.apple.com/account)** and sign in.
2. Click **Certificates, Identifiers & Profiles** → **Identifiers**.
3. **Create the App Group first**:
   - Click **`+`** → choose **App Groups** → **Continue**.
   - **Description**: `scalk Shared Group`
   - **Identifier**: `group.com.theesfeld.scalk`
   - Click **Continue** → **Register**.
4. **Create the Main App ID**:
   - Click **`+`** → **App IDs** → **Continue** → **App** → **Continue**.
   - **Description**: `scalk`
   - **Bundle ID** (Explicit): `com.theesfeld.scalk`
   - Under **Capabilities**, check:
     - ✅ **App Groups** → click **Edit/Configure** → check `group.com.theesfeld.scalk`
     - ✅ **iCloud** → check **Include CloudKit support / iCloud Documents** (for iCloud Drive multi-notebook sync)
   - Click **Continue** → **Register**.
5. **Create the Widget & Dynamic Island Extension App ID**:
   - Click **`+`** → **App IDs** → **Continue** → **App** → **Continue**.
   - **Description**: `scalk Widgets`
   - **Bundle ID** (Explicit): `com.theesfeld.scalk.widgets`
   - Under **Capabilities**, check:
     - ✅ **App Groups** → click **Edit/Configure** → check `group.com.theesfeld.scalk`
   - Click **Continue** → **Register**.

---

## Step 3: Create the App Record in App Store Connect (2 minutes)

1. Go to **[appstoreconnect.apple.com](https://appstoreconnect.apple.com)** → **My Apps** → click **`+`** → **New App**.
2. Fill in:
   - **Platforms**: ✅ **iOS** *(automatically includes iPhone & iPad)*
   - **Name**: `scalk` *(optional subtitle later: `Prefix Math & Scratchpad`)*
   - **Primary Language**: `English (U.S.)`
   - **Bundle ID**: select `com.theesfeld.scalk`
   - **SKU**: `scalk-ios-001`
   - **User Access**: `Full Access`
3. Click **Create**.

> [!TIP]
> You do **not** need screenshots, pricing, or App Review info yet just to test on **TestFlight** — only the app record needs to exist.

---

## Step 4: Add the 4 Secrets to `theesfeld/scalk-ios` (2 minutes)

These are the **exact same 4 secrets** you already created for `CPOR-iOS`!

1. Open **[github.com/theesfeld/scalk-ios/settings/secrets/actions](https://github.com/theesfeld/scalk-ios/settings/secrets/actions)**.
2. Click **New repository secret** and add these **4 exact names**:

| Secret Name | Where to Get It |
| :--- | :--- |
| `APPLE_TEAM_ID` | Your 10-character Apple Developer Team ID ([developer.apple.com/account](https://developer.apple.com/account) → Membership Details — same value as `CPOR-iOS`). |
| `ASC_ISSUER_ID` | App Store Connect → **Users and Access** → **Integrations** → **App Store Connect API** → **Issuer ID** (UUID at top of page). |
| `ASC_KEY_ID` | Same page → the 10-character **Key ID** of your App Store Connect API key (must have **App Manager** or **Admin** role). |
| `ASC_PRIVATE_KEY_P8` | The full raw text of your downloaded `AuthKey_<KEY_ID>.p8` file (including its opening and closing header/footer lines). If you didn't keep the `.p8` from `CPOR-iOS`, click **`+`** on that App Store Connect API page to generate a fresh key (`scalk-ci`, role: **App Manager**) and download its `.p8`. |

*(Or from your terminal:)*
```bash
gh secret set APPLE_TEAM_ID -R theesfeld/scalk-ios
gh secret set ASC_ISSUER_ID -R theesfeld/scalk-ios
gh secret set ASC_KEY_ID -R theesfeld/scalk-ios
gh secret set ASC_PRIVATE_KEY_P8 -R theesfeld/scalk-ios < AuthKey_XXXXXXXXXX.p8
```

---

## Step 5: Trigger Your First TestFlight Build (1 click)

1. Go to **[github.com/theesfeld/scalk-ios/actions](https://github.com/theesfeld/scalk-ios/actions)**.
2. Click **TestFlight Release** in the left sidebar → click **Run workflow** → **Run workflow**.
3. Wait ~6–10 minutes for `macos-26` to compile `scalk_core.xcframework`, archive the iOS 26 app + Widget/Dynamic Island extension, cloud-sign via App Store Connect API, and upload straight to TestFlight.
4. Once Apple finishes processing (~5 min), open **TestFlight** on your iPhone & iPad and install **`scalk`**!

---

## Step 6: Public App Store Submission (Whenever You're Ready Later)

1. In App Store Connect → **App Privacy** → **Get Started** → **No, we do not collect data from this app** → **Publish** *(gives you the clean "Data Not Collected" privacy badge)*.
2. In **Pricing and Availability** → set Price to **`\$0.00 (Free)`**.
3. In **App Information**:
   - **Category**: `Utilities` (secondary: `Productivity` or `Education`)
   - **Attribution / Copyright field (required by App Store Connect)**: `© 2026 TJ Theesfeld <william@theesfeld.net> (MITNC-1.0)`
   - **Support URL**: `https://github.com/theesfeld/scalk-ios/issues`
   - **Privacy Policy URL**: `https://github.com/theesfeld/scalk-ios/blob/main/PRIVACY.md`
4. Attach your TestFlight build, upload iPhone & iPad screenshots, and click **Add for Review**!
