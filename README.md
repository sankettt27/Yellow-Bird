# 🚌 YellowBird — Real-Time School & College Bus Tracking System

<div align="center">

[![Flutter](https://img.shields.io/badge/Mobile-Flutter%20%26%20Dart%20APK-02569B?logo=flutter&logoColor=white)](#)
[![Firebase](https://img.shields.io/badge/Cloud-Firebase%20Auth%20%C2%B7%20Firestore%20%C2%B7%20RTDB-FFCA28?logo=firebase&logoColor=black)](#)
[![FastAPI](https://img.shields.io/badge/Backend-FastAPI%20Python-009688?logo=fastapi&logoColor=white)](#)
[![React](https://img.shields.io/badge/Admin%20Portal-React%2019%20TypeScript-61DAFB?logo=react&logoColor=white)](#)
[![Electron](https://img.shields.io/badge/Desktop-Electron%20.exe-47848F?logo=electron&logoColor=white)](#)
[![License](https://img.shields.io/badge/License-Proprietary-red)](#-license)

**A zero-hardware campus transportation ecosystem — Native Flutter Android APK (`v1.0.9`), Firebase real-time telemetry, FastAPI + PostgreSQL backend, and Web/Windows Desktop Admin Portal.**

</div>

---

## 📌 Project Overview

YellowBird is an end-to-end campus transportation management and real-time bus tracking platform. It turns a driver's Android smartphone into a background GPS transmitter using a **native Flutter + Dart mobile application** backed by **Firebase (`Auth`, `Cloud Firestore`, `Realtime Database`, `FCM`)** for `~100–400 ms` mobile performance, while the **Admin Web & Windows Desktop (`.exe`) Portal** runs on **React 19 + FastAPI + PostgreSQL** with automatic PostgreSQL-to-Firebase synchronization.

**Android App (Native Flutter APK v1.0.9):** [Download Latest APK](https://yellow-bird-eosin.vercel.app/YellowBird.apk)

---

## 🎯 Problem Statement & Objectives

Traditional school and college bus tracking depends on expensive dedicated GPS hardware (`₹5,000–₹15,000` per bus), SIM subscriptions, and maintenance technicians. Students, staff, and campus coordinators lack live visibility and rely on phone calls to locate a bus.

**YellowBird solves this by:**
- **Eliminating GPS hardware** — using the driver's Android phone with a native Kotlin foreground location service and offline telemetry queue.
- **Running mobile reads directly on Firebase** — `FirestoreReadHelper` (`4s` timeout + `Source.cache` fallback) + parallel loading delivers `~100–400 ms` screen opens without waiting on backend cold starts.
- **Supporting bidirectional daily routing** — configuring each route once and running both **Home → College** and **College → Home** trips with direction-aware OSRM road geometry and stop timelines.
- **Serving all 5 roles cleanly** — Super Admin / School Admin, Bus Coordinator, Driver, Student, and Staff.

---

## ✨ Key Features by Role

| Role | Platform | Core Features |
|---|---|---|
| **Driver** | Flutter APK | Active bus & route selection (synced with Admin), bidirectional trips (`Home → College` / `College → Home`), native Kotlin foreground GPS service, offline GPS queue, direction-aware stop timeline, trip-lock & auto-recovery |
| **Bus Coordinator** | Flutter APK | Shared Operator workspace + GPS & Nashik landmark search **Live Route Builder**, editable stop order, submission to Admin approval queue |
| **Student** | Flutter APK | Firestore-first active bus directory, search by bus/route, live bus symbol marker on `View Trip` map, automatic assigned stop highlight + manual stop preview, instant Ended/Inactive detection, push alerts, About screen |
| **Staff** | Flutter APK | Dedicated Staff identity sharing the fast live tracking map, campus bus search, stop timeline, and alerts |
| **School / Super Admin** | Web & Electron `.exe` | Fleet dashboard, **Students** & **Staff** enrollment with direct email/password login + Eye toggle, `.xlsx` bulk import + downloadable templates, route review & approval queue, live fleet map, trip reports, auto PostgreSQL → Firebase mirror sync |

---

## 🏗️ Full System Architecture

YellowBird separates **operational management (PostgreSQL + FastAPI on Render + React/Electron Admin Portal)** from **high-speed mobile runtime (Firebase Auth + Cloud Firestore + Firebase Realtime Database + Flutter APK)**:

```
┌──────────────────────────────────────────────────────────────────────────────┐
│                     1. ADMIN PORTAL (Web on Vercel / Windows .exe)           │
│   React 19 + TypeScript + TanStack Query + Leaflet + Electron Shell          │
│   • Axios REST Client (lib/api.ts) ──► HTTPS + JWT ──► FastAPI Backend       │
│   • Live Fleet Map (TrackingPage.tsx) ◄── WebSocket + Firestore + RTDB       │
└───────────────────────────────────────┬──────────────────────────────────────┘
                                        │ HTTPS (/api/v1/*)
                                        ▼
┌──────────────────────────────────────────────────────────────────────────────┐
│                     2. BACKEND SERVER (FastAPI on Render)                    │
│   FastAPI + SQLAlchemy 2.0 Async + Pydantic + OSRM Routing + openpyxl        │
│   ┌──────────────────────────────────┐   ┌────────────────────────────────┐  │
│   │ Authoritative Operational DB     │   │ Firebase Sync Engine           │  │
│   │ PostgreSQL (Prod) / SQLite (Dev) │──►│ app/core/firebase_sync.py      │  │
│   │ • Schools, Users, Buses, Routes  │   │ • SQLAlchemy after_commit hook │  │
│   │ • Drivers, Staff, Students       │   │ • Batch Auth + Firestore docs  │  │
│   │ • Trips, TripLocations, Reviews  │   └───────────────┬────────────────┘  │
│   └──────────────────────────────────┘                   │                   │
└──────────────────────────────────────────────────────────┼───────────────────┘
                                                           │ Admin SDK / REST
                                                           ▼
┌──────────────────────────────────────────────────────────────────────────────┐
│                     3. FIREBASE CLOUD ECOSYSTEM (yellowbird-bustracker)      │
│   • Firebase Auth: Synced user accounts + Custom Claims (role, school_id)    │
│   • Cloud Firestore: users, schools, buses, routes, driver_views,            │
│                      coordinator_views, rider_views, trips, live_buses,      │
│                      notifications, fcm_tokens                               │
│   • Realtime Database (RTDB): /live_buses/{busId} (sub-second GPS stream)    │
│   • Firebase Cloud Messaging (FCM): Trip & arrival push notifications        │
└─────────────────────────┬───────────────────────────────▲────────────────────┘
                          │ Firestore-First Reads         │ Live GPS / Trip Writes
                          ▼ (~100–400 ms + offline cache) │ (+ unawaited Admin sync)
┌──────────────────────────────────────────────────────────────────────────────┐
│                     4. NATIVE FLUTTER ANDROID APK (v1.0.9+10)                │
│   Flutter & Dart + flutter_map + Kotlin Native Foreground GPS Service        │
│   • Preserved Splash Screen & Login UI → RoleRouterShell                     │
│   • OperatorShell (Driver / Coordinator) + LiveRouteBuilder                  │
│   • RiderShell (Student / Staff) + ViewTripView (Map + Bidirectional Stops)  │
└──────────────────────────────────────────────────────────────────────────────┘
```

---

## 🗄️ Backend Structure (`backend/`)

FastAPI server in [backend/app/](file:///D:/Real-Time-Bus-Tracker-main/backend/app):

```
backend/
├── app/
│   ├── main.py                        # FastAPI app, CORS, startup schema auto-migration, seed & Firebase sync hooks
│   ├── seed.py                        # Initial demo/dev seeder (only runs when users table is empty)
│   ├── api/
│   │   ├── deps.py                    # JWT verification, get_current_user, role guards (super_admin, school_admin, etc.)
│   │   └── routes/
│   │       ├── auth.py                # /auth/login, /auth/firebase-token bridge, password reset & session endpoints
│   │       ├── users.py               # /users CRUD, role transitions (Student/Staff/Coordinator/Driver), instant Firebase sync
│   │       ├── schools.py             # /schools CRUD, /schools/public, campus coordinates & onboarding settings
│   │       ├── buses.py               # /buses CRUD, status (ACTIVE/ON_TRIP/INACTIVE), route assignment
│   │       ├── drivers.py             # /drivers CRUD, /drivers/workspace, /drivers/select-assignment, connected students
│   │       ├── coordinators.py        # /coordinators/me, reverse-geocode, /coordinators/submissions → Admin review queue
│   │       ├── route_reviews.py       # Admin review workflow (approve/reject coordinator-submitted routes)
│   │       ├── routes.py              # /routes CRUD, /routes/campus-overview, stops & OSRM geometry generation
│   │       ├── driver_routes.py       # Route progression & stop timeline calculation APIs
│   │       ├── students.py            # /students CRUD with User login provisioning, /students/template, /students/upload
│   │       ├── staff.py               # /staff CRUD with User login provisioning, /staff/template, /staff/upload
│   │       ├── parents.py             # Legacy parent endpoints preserved for backwards compatibility
│   │       ├── tracking.py            # /tracking/live-sync, start/end trip mirrors, FCM push, WebSocket streams
│   │       ├── notifications.py       # /notifications list & read state APIs
│   │       ├── dashboard.py           # School fleet counts & summary stats
│   │       ├── reports.py             # Trip distance, duration, overspeed, and attendance/fleet reports
│   │       └── settings.py            # School & admin settings endpoints
│   ├── core/
│   │   ├── config.py                  # Pydantic Settings (DATABASE_URL, JWT, Firebase Project/RTDB, Google/Mapbox, SMTP)
│   │   ├── database.py                # Async SQLAlchemy engine (PostgreSQL + SSL in prod, aiosqlite locally), session factory
│   │   ├── security.py                # bcrypt password hashing & JWT token creation/verification
│   │   ├── firebase_bridge.py         # Firebase Auth REST/Admin upsert, custom tokens, Firestore batch commits, FCM HTTP v1
│   │   ├── firebase_sync.py           # Full & single-user PostgreSQL → Firebase Auth + Firestore materialized views sync
│   │   ├── rider_provisioning.py      # Shared Student/Staff credential creation, bus/stop name resolution & .xlsx import
│   │   ├── routing.py                 # Bidirectional stop ordering, Haversine distance & OSRM road polyline calculation
│   │   ├── geocoding.py               # Reverse geocoding / nearest landmark lookup helpers
│   │   └── email.py                   # Transactional SMTP / relay email helpers
│   ├── models/
│   │   ├── __init__.py                # Exports all SQLAlchemy models
│   │   ├── enums.py                   # UserRole (SUPER_ADMIN, SCHOOL_ADMIN, BUS_COORDINATOR, DRIVER, STUDENT, STAFF, PARENT), BusStatus, TripStatus, RouteStatus
│   │   ├── school.py                  # School (cascade root for school isolation)
│   │   ├── user.py                    # User (email, password_hash, role, school_id, is_active, session_token)
│   │   ├── driver.py                  # Driver profile (assigned_bus_id, license, status)
│   │   ├── coordinator.py             # CoordinatorAssignment + RouteReview queue records
│   │   ├── staff.py                   # Staff rider profile (user_id, assigned_bus_id, pickup_stop_id)
│   │   ├── student.py                 # Student profile (user_id, class_name, assigned_bus_id, pickup_stop_id)
│   │   ├── parent.py                  # Legacy Parent profile model
│   │   ├── bus.py                     # Bus (bus_number, assigned_route_id, current_latitude/longitude, current_speed, status)
│   │   ├── route.py                   # Route, BusStop, RouteStop (sequence_order), RouteProgress
│   │   ├── trip.py                    # Trip + TripLocation GPS breadcrumbs
│   │   ├── notification.py            # Persisted user notifications
│   │   ├── device_token.py            # Registered mobile FCM device tokens
│   │   └── password_reset.py          # PasswordResetToken records
│   ├── schemas/
│   │   └── __init__.py                # Pydantic validation schemas for all REST endpoints
│   └── websockets/
│       └── manager.py                 # In-memory WebSocket connection rooms (drivers, school trackers, global admin)
├── migrate_db.py                      # Safe SQLite/PostgreSQL incremental column migration helper
├── db_stats.py                        # Local SQLite table row-count & page inspector
└── requirements.txt                   # FastAPI, SQLAlchemy[asyncio], asyncpg, psycopg2-binary, openpyxl, httpx
```

### Authoritative Data & Sync Mapping

| Data Entity | Source of Truth | Mirrored / Streamed To | Used By |
|---|---|---|---|
| **Users, Schools, Buses, Routes, Stops, Students, Staff** | PostgreSQL (`Render`) | Firebase Auth (`customAttributes`) + Firestore (`users`, `schools`, `buses`, `routes`, `driver_views`, `coordinator_views`, `rider_views`) via `firebase_sync.py` | Admin Portal (SQL) & Flutter APK (Firestore-first) |
| **Live Trips & Stop Progression** | Firestore `trips/{tripId}` | Mirrored asynchronously to PostgreSQL via `POST /api/v1/tracking/live-sync` | Driver APK, Student/Staff APK, Admin Reports |
| **Live GPS Telemetry (`1.5s–3s`)** | Firebase RTDB + Firestore `live_buses/{busId}` | Mirrored every `~4s` to `/tracking/live-sync` + WebSocket rooms | Student/Staff `View Trip` & Admin Live Tracking |

---

## 🔗 Frontend & Mobile Connectivity

### 1. Admin Portal (`frontend/` + `electron/`) ↔ Backend & Firebase

```
frontend/src/
├── admin/AppAdmin.tsx                  # React Router for /admin/* + non-admin boot/route session guard
├── components/layout/Sidebar.tsx       # Role-aware navigation (Dashboard, Users, Buses, Drivers, Students, Staff, Routes, Tracking, Trips, Reports, Settings)
├── components/riders/RiderDirectoryPage.tsx  # Shared Student & Staff CRUD + Email/Password (Eye toggle) + .xlsx bulk upload & template download
├── pages/
│   ├── auth/                           # LoginPage, RegisterSchoolPage, SchoolSetupWizard, Forgot/ResetPassword
│   ├── dashboard/DashboardPage.tsx     # Fleet overview metrics & quick actions
│   ├── users/UsersPage.tsx             # Account role & active status management
│   ├── buses/BusesPage.tsx             # Bus fleet & route assignment
│   ├── drivers/DriversPage.tsx         # Driver provisioning + bus assignment + connected students modal
│   ├── students/StudentsPage.tsx       # Renders <RiderDirectoryPage mode="student" />
│   ├── staff/StaffPage.tsx             # Renders <RiderDirectoryPage mode="staff" />
│   ├── routes/                         # RoutesPage, RouteReviewQueue (approve/reject coordinator routes), NashikMapStopPicker
│   ├── tracking/TrackingPage.tsx       # Live fleet map: combines API buses + wsClient WebSocket + Firebase RTDB & Firestore live listeners
│   ├── trips/TripsPage.tsx             # Historical & active trips log
│   ├── reports/ReportsPage.tsx         # Fleet analytics & operational reports
│   └── settings/SettingsPage.tsx       # School campus & account settings
├── stores/authStore.ts                 # Persisted JWT + user role state
└── lib/
    ├── api.ts                          # Axios instance pointing to VITE_API_URL (https://yellow-bird.onrender.com/api/v1) with Bearer JWT interceptor
    ├── firebase.ts                     # Firebase JS SDK (Firestore persistent local cache + RTDB)
    ├── firebaseLive.ts                 # Real-time Firestore & RTDB bus telemetry subscriptions for Admin Live Tracking
    └── socket.ts                       # Reconnecting WebSocket client (/api/v1/tracking/ws/*)

electron/main.js                        # Windows Desktop .exe wrapper loading Vercel Admin URL with offline dist/admin.html fallback
```

- **CRUD & Bulk Operations:** Admin actions call `api.ts` → FastAPI `/api/v1/*` → commit to PostgreSQL → SQLAlchemy `after_commit` hook triggers `schedule_firebase_sync()` / `sync_single_user_to_firebase()`, pushing updates to Firebase within seconds.
- **Live Fleet Tracking (`TrackingPage.tsx`):** Subscribes simultaneously to Firebase RTDB (`/live_buses`), Firestore (`live_buses`), and FastAPI WebSockets (`wsClient`), so drivers streaming from the Flutter APK show up smoothly on the Admin map.

### 2. Native Flutter APK (`yellowbird_flutter/`) ↔ Firebase & Backend

```
yellowbird_flutter/
├── lib/
│   ├── main.dart                       # Instant SplashScreen render + Firebase.initializeApp + AuthController session restore + RoleRouterShell
│   ├── core/
│   │   ├── config/app_constants.dart   # Version (1.0.9), Render fallback URL, Firebase RTDB URL, GPS & staleness thresholds
│   │   ├── models/domain_models.dart   # Immutable AppUser, OperatorWorkspace, RiderProfile, RouteSummary, ActiveTripSummary, StopProgressItem, BusTelemetrySnapshot
│   │   ├── services/
│   │   │   ├── firestore_read_helper.dart          # Bounded 4s Firestore reads + automatic Source.cache offline fallback (~100–400 ms)
│   │   │   ├── firebase_auth_repository.dart       # Firebase Auth + Firestore users/{uid} + JWT bridge & auto-refresh on token expiry
│   │   │   ├── firebase_operator_repository.dart   # Firestore-first driver_views/coordinator_views + /coordinators/submissions + select-assignment
│   │   │   ├── firebase_rider_repository.dart      # Firestore-first rider_views, buses, & routes (fallback to Render only if mirror missing)
│   │   │   ├── firebase_trip_repository.dart       # Trips CRUD in Firestore + RTDB/Firestore live_buses + background /tracking/live-sync
│   │   │   ├── firebase_telemetry_repository.dart  # Merged RTDB + Firestore live_buses/{busId} stream with monotonic timestamp guard
│   │   │   ├── firebase_notification_repository.dart # Firestore notifications stream + Android FCM token registration
│   │   │   ├── native_background_gps_bridge.dart   # MethodChannel + EventChannel to Kotlin BackgroundLocationService
│   │   │   ├── location_capture_service.dart       # One-shot GPS capture for Start Trip & Coordinator stop dropping
│   │   │   ├── nashik_landmark_search_service.dart # Priority Nashik landmark & stop name search for manual map stop selection
│   │   │   ├── routing_geometry_service.dart       # Direction-aware OSRM polyline fetch + in-memory cache + Haversine utilities
│   │   │   └── launch_screen_channel.dart          # Coordinated Android native LaunchImageView overlay handoff
│   │   └── theme/ & widgets/                       # YbTheme, YbColors, shared UI cards, badges, nav, state views
│   └── features/
│       ├── splash/splash_screen.dart               # Preserved edge-to-edge Sapkal Knowledge Hub / YellowBird splash screen
│       ├── auth/                                   # Preserved LoginScreen, ForgotPasswordScreen, AuthController
│       ├── navigation/role_router_shell.dart       # Routes DRIVER/BUS_COORDINATOR → OperatorShell; STUDENT/STAFF → RiderShell
│       ├── operator/                               # OperatorController (parallel Future.wait load) + OperatorShell, OperatorBusTab, OperatorTripPanel, OperatorPassengersTab
│       ├── coordinator/                            # LiveRouteBuilderScreen, MapStopPickerScreen, RouteBuilderController
│       ├── rider/                                  # RiderController (parallel Future.wait + in-memory route reuse) + RiderShell, RiderHomeTab, ViewTripView, RiderAlertsTab
│       ├── profile/                                # Shared ProfileScreen + AboutScreen (reads Android PackageInfo version automatically)
│       └── trips/bidirectional_trip_engine.dart    # Reverses stops for COLLEGE_TO_HOME, computes proximity ARRIVING/AT_STOP/COVERED/MISSED transitions
└── android/app/src/main/kotlin/.../
    ├── MainActivity.kt                 # Flutter channels: app_info (PackageInfo version + mailto), launch_screen, background GPS bridge
    └── ...                             # Native Kotlin foreground GPS tracking service & SQLite offline queue
```

**End-to-End Mobile Connectivity Flow:**
1. **Authentication (`AuthController` → `FirebaseAuthRepository`):**
   - Signs in via **Firebase Auth**, validates role & `is_active` from Firestore `users/{uid}`, and caches a long-lived backend JWT (`yb_access_token`) in `SharedPreferences` so expired Firebase tokens auto-recover mid-trip without logging drivers out.
2. **Operator Portal (`Driver` & `Bus Coordinator`):**
   - `OperatorController.loadWorkspace()` runs `fetchOperatorWorkspace` (`Firestore driver_views/{uid}` / `coordinator_views/{uid}` first), `fetchMyActiveTrip`, and native permission checks in parallel (`Future.wait`).
   - Drivers select active Bus + Route (`POST /api/v1/drivers/select-assignment` updates Admin), pick **Home → College** or **College → Home**, pass device Location + Always-On background permission gates, and stream GPS via Kotlin foreground service → `FirebaseTripRepository` → Firestore + RTDB + background `/tracking/live-sync`.
   - Coordinators open **Live Route Builder**, drop GPS stops or pick Nashik landmarks on the map, and submit via `POST /api/v1/coordinators/submissions` into the Admin review queue.
3. **Rider Portal (`Student` & `Staff`):**
   - `RiderController.initialize()` immediately opens live Firestore `trips` and `notifications` streams, loads `rider_views/{uid}` and campus `buses` in parallel from Firestore, reuses route stops already loaded in memory (`0 ms`), and opens **View Trip** (`FlutterMap` + stop timeline) immediately with straight stop-to-stop geometry upgraded asynchronously to OSRM road curves.

---

## 🛠️ Technology Stack Summary

| Layer | Technology |
|---|---|
| **Mobile App** | Flutter & Dart (`v1.0.9+10`), Material UI, `flutter_map`, native Android Kotlin GPS foreground service |
| **Firebase Cloud** | Firebase Auth, Cloud Firestore, Firebase Realtime Database (RTDB), Firebase Cloud Messaging (FCM) |
| **Admin Portal** | React 19, TypeScript, Vite, TailwindCSS, TanStack Query, Framer Motion, Leaflet, Electron (`.exe`) |
| **Backend API** | FastAPI (Python 3.11), SQLAlchemy 2.0 Async, Pydantic v2, `openpyxl`, `httpx`, OSRM |
| **Primary Database** | PostgreSQL (`asyncpg` + SSL in production), SQLite (`aiosqlite` locally) |
| **Hosting** | Render (Backend API & Firebase Sync), Vercel (Admin Web Portal & APK download) |

---

## 🚀 Installation & Setup

### Prerequisites
Python 3.11+, Node.js 18+, Flutter SDK 3.50+ (with Android SDK & Java for APK builds), Git

### 1. Backend (FastAPI)
```bash
cd backend
python -m venv venv && venv\Scripts\activate    # Windows
pip install -r requirements.txt
cp ../.env.example ../.env                       # Configure DB & Firebase credentials
uvicorn app.main:app --reload --host 0.0.0.0 --port 8000
```
API: `http://localhost:8000` | Swagger UI: `http://localhost:8000/docs`

### 2. Admin Portal (Web & Electron Desktop)
```bash
cd frontend
npm install
npm run dev
```
Admin Portal: `http://localhost:5173/admin`  
Package Windows `.exe`: run `build-admin-exe.bat`

### 3. Native Android APK (Flutter)
```bash
cd yellowbird_flutter
flutter pub get
flutter test
flutter build apk --release
# Output: build/app/outputs/flutter-apk/app-release.apk
```

---

## 🔑 Environment Variables

Copy `.env.example` → `.env` (never commit `.env` to Git):

```env
DATABASE_URL=sqlite+aiosqlite:///./transport.db   # PostgreSQL URL on Render
JWT_SECRET_KEY=your-secure-random-key
FIREBASE_PROJECT_ID=yellowbird-bustracker
FIREBASE_RTDB_URL=https://yellowbird-bustracker-default-rtdb.asia-southeast1.firebasedatabase.app
FIREBASE_SERVICE_ACCOUNT_JSON=...
```

---

## 🌐 Deployment

| Component | Platform | Details |
|---|---|---|
| Backend API & Firebase Sync | **Render** | Auto-deploys from GitHub `main`; startup runs safe PostgreSQL enum/column checks & `firebase_sync.py`. |
| Admin Web Portal | **Vercel** | Auto-deploys from GitHub `main` (`/admin` routes to `admin.html`). |
| Database | **PostgreSQL + Firebase** | PostgreSQL as Admin source of truth; Firebase Auth/Firestore/RTDB for mobile runtime. |
| Android APK | **Direct Download** | [Download Latest APK (v1.0.9)](https://yellow-bird-eosin.vercel.app/YellowBird.apk) |
| Windows Desktop | **Electron** | Built via `build-admin-exe.bat` / launched via `Launch-YellowBird-Admin.bat`. |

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

<div align="center">
  <sub>Built by Sanket Zinjurke ❤️ for safer, smarter campus transportation.</sub>
</div>
