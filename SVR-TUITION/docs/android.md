# Android App (`SVR Flutter` & Legacy TWA Shell)

> **Current Primary Native App:** The production Android/iOS mobile app lives in `SVR Flutter/`. The sections below document the legacy Trusted Web Activity (TWA) shell (`android/`) maintained alongside Flutter.

## 1. Trusted Web Activity (TWA) Architecture

The native Android mobile application for **SVR Tuition** is engineered as a **Trusted Web Activity (TWA)** wrapper using Google Chrome Custom Tabs and the `androidx.browser` library.

### Architectural Advantages
- **Native OS Integration**: Installs from Google Play Store as a native APK/AAB with an app icon, splash screen, launcher intent filters, and hardware acceleration.
- **Zero URL Address Bar**: Cryptographically verified via Digital Asset Links, ensuring the web application runs in full-screen standalone mode without browser UI chrome.
- **Unified Codebase**: Instant deployment of web features, bug fixes, and UI enhancements without requiring users to download app updates for every release.
- **Native Android Hardware Access**: Seamless hardware camera access for homework answer sheet scanning, haptic feedback, and local PDF downloads.

```mermaid
graph TD
    UserApp["SVR Tuition Android App (Launcher Icon)"] --> TWAEngine["TWA Client (androidx.browser:browser:1.8.0)"]
    TWAEngine --> Handshake{"Digital Asset Links Verification"}
    Handshake -->|Valid SHA-256 Fingerprint| Fullscreen["Fullscreen Standalone Native Experience"]
    Handshake -->|Unverified| Fallback["Custom Tab with Browser Address Bar"]
    Fullscreen --> WebApp["https://svr-tuition.vercel.app/login"]
```

---

## 2. Android Project Configuration (`android/app/build.gradle`)

Located in `android/app/build.gradle`:

```groovy
android {
    namespace "com.svrtuition.app"
    compileSdk 36

    defaultConfig {
        applicationId "com.svrtuition.app"
        minSdk 21
        targetSdk 36
        versionCode 7
        versionName "1.0.4"

        resValue "string", "app_name", "SVR Tuition"
        resValue "string", "app_url", "https://svr-tuition.vercel.app/login"
    }

    signingConfigs {
        release {
            storeFile file("svr-tuition-release.jks")
            storePassword System.getenv("KEYSTORE_PASSWORD") ?: keystoreProperties['storePassword']
            keyAlias System.getenv("KEY_ALIAS") ?: keystoreProperties['keyAlias']
            keyPassword System.getenv("KEY_PASSWORD") ?: keystoreProperties['keyPassword']
        }
    }

    buildTypes {
        release {
            minifyEnabled true
            proguardFiles getDefaultProguardFile('proguard-android-optimize.txt'), 'proguard-rules.pro'
            signingConfig signingConfigs.release
        }
    }
}
```

---

## 3. Digital Asset Links Verification

To eliminate the browser address bar, a two-way cryptographic trust relationship is established between the web domain and the Android APK signature.

### 3.1 Server-Side Asset Declaration (Owner Hold Active)

> **Owner Decision (2026-12-25):** Do **not** remove any SHA-256 fingerprint from either file until active Play Console, upload, and debug certificates are verified. Once verified, retain only active certificates and make both files identical.

Asset links currently exist in **two** places:
* Static file: `public/.well-known/assetlinks.json` (6 SHA-256 fingerprints; `next.config.ts` sets `Cache-Control: public, max-age=3600`).
* Dynamic route handler: `src/app/.well-known/assetlinks.json/route.ts` (3 production fingerprints + staging `com.svrtuition.app.staging` differentiation; `max-age=86400` prod / `no-store` staging).

Verify live output before changing either file:
```bash
curl -i https://svr-tuition.vercel.app/.well-known/assetlinks.json
```

---

## 4. Keystore & Release Signing Configuration

The cryptographic signing key is located at `android/svr-tuition-release.jks`. Credentials can be supplied either via `android/keystore.properties` or environment variables:

```properties
# android/keystore.properties
storeFile=svr-tuition-release.jks
storePassword=YourKeystorePassword
keyAlias=svr-tuition-key
keyPassword=YourKeyPassword
```

---

## 5. Compiling Android Release Artifacts

Ensure you have JDK 17 configured and Android SDK Build Tools 36 installed.

### 5.1 Build Android App Bundle (AAB) for Google Play Console
```bash
cd android
./gradlew bundleRelease
```
*Output: `android/app/build/outputs/bundle/release/app-release.aab`*

### 5.2 Build Standalone Signed APK (for direct sideload testing)
```bash
cd android
./gradlew assembleRelease
```
*Output: `android/app/build/outputs/apk/release/app-release.apk`*

---

## 6. Google Play Store Submission Guide

The metadata and asset kits are fully prepared in [`PLAY_STORE_METADATA.md`](file:///c:/Users/ajith/OneDrive/Desktop/SVR%20TUITION/SVR-TUITION/PLAY_STORE_METADATA.md).

### 6.1 Store Listing Information
- **App Name**: `SVR Tuition`
- **Short Description**: `Your complete tuition management app: Attendance, Homework, Tests & Fee Tracking.` (78/80 characters)
- **Category**: `Education`
- **Content Rating**: `Everyone / 3+` (IARC)
- **Support Contact**: `svr.tuition.official@gmail.com`
- **Privacy Policy URL**: `https://svr-tuition.vercel.app/privacy`
- **Account Deletion URL**: `https://svr-tuition.vercel.app/delete-account`

### 6.2 App Access Credentials for Google Play Reviewers
Under **App Content $\rightarrow$ App Access $\rightarrow$ All or some functionality is restricted**:
- **Access Name**: `Demo Student Account`
- **Username / Email**: `student.demo@svrtuition.com`
- **Password**: `Student@2026`
- **Instructions**:
  > "Log in with the provided student credentials to test the student dashboard, homework submissions, exam results, and attendance records."

### 6.3 Data Safety Questionnaire Summary
- **Personal Information**: Name, Email, Phone number (Collected for app functionality; never shared).
- **Financial Information**: User payment receipts (Collected for fee ledger reconciliation; never shared).
- **Photos & Documents**: Homework answer sheets and question paper PDFs.
- **Encryption in Transit**: Yes (HTTPS / TLS 1.3 enforced).
- **Account Deletion**: Yes (In-app and via web URL).
