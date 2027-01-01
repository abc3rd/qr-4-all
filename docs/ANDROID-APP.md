# MyQR Android app

Trusted Web Activity (TWA) wrapper for https://myqr.omegaui.com — the same
dashboard, scan, Purpose, sequence, circles and analytics as the web product.
Scanning a printed MyQR code with the phone camera opens the result first;
no setup is required to use someone else's code, and the scanner's own QR is
the bonus learned after.

- Package: `com.omegaui.myqr`
- Version: 1.0.0 (versionCode 1)
- minSdk 24, targetSdk 36, compileSdk 36
- Start URL: `/dashboard`; shortcuts: Dashboard, Tools, Help
- Deep links: `https://myqr.omegaui.com/...` autoVerify (scan links `/r/<code>` open in app)
- Privacy: https://myqr.omegaui.com/privacy
- Delete account: https://myqr.omegaui.com/delete-account
- Asset links: `public/.well-known/assetlinks.json` (upload cert SHA-256;
  add/replace with the Play App Signing SHA-256 after the Play app is created)

## Build (unsigned)

Requires JDK 17 and Android SDK 36. Create `android/local.properties` with
`sdk.dir=<your Android SDK>` (never commit it), then:

```
cd android
./gradlew :app:bundleRelease
```

Output: `app/build/outputs/bundle/release/app-release.aab` (unsigned).

Note: `gradle/wrapper/gradle-wrapper.jar` is a binary and is not in this PR;
regenerate it with `gradle wrapper --gradle-version 8.11.1` or open the
project in Android Studio, which restores the wrapper.

## Signing / Play gate

Nothing here is signed or submitted. Brad signs locally with the existing
`omega-new-apps-upload.jks` keystore (masked passphrase, never in chat or
repo), then exact-release approval before any Play Internal/Production step.

Verified 2027-01-01: unsigned release AAB built from this source,
package `com.omegaui.myqr`, min24/target36, jarsigner: unsigned.
Play assets (icon 512, feature graphic 1024x500, 5 screenshots 1080x1920)
are prepared with the build packet; screenshots show real MyQR screens:
Purpose, bonus own QR, setup complete, step confirmed, return sign-in.
