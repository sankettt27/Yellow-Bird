# 🚌 YellowBird — Real-Time School & College Bus Tracking System

<div align="center">

[![Flutter](https://img.shields.io/badge/Mobile-Flutter%20%26%20Dart%20APK-02569B?logo=flutter&logoColor=white)](#)
[![Firebase](https://img.shields.io/badge/Cloud-Firebase%20Auth%20%C2%B7%20Firestore%20%C2%B7%20RTDB-FFCA28?logo=firebase&logoColor=black)](#)
[![FastAPI](https://img.shields.io/badge/Backend-FastAPI%20Python-009688?logo=fastapi&logoColor=white)](#)
[![React](https://img.shields.io/badge/Admin%20Portal-React%2019%20TypeScript-61DAFB?logo=react&logoColor=white)](#)
[![Electron](https://img.shields.io/badge/Desktop-Electron%20.exe-47848F?logo=electron&logoColor=white)](#)
[![License](https://img.shields.io/badge/License-Proprietary-red)](#-license)

**A zero-hardware campus transportation ecosystem — Native Flutter Android APK (`v1.0.9`), Firebase real-time telemetry, FastAPI backend, and Web/Windows Desktop Admin Portal.**

</div>

---

## 📌 Project Overview

YellowBird is an end-to-end campus transportation management and real-time bus tracking platform. It turns a driver's Android smartphone into a background GPS transmitter using a **native Flutter + Dart mobile application** backed by **Firebase (`Auth`, `Cloud Firestore`, `Realtime Database`, `FCM`)** for instant mobile performance, while keeping the **Admin Web & Windows Desktop (`.exe`) Portal** synced with **FastAPI + PostgreSQL**.

**Android App (Native Flutter APK v1.0.9):** [Download Latest APK](https://yellow-bird-eosin.vercel.app/YellowBird.apk)

---

## 🎯 Problem Statement

Traditional school and college bus tracking requires expensive dedicated GPS hardware (`₹5,000–₹15,000` per bus), SIM data plans, and maintenance technicians. Students, staff, and campus coordinators lack real-time visibility and depend on manual phone calls to locate buses.

---

## 🎯 Objectives

- **Eliminate hardware costs** — use the driver's smartphone with native Android foreground GPS tracking and an offline telemetry queue.
- **Native mobile speed** — run mobile reads directly against Firebase (`Firestore` + `Realtime Database`) for `~100–400 ms` screen loads and live map updates.
- **Support bidirectional daily operations** — configure every route once and execute both **Home → College** and **College → Home** trips with direction-aware stop progression.
- **Empower all 5 roles** — Super Admin / School Admin, Bus Coordinator, Driver, Student, and Staff from one unified ecosystem.

---

## ✨ Key Features by Role

| Role | Platform | Core Features |
|---|---|---|
| **Driver** | Flutter APK | Active bus & route selection (synced with Admin), bidirectional trips (`Home → College` / `College → Home`), native Kotlin foreground GPS service, offline GPS buffer, direction-aware stop timeline, trip-lock & auto-recovery |
| **Bus Coordinator** | Flutter APK | Shared Operator workspace + GPS & Nashik landmark search **Live Route Builder**, editable stop order, submission to Admin approval queue |
| **Student** | Flutter APK | Firestore-first active bus directory, search by bus/route, live bus location on `View Trip` map, automatic assigned stop highlight + manual stop preview, instant Ended/Inactive detection, push alerts |
| **Staff** | Flutter APK | Dedicated Staff identity sharing the fast live tracking map, campus bus search, stop timeline, and alerts |
| **School / Super Admin** | Web & Electron `.exe` | Fleet dashboard, **Students** & **Staff** enrollment with direct email/password login + Eye toggle, `.xlsx` bulk import + downloadable templates, route review & approval queue, live fleet map, trip reports, auto PostgreSQL → Firebase mirror sync |

---

## 🛠️ Technology Stack

| Layer | Technology |
|---|---|
| **Mobile App** | **Flutter & Dart** (Native Android APK `v1.0.9+10`), Material UI, `flutter_map`, native Android Kotlin foreground location service + offline SQLite/queue bridge |
| **Mobile Realtime & Auth** | **Firebase Authentication**, **Cloud Firestore**, **Firebase Realtime Database**, **Firebase Cloud Messaging (FCM)** |
| **Admin Portal** | React 19, TypeScript, TailwindCSS, TanStack Query, Framer Motion, Leaflet |
| **Desktop App** | Electron (Windows Admin Portal `.exe`) |
| **Backend API** | FastAPI (Python 3.11), SQLAlchemy 2.0 Async, Pydantic, OSRM road geometry |
| **Primary Database** | PostgreSQL (`asyncpg` + SSL in production), SQLite (local development) |
| **Deployment** | Render (Backend API + Firebase mirror sync), Vercel (Admin Web Portal + APK hosting) |

---

## ⚙️ How It Works

```
Admin Portal (Web / Electron .exe) → FastAPI + PostgreSQL
  └─ Automatically mirrors Users, Buses, Routes, Students, and Staff to Firebase

Bus Coordinator (Flutter APK)
  └─ Uses GPS / Nashik landmark search in Live Route Builder → Submits route to Admin Approval Queue

Driver (Flutter APK)
  └─ Selects authorized active Bus, Route, & Direction (Home→College / College→Home)
      └─ Taps "Start Trip" (verifies Device Location + Always-On background permission)
          └─ Streams live GPS to Firebase RTDB + Firestore (with offline queue + background Admin sync)

Student & Staff (Flutter APK)
  └─ Reads Firestore-first campus buses, routes, & live RTDB coordinates (~100–400 ms)
      └─ Views live bus marker, road polyline, assigned stop highlight, and Ended/Inactive status instantly
```

---

## 🏗️ System Architecture

```
┌──────────────────────────┐    RTDB / Firestore     ┌──────────────────────────────┐
│   Driver / Coordinator   │ ─────────────────────►  │   Firebase Cloud Ecosystem   │
│   Native Flutter APK     │                         │   Auth · Firestore · RTDB    │
└──────────────────────────┘                         │   FCM Push Notifications     │
                                                     └──────────────┬───────────────┘
┌──────────────────────────┐   Direct Live Streams                  │
│   Student / Staff App    │ ◄──────────────────────────────────────┘
│   Native Flutter APK     │   (Firestore-First + Instant RTDB Telemetry)
└──────────────────────────┘
                                                     ▲ Firebase Admin Bridge Sync
┌──────────────────────────┐      HTTPS REST API     │
│   Admin Portal           │ ─────────────────────►  ┌──────────────────────────────┐
│   React 19 / Electron    │                         │   FastAPI + PostgreSQL       │
└──────────────────────────┘                         │   Auth, Routes, Bulk Upload  │
                                                     └──────────────────────────────┘
```

---

## 📂 Project Structure

```
YellowBird/
├── backend/                        # FastAPI Python server
│   ├── app/
│   │   ├── api/routes/             # Auth, Buses, Coordinators, Drivers, Routes, Staff, Students, Tracking, Users
│   │   ├── core/                   # Config, Database, Security, Firebase Bridge & Mirror Sync, Rider Provisioning, Routing
│   │   ├── models/                 # SQLAlchemy ORM models (School, User, Driver, Staff, Student, Bus, Route, Trip)
│   │   └── schemas/                # Pydantic request/response schemas
│   ├── migrate_db.py               # Schema migration helper
│   └── requirements.txt
│
├── frontend/                       # React 19 + TypeScript Admin Web Portal
│   ├── public/
│   │   └── YellowBird.apk          # Latest Flutter Android Release APK (v1.0.9)
│   ├── src/
│   │   ├── admin/                  # Admin router & role guard
│   │   ├── components/riders/      # Shared Student & Staff directory + Excel upload modal
│   │   └── pages/                  # Dashboard, Buses, Drivers, Students, Staff, Routes, Live Tracking, Trips, Reports
│   └── package.json
│
├── electron/                       # Windows Desktop Admin Portal (.exe builder)
├── YellowBird-final.apk            # Latest Flutter Android Release APK (v1.0.9)
└── .env.example                    # Environment variable template
```

*(The native mobile application is built in Flutter & Dart targeting `com.yellowbird.app` and produces the signed/release Android APK hosted at `frontend/public/YellowBird.apk` and `YellowBird-final.apk`.)*

---

## 🚀 Installation & Setup

### Prerequisites
- Python 3.11+, Node.js 18+, Flutter SDK 3.50+ (with Android SDK & Java for APK builds), Git

### 1. Backend (FastAPI)
```bash
cd backend
python -m venv venv && venv\Scripts\activate    # Windows
pip install -r requirements.txt
cp ../.env.example ../.env                       # Configure DB & Firebase env vars
uvicorn app.main:app --reload --host 0.0.0.0 --port 8000
```
API: `http://localhost:8000` | Swagger UI: `http://localhost:8000/docs`

### 2. Admin Portal (React Web + Electron Desktop)
```bash
cd frontend
npm install
npm run dev
```
Admin Portal: `http://localhost:5173/admin`

To package the Windows Desktop `.exe`:
```bash
build-admin-exe.bat
```

### 3. Native Android APK (Flutter + Dart)
```bash
cd yellowbird_flutter
flutter pub get
flutter test
flutter build apk --release
# Output: build/app/outputs/flutter-apk/app-release.apk
```

---

## 🔑 Environment Variables

Copy `.env.example` → `.env` and configure:

```env
DATABASE_URL=sqlite+aiosqlite:///./transport.db   # PostgreSQL URL in production
JWT_SECRET_KEY=your-secure-random-key
FIREBASE_PROJECT_ID=yellowbird-bustracker
FIREBASE_RTDB_URL=https://yellowbird-bustracker-default-rtdb.asia-southeast1.firebasedatabase.app
FIREBASE_SERVICE_ACCOUNT_JSON=...
```

> ⚠️ Never commit `.env` or Firebase service-account credentials to Git — excluded via `.gitignore`.

---

## 🌐 Deployment

| Component | Platform | Notes |
|---|---|---|
| Backend API & Sync | **Render** | Auto-deploys from GitHub `main` (`app/main.py` runs safe startup schema checks & Firebase sync). |
| Admin Web Portal | **Vercel** | Auto-deploys from GitHub `main` (`https://yellow-bird-eosin.vercel.app/admin`). |
| Database | **PostgreSQL + Firebase** | PostgreSQL as Admin source of truth; Firebase Auth, Firestore & RTDB for mobile runtime. |
| Android App | **Flutter APK (`v1.0.9`)** | [Download Latest APK](https://yellow-bird-eosin.vercel.app/YellowBird.apk) — direct Android install. |
| Windows Desktop | **Electron** | Run `build-admin-exe.bat` / `Launch-YellowBird-Admin.bat`. |

---

## 🔌 Key Backend Endpoints

Swagger UI: `http://localhost:8000/docs`

| Method | Endpoint | Description |
|---|---|---|
| POST | `/api/v1/auth/login` | Authenticate user & bridge Firebase custom token |
| POST | `/api/v1/students` | Enroll student + provision login credentials |
| GET / POST | `/api/v1/students/template`, `/students/upload` | Download `.xlsx` template & bulk import Students with logins |
| POST | `/api/v1/staff` | Enroll staff member + provision login credentials |
| GET / POST | `/api/v1/staff/template`, `/staff/upload` | Download `.xlsx` template & bulk import Staff with logins |
| POST | `/api/v1/coordinators/submissions` | Submit GPS / landmark-built route to Admin review queue |
| POST | `/api/v1/drivers/select-assignment` | Sync active bus & route selection with Admin |
| POST | `/api/v1/tracking/live-sync` | Mirror active trip & GPS state from mobile to Admin PostgreSQL |

---

## 🧩 Engineering Solutions Implemented

| Challenge | Solution |
|---|---|
| Slow API cold starts inside mobile screens | Switched Flutter mobile reads to **Firestore-first + cache fallback + parallel loading (`~100–400 ms`)**, reserving Render for Admin & background sync |
| Trips starting without valid phone GPS | Enforced device Location check, Always-On background permission gate, and native foreground service verification before `Start Trip` |
| Daily trips needing two directions without duplicating routes | Built a **Bidirectional Route Engine** (`HOME_TO_COLLEGE` / `COLLEGE_TO_HOME`) with direction-aware OSRM geometry & stop timelines |
| Bulk Student/Staff onboarding without broken Excel imports | Built normalized bus/stop name matching, email deduplication with nested savepoints, row-level warnings/errors, and downloadable `.xlsx` templates |
| Expired Firebase tokens logging out drivers mid-trip | Added automatic background JWT → Firebase Custom Token refresh (`refreshExpiredFirebaseSession`) |

---

## 👨‍💻 Contributors

| Name | Role |
|---|---|
| **Sanket Zinjurke** | Sole Developer, System Architect & Legal Owner |
| Contact | sanketzinjurke83@gmail.com |

---

## 📄 License

**Copyright © 2024–2026 Sanket Zinjurke. All Rights Reserved.**

This software is strictly proprietary. No permission is granted to copy, modify, distribute, or resell any part of this codebase without express written authorization from the owner.

Violation is subject to prosecution under:
- **Indian Copyright Act, 1957** (Sections 51, 63, 63B)
- **IT Act, 2000** (Sections 43, 65, 66)
- **Berne Convention** (180+ member countries)

📧 Licensing: **sanketzinjurke83@gmail.com**

---

## 🏁 Conclusion

YellowBird combines a **native Flutter + Dart Android application** running directly on Firebase (`~100–400 ms` screen loads, background GPS tracking, bidirectional routing) with a **FastAPI + PostgreSQL + Electron Admin Portal** — delivering real-time campus bus tracking and fleet management with zero GPS hardware cost.

---

<div align="center">
  <sub>Built by Sanket Zinjurke ❤️ for safer, smarter campus transportation.</sub>
</div>
