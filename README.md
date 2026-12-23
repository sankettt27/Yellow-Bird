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

YellowBird is an end-to-end campus transportation management and real-time bus tracking platform. It turns a driver's Android smartphone into a background GPS transmitter using a **native Flutter + Dart mobile application** connected directly to **Firebase (`Auth`, `Cloud Firestore`, `Realtime Database`, `FCM`)** for `~100–400 ms` screen loads and live telemetry, while the **Admin Web & Windows Desktop (`.exe`) Portal** connects to **FastAPI + PostgreSQL** with automated real-time synchronization into Firebase.

**Android App (Native Flutter APK v1.0.9):** [Download Latest APK](https://yellow-bird-eosin.vercel.app/YellowBird.apk)

---

## 🎯 Problem Statement & Objectives

Traditional school and college bus tracking depends on expensive dedicated GPS hardware (`₹5,000–₹15,000` per bus), SIM subscriptions, and maintenance technicians. Students, staff, and campus coordinators lack live visibility and rely on phone calls to locate a bus.

- **Zero GPS Hardware:** Uses the driver's Android smartphone with a native Kotlin foreground GPS service and an offline telemetry queue.
- **Firebase-First Mobile Speed:** Flutter screens load `rider_views`, `driver_views`, `coordinator_views`, `buses`, and `routes` directly from Firestore (`4s` server timeout + `Source.cache` fallback) in parallel (`Future.wait`).
- **Bidirectional Route Engine:** Configures each route once and serves both **Home → College** and **College → Home** trips with direction-aware OSRM road geometry and stop timelines.
- **Five Unified Roles:** Super Admin / School Admin, Bus Coordinator, Driver, Student, and Staff.

---

## 🏗️ System Design Architecture (Frontend ↔ Backend Connectivity)

YellowBird follows a **dual-plane architecture** designed so the Admin Portal manages authoritative records cleanly in **PostgreSQL**, while the Flutter APK reads & streams live trips directly on **Firebase** without blocking on backend cold starts:

```mermaid
flowchart LR
    subgraph AdminClient["Admin Portal (Web / Electron .exe)"]
        AdminUI["React 19 + TanStack Query + Leaflet Map"]
        Axios["Axios REST Client + Bearer JWT"]
        AdminLive["WebSocket + Firebase RTDB/Firestore Listeners"]
    end

    subgraph MobileClient["Native Flutter Android APK (v1.0.9)"]
        OperatorUI["OperatorShell (Driver / Coordinator)"]
        RiderUI["RiderShell (Student / Staff)"]
        KotlinGPS["Kotlin Foreground GPS Service + Offline Queue"]
        OSRM["OSRM Road Geometry Service"]
    end

    subgraph BackendPlane["Backend Plane (FastAPI on Render)"]
        API["FastAPI REST + WebSocket Server (/api/v1)"]
        Provision["Rider & Route Provisioning + Bidirectional Engine"]
        SyncEngine["Firebase Mirror Sync (after_commit hook)"]
        WSManager["WebSocket Room Manager"]
        Postgres["PostgreSQL (Prod) / SQLite (Dev)"]
    end

    subgraph FirebasePlane["Firebase Cloud Ecosystem"]
        FBAuth["Firebase Auth + Custom Claims"]
        Firestore["Cloud Firestore (views, buses, routes, trips, alerts)"]
        RTDB["Firebase RTDB (/live_buses)"]
        FCM["Firebase Cloud Messaging"]
    end

    AdminUI --> Axios
    Axios -- "HTTPS REST + JWT" --> API
    API --> Provision --> Postgres
    Postgres -- "after_commit" --> SyncEngine
    SyncEngine -- "Batch Auth + Docs" --> FBAuth
    SyncEngine -- "Materialized Views" --> Firestore
    API -- "Push Triggers" --> FCM

    OperatorUI -- "Read driver_views / coordinator_views" --> Firestore
    RiderUI -- "Read rider_views, buses, routes, trips" --> Firestore
    RiderUI -- "Subscribe Live Coordinates" --> RTDB
    RiderUI -. "Async Polyline" .-> OSRM
    OperatorUI <-- "MethodChannel / EventChannel" --> KotlinGPS
    OperatorUI -- "Write trips & live_buses" --> Firestore
    OperatorUI -- "Stream GPS (1.5s-3s)" --> RTDB
    OperatorUI -- "Submit Routes / Sync Assignment" --> API
    KotlinGPS -. "Background /tracking/live-sync" .-> API

    API --> WSManager
    WSManager -- "WS Fleet Stream" --> AdminLive
    RTDB -- "Live Bus Updates" --> AdminLive
    Firestore -- "Trip & Status Updates" --> AdminLive
    FCM -- "Arrival & Trip Alerts" --> MobileClient
```

---

## 🔄 End-to-End Connectivity Flows

### 1. Authentication & Session Bridge (Mobile + Admin)
```mermaid
sequenceDiagram
    participant App as Flutter APK / Admin UI
    participant FB as Firebase Auth & Firestore
    participant API as FastAPI (/api/v1/auth)
    participant DB as PostgreSQL

    alt Admin Web / Electron (.exe)
        App->>API: POST /api/v1/auth/login (email, password)
        API->>DB: Verify bcrypt password & role
        API-->>App: JWT access_token + User (SCHOOL_ADMIN / SUPER_ADMIN)
    else Flutter Mobile App (Driver, Coordinator, Student, Staff)
        App->>FB: signInWithEmailAndPassword()
        FB-->>App: Firebase UID + ID Token
        App->>FB: Read Firestore users/{uid} (role, is_active, school_id)
        App-->>API: Unawaited POST /auth/login (caches 365-day JWT backup)
        Note over App,API: If Firebase token expires mid-trip, POST /auth/firebase-token refreshes it silently
    end
```

### 2. Admin Enrollment, Bulk Import & Automatic Firebase Sync
```mermaid
sequenceDiagram
    participant Admin as Admin Portal (Students / Staff / Drivers / Routes)
    participant API as FastAPI Backend
    participant DB as PostgreSQL
    participant Sync as firebase_sync.py
    participant FB as Firebase Auth + Firestore

    Admin->>API: POST /students, /staff, /students/upload, or /routes/{id}/approve
    API->>DB: Create/Update User + Profile/Route (nested savepoints for .xlsx batch)
    DB-->>Sync: SQLAlchemy after_commit triggers sync_single_user + schedule_firebase_sync
    Sync->>FB: Upsert Firebase Auth account (role/school_id custom claims)
    Sync->>FB: Upsert users, buses, routes, driver_views, coordinator_views, rider_views
    Note over Admin,FB: Newly enrolled Students/Staff can immediately log into the Flutter APK
```

### 3. Live Trip, Background GPS & Student/Staff Tracking Flow
```mermaid
sequenceDiagram
    participant Drv as Driver Flutter UI
    participant Native as Kotlin BackgroundLocationService
    participant FB as Firestore + RTDB
    participant Rider as Student / Staff ViewTrip
    participant API as FastAPI + Admin Live Map

    Drv->>Native: Start Trip (Device Location + Always Permission Verified)
    Drv->>FB: Create trips/{tripId} (direction-ordered stop_timeline) + live_buses/{busId}
    loop Every 1.5s - 3s (or queued offline on poor network)
        Native-->>Drv: Location, speed (km/h), accuracy, bearing
        Drv->>FB: Update RTDB /live_buses/{busId} & Firestore trips/{tripId}
        Drv--)API: Unawaited POST /api/v1/tracking/live-sync (~4s throttle)
        FB-->>Rider: Sub-second bus marker + stop progress updates
        API-->>Admin: WebSocket / RTDB fleet marker update
    end
    Drv->>Native: End Trip -> stopService() & mark trip completed
    FB-->>Rider: ViewTrip switches immediately to Ended / Inactive
```

### 4. Coordinator Route Builder & Bidirectional Approval Flow
1. Coordinator taps **Live Route Builder** in `OperatorShell`, drops stops via GPS (`LocationCaptureService`) or searches Nashik landmarks (`MapStopPickerScreen`), and submits to `POST /api/v1/coordinators/submissions`.
2. Backend stores a pending `RouteReview` in PostgreSQL; Admin approves and assigns it to a bus in `RouteReviewQueue` (`POST /api/v1/route-reviews/{id}/approve`).
3. Backend triggers `schedule_firebase_sync()`, pushing the approved route + stops to `routes/{routeId}`, `buses/{busId}`, and `driver_views/{uid}`.
4. Driver starts either **Home → College** (ascending `sequence_order`) or **College → Home** (reversed stop traversal via `BidirectionalTripEngine`), and `RoutingGeometryService` resolves direction-specific OSRM road geometry.

---

## 🌐 Frontend ↔ Backend Connectivity Matrix

| Feature / Flow | Frontend / Mobile Layer | Transport & Endpoint / Collection | Backend / Cloud Handler | Target Storage |
|---|---|---|---|---|
| **Admin Auth & Onboarding** | `frontend/src/pages/auth/*` (`api.ts`) | `POST /api/v1/auth/login`, `/schools/*` | `auth.py`, `schools.py`, `security.py` | PostgreSQL `users`, `schools` |
| **Student & Staff Enrollment** | `RiderDirectoryPage.tsx` (Students & Staff tabs) | `GET/POST/PATCH/DELETE /api/v1/students`, `/staff` | `students.py`, `staff.py`, `rider_provisioning.py` | PostgreSQL `users`, `students`, `staff` → Firebase Sync |
| **Excel Bulk Import & Templates** | `RiderDirectoryPage.tsx` (`Upload Excel`) | `GET /students/template`, `/staff/template`, `POST /*/upload` | `rider_provisioning.py` (`openpyxl` + savepoints) | PostgreSQL → Firebase Auth & `rider_views` |
| **Fleet, Drivers & Route Approval** | `BusesPage`, `DriversPage`, `RoutesPage` | `/api/v1/buses`, `/drivers`, `/routes`, `/route-reviews` | `buses.py`, `drivers.py`, `routes.py`, `route_reviews.py` | PostgreSQL → `firebase_sync.py` → Firestore |
| **Admin Live Fleet Tracking** | `TrackingPage.tsx` (`wsClient`, `firebaseLive.ts`) | `WS /tracking/ws/track_all` + RTDB & Firestore `live_buses` | `tracking.py` + `websockets/manager.py` | RTDB + Firestore + PostgreSQL `trip_locations` |
| **Mobile Auth & Role Routing** | `AuthController` → `RoleRouterShell` | Firebase Auth + Firestore `users/{uid}` + `/auth/firebase-token` | `FirebaseAuthRepository` ↔ `auth.py` | Firebase Auth + Firestore `users` |
| **Driver / Coordinator Workspace** | `OperatorController` + `OperatorShell` | Firestore-first `driver_views/{uid}`, `coordinator_views/{uid}` (`4s` + cache) | `FirebaseOperatorRepository` (fallback `/drivers/workspace`, `/coordinators/me`) | Firestore (primary read) + Render sync |
| **Driver Bus/Route Switch** | `OperatorBusTab` | `POST /api/v1/drivers/select-assignment` | `drivers.py` → `firebase_sync.py` | PostgreSQL `drivers`/`buses` → Firestore |
| **Coordinator Route Submission** | `LiveRouteBuilderScreen` | `POST /api/v1/coordinators/submissions` (+ Firestore fallback) | `coordinators.py` | PostgreSQL `route_reviews` |
| **Student & Staff Tracking** | `RiderController` + `ViewTripView` | Firestore `rider_views`, `buses`, `routes`, `trips`, `notifications` + RTDB `/live_buses` | `FirebaseRiderRepository`, `FirebaseTelemetryRepository` | Firestore + RTDB (+ async OSRM polyline) |
| **Android Background GPS** | `NativeBackgroundGpsBridge` (`MethodChannel` / `EventChannel`) | Kotlin `BackgroundLocationService` + Offline SQLite Queue | `FirebaseTripRepository` → RTDB + Firestore + `/tracking/live-sync` | RTDB + Firestore + PostgreSQL |

---

## ⚙️ Backend Component Architecture

The backend (`backend/app/`) is organized into four clean architectural layers:

1. **API & Security Layer (`api/deps.py`, `api/routes/`):** FastAPI routers enforcing role-based JWT guards (`SUPER_ADMIN`, `SCHOOL_ADMIN`, `BUS_COORDINATOR`, `DRIVER`, `STUDENT`, `STAFF`) and strict per-school (`school_id`) isolation.
2. **Domain Services Layer (`core/`):**
   - `firebase_sync.py` & `firebase_bridge.py`: Listens to SQLAlchemy `before_flush` / `after_commit` events to mirror operational changes into Firebase Auth custom claims and Firestore materialized view collections (`driver_views`, `coordinator_views`, `rider_views`, `buses`, `routes`).
   - `rider_provisioning.py`: Shared account creation, email/password validation, bus/stop lookup normalization, and crash-safe Excel (`.xlsx`) import & template generation for Students and Staff.
   - `routing.py` & `geocoding.py`: Haversine proximity math, OSRM road polyline calculation, and landmark reverse-geocoding.
3. **Persistence Layer (`models/`, `database.py`):** Async SQLAlchemy 2.0 ORM supporting SSL cloud **PostgreSQL** (`asyncpg`) in production and **SQLite** (`aiosqlite`) locally, with safe startup schema checks in `main.py`.
4. **Realtime Broadcast Layer (`websockets/manager.py`, `tracking.py`):** Bridges mobile GPS pings into Admin WebSocket rooms, Firestore/RTDB mirrors, and FCM push dispatches.

---

## 🛠️ Technology Stack

| Layer | Technology |
|---|---|
| **Mobile App** | Flutter & Dart (`v1.0.9+10`), Material UI, `flutter_map`, native Android Kotlin GPS foreground service |
| **Firebase Cloud** | Firebase Authentication, Cloud Firestore, Firebase Realtime Database (RTDB), Firebase Cloud Messaging (FCM) |
| **Admin Portal** | React 19, TypeScript, Vite, TailwindCSS, TanStack Query, Framer Motion, Leaflet, Electron (`.exe`) |
| **Backend API** | FastAPI (Python 3.11), SQLAlchemy 2.0 Async, Pydantic v2, `openpyxl`, `httpx`, OSRM |
| **Primary Database** | PostgreSQL (`asyncpg` + SSL in production), SQLite (`aiosqlite` locally) |
| **Deployment** | Render (Backend API & Firebase Sync), Vercel (Admin Web Portal & APK Hosting) |

---

## 🚀 Setup & Running Locally

### 1. Backend (FastAPI)
```bash
cd backend
python -m venv venv && venv\Scripts\activate    # Windows
pip install -r requirements.txt
cp ../.env.example ../.env                       # Configure DATABASE_URL & Firebase env vars
uvicorn app.main:app --reload --host 0.0.0.0 --port 8000
```
API: `http://localhost:8000` | Swagger UI: `http://localhost:8000/docs`

### 2. Admin Portal (Web & Windows `.exe`)
```bash
cd frontend
npm install
npm run dev          # Admin Portal: http://localhost:5173/admin
```
To build the Windows Desktop installer: run `build-admin-exe.bat`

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

| Component | Platform | Notes |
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

## 🏁 Conclusion

YellowBird connects a **native Flutter + Dart Android app** running directly on Firebase (`~100–400 ms` screen loads, background GPS tracking, bidirectional routing) with a **FastAPI + PostgreSQL + Electron Admin Portal** — delivering real-time campus bus tracking and fleet management with zero GPS hardware cost.

---

<div align="center">
  <sub>Built by Sanket Zinjurke ❤️ for safer, smarter campus transportation.</sub>
</div>
