# SVR Tuition on iPhone and Mac

The existing [SVR Tuition web app](https://svr-tuition.vercel.app/) is available now. Its standalone manifest starts at `/login`.

- **iPhone or iPad:** Open the site in Safari. Tap Share, choose Add to Home Screen, enable Open as Web App if shown, and tap Add. [Apple instructions](https://support.apple.com/guide/iphone/bookmark-a-website-iph42ab2f3a7/ios)
- **Mac:** In Safari on macOS Sonoma or later, open the site and choose File → Add to Dock. It remains usable in a browser on other supported systems. [Apple instructions](https://support.apple.com/en-ca/104996)

The web app uses the existing SVR Tuition service. Verify any required offline, notification, camera and payment workflows separately.

## Native builds

The manual workflow at `.github/workflows/apple-build.yml` has separate iPhone and Mac jobs. Once the workflow is available on the default branch for manual dispatch, set `APPLE_SUPABASE_URL`, `APPLE_SUPABASE_ANON_KEY` and `APPLE_API_URL` as repository variables. Use the public client anon key. Run Apple native builds from the Actions tab. The workflow pins Flutter 3.47.6 and builds with the package lockfile. This workflow has not been executed on a Mac.

| Target | Build output | User distribution |
| --- | --- | --- |
| iPhone or iPad with iOS 15 or later | Unsigned device `.app` in a CI ZIP | From a Mac runner with Xcode and Apple distribution signing, run `flutter build ipa` with the same build config and upload the signed archive to App Store Connect for TestFlight. Invite the iPhone user from TestFlight. |
| Mac with macOS 12 or later as configured | Development `.app` in a ZIP | Verify supported macOS versions and architectures on the compiled binary. Use Developer ID signing and notarization for a downloadable ZIP or DMG, or sign for the Mac App Store. |

The Android APK remains Android only. The cross-platform install option is the web app. Native builds still need Apple device verification, Apple signing and a macOS runner. iPhone push additionally needs the matching Firebase Apple configuration and APNs setup. The Mac target uses the generated native runner, has sandbox networking and user-selected file access, and registers the existing auth callback scheme. Verify OAuth, file handling, payment links and startup on Mac before distribution.

The web home page and login page returned HTTP 200. Xcode plist and entitlement files parsed as XML and the workflow parsed as YAML on Windows. Flutter for Windows does not expose the iOS or macOS build subcommands.

[Flutter iOS deployment](https://docs.flutter.dev/deployment/ios) · [Flutter macOS deployment](https://docs.flutter.dev/deployment/macos) · [Apple Developer Program](https://developer.apple.com/programs)
