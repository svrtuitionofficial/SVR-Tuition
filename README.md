# SVR Tuition — Unified Monorepo

Welcome to the official repository for **SVR Tuition**. This monorepo houses the web application & backend API, the cross-platform React Native mobile application, and the Flutter mobile application.

---

## 📁 Repository Structure

```
SVR/
├── SVR-TUITION/             # Next.js 16 Web Application & Vercel API Routes
│   ├── src/
│   │   ├── app/             # App Router (pages & /api serverless endpoints)
│   │   ├── components/      # UI components (Tailwind, Lucide)
│   │   └── lib/             # Supabase server client, Google Drive/Sheets utilities
│   ├── supabase/
│   │   └── migrations/      # 25 PostgreSQL schema migrations & RLS policies
│   └── package.json
│
├── svr-tuition-mobile/      # React Native Mobile App (Expo SDK 57)
│   ├── src/
│   │   ├── components/      # Native UI elements, Reanimated sheets, headers
│   │   ├── context/         # AuthProvider & session state
│   │   ├── navigation/      # Role-based navigation trees (Student, Staff, Admin)
│   │   ├── screens/         # Native screens by role
│   │   └── lib/             # Supabase JS client, storage, offline queue
│   ├── assets/              # App icons, splash screens, avatar assets
│   ├── app.json             # Expo configuration
│   └── package.json
│
├── SVR Flutter/             # Flutter Mobile Application
│   ├── lib/                 # Core Flutter application, screens, widgets, state
│   ├── android/             # Native Android configuration
│   ├── ios/                 # Native iOS configuration
│   ├── test/                # Unit, widget, and layout tests
│   └── pubspec.yaml
│
└── README.md
```

---

## 🚀 Getting Started

### 1. Web & Backend (`SVR-TUITION`)
```bash
cd SVR-TUITION
npm install
npm run dev
```
Open [http://localhost:3000](http://localhost:3000) to view the web dashboard.

### 2. Mobile App (`svr-tuition-mobile`)
```bash
cd svr-tuition-mobile
npm install
npx expo start
```
Run on an Android device/emulator:
```bash
npx expo run:android
```

### 3. Flutter Mobile App (`SVR Flutter`)
```bash
cd "SVR Flutter"
flutter pub get
flutter run
```

---

## 🔒 Security Notice
Environment files containing secrets (`.env`, `.env.local`, `final.env`, `env.json`) are strictly excluded from version control. Configure local environment variables using the respective `.env.example` templates.
