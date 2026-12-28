import { useEffect, useState } from 'react';
import { useLocation, useNavigate } from 'react-router-dom';
import {
  ArrowLeft,
  BellRing,
  BookOpen,
  Bus,
  CheckCircle2,
  Compass,
  FileSpreadsheet,
  GraduationCap,
  HelpCircle,
  History,
  Layers,
  Mail,
  MapPin,
  Navigation,
  Printer,
  Route as RouteIcon,
  Settings,
  ShieldCheck,
  Smartphone,
  Users,
  X,
} from 'lucide-react';

interface DocSection {
  id: string;
  label: string;
}

const SECTIONS: DocSection[] = [
  { id: 'overview', label: '1. System Overview' },
  { id: 'roles', label: '2. Roles & Access' },
  { id: 'admin-modules', label: '3. Admin Portal Modules' },
  { id: 'trip-alerts', label: '4. Trips & Notifications' },
  { id: 'troubleshooting', label: '5. Field Operations & FAQ' },
  { id: 'credits', label: '6. Credits & Support' },
];

export function DocumentationPage() {
  const navigate = useNavigate();
  const location = useLocation();
  const [activeSection, setActiveSection] = useState<string>('overview');

  const isElectronStandalone =
    typeof navigator !== 'undefined' &&
    navigator.userAgent.includes('Electron') &&
    window.history.length <= 1;

  useEffect(() => {
    const previousTitle = document.title;
    document.title = 'SKH Transit Documentation — Powered by YellowBird';
    return () => {
      document.title = previousTitle;
    };
  }, []);

  const handleBackOrClose = () => {
    if (isElectronStandalone) {
      window.close();
      return;
    }
    if (window.history.length > 1) {
      navigate(-1);
      return;
    }
    navigate(location.pathname.startsWith('/admin') ? '/admin' : '/');
  };

  const scrollToSection = (id: string) => {
    setActiveSection(id);
    const element = document.getElementById(id);
    if (element) {
      element.scrollIntoView({ behavior: 'smooth', block: 'start' });
    }
  };

  return (
    <div className="min-h-screen bg-white text-slate-900 antialiased selection:bg-amber-100 selection:text-slate-900">
      {/* Sticky Pure-White Header Bar */}
      <header className="sticky top-0 z-30 border-b border-slate-200 bg-white/95 backdrop-blur print:hidden">
        <div className="mx-auto flex max-w-6xl items-center justify-between gap-4 px-4 py-3 sm:px-8">
          <div className="flex items-center gap-3">
            <div className="flex items-center gap-1.5 rounded-xl border border-slate-200 bg-white px-2 py-1 shadow-sm">
              <img
                src="/college-logo.png"
                alt="Sapkal Knowledge Hub"
                className="h-7 w-7 rounded-full object-contain bg-white"
              />
              <img
                src="/bus-icon-192.png"
                alt="SKH Transit"
                className="h-7 w-7 rounded-lg object-contain"
              />
            </div>
            <div>
              <p className="text-sm font-bold tracking-tight text-slate-900">
                SKH Transit Documentation
              </p>
              <p className="text-xs text-slate-500">
                Sapkal Knowledge Hub &middot; Powered by YellowBird
              </p>
            </div>
          </div>

          <div className="flex items-center gap-2">
            <button
              type="button"
              onClick={() => window.print()}
              className="inline-flex items-center gap-1.5 rounded-lg border border-slate-200 bg-white px-3 py-1.5 text-xs font-semibold text-slate-700 transition hover:border-slate-300 hover:bg-slate-50"
            >
              <Printer className="h-3.5 w-3.5 text-slate-600" />
              Print / Save PDF
            </button>
            <button
              type="button"
              onClick={handleBackOrClose}
              className="inline-flex items-center gap-1.5 rounded-lg bg-[#162F2B] px-3 py-1.5 text-xs font-semibold text-white transition hover:bg-[#1f413b]"
            >
              {isElectronStandalone ? (
                <>
                  <X className="h-3.5 w-3.5" />
                  Close
                </>
              ) : (
                <>
                  <ArrowLeft className="h-3.5 w-3.5" />
                  Back to Portal
                </>
              )}
            </button>
          </div>
        </div>
      </header>

      {/* Main White Document Canvas */}
      <div className="mx-auto max-w-6xl px-4 py-8 sm:px-8 sm:py-10">
        <div className="grid grid-cols-1 gap-10 lg:grid-cols-[230px_1fr]">
          {/* Sidebar Table of Contents */}
          <aside className="hidden lg:block print:hidden">
            <div className="sticky top-24 rounded-2xl border border-slate-200 bg-white p-4">
              <div className="mb-3 flex items-center gap-2 border-b border-slate-100 pb-2.5">
                <BookOpen className="h-4 w-4 text-[#126548]" />
                <span className="text-xs font-bold uppercase tracking-wider text-slate-500">
                  Contents
                </span>
              </div>
              <nav className="space-y-1">
                {SECTIONS.map((sec) => (
                  <button
                    key={sec.id}
                    type="button"
                    onClick={() => scrollToSection(sec.id)}
                    className={`w-full rounded-lg px-2.5 py-2 text-left text-xs font-medium transition ${
                      activeSection === sec.id
                        ? 'bg-emerald-50 font-semibold text-[#126548]'
                        : 'text-slate-600 hover:bg-slate-50 hover:text-slate-900'
                    }`}
                  >
                    {sec.label}
                  </button>
                ))}
              </nav>
            </div>
          </aside>

          {/* Documentation Body */}
          <main className="min-w-0 space-y-12">
            {/* Hero Title Block */}
            <section className="rounded-2xl border border-slate-200 bg-white p-6 sm:p-8">
              <div className="flex flex-wrap items-center gap-2 text-xs font-semibold">
                <span className="inline-flex items-center gap-1 rounded-full border border-emerald-200 bg-emerald-50 px-2.5 py-1 text-[#126548]">
                  <ShieldCheck className="h-3.5 w-3.5" />
                  Operational &amp; Technical Guide
                </span>
                <span className="rounded-full border border-slate-200 bg-white px-2.5 py-1 text-slate-700">
                  Mobile APK v1.0.18
                </span>
                <span className="rounded-full border border-slate-200 bg-white px-2.5 py-1 text-slate-700">
                  Academic Year 2026–27
                </span>
              </div>

              <h1 className="mt-4 text-2xl font-extrabold tracking-tight text-slate-900 sm:text-3xl">
                Smart School &amp; College Transportation Management System
              </h1>
              <p className="mt-2.5 max-w-3xl text-sm leading-relaxed text-slate-600 sm:text-base">
                <strong>SKH Transit</strong> (Powered by <strong>YellowBird</strong>) is the
                official campus transit platform for{' '}
                <strong>Sapkal Knowledge Hub – College of Engineering</strong>. It connects
                administrators, bus coordinators, drivers, students, and faculty staff through a
                real-time desktop/web command portal and Android mobile application.
              </p>

              {/* Quick Navigation Pills for Narrow Viewports & Print */}
              <div className="mt-5 flex flex-wrap gap-2 lg:hidden print:hidden">
                {SECTIONS.map((sec) => (
                  <button
                    key={sec.id}
                    type="button"
                    onClick={() => scrollToSection(sec.id)}
                    className="rounded-lg border border-slate-200 bg-white px-2.5 py-1 text-xs font-medium text-slate-700 hover:bg-slate-50"
                  >
                    {sec.label}
                  </button>
                ))}
              </div>
            </section>

            {/* Section 1: System Overview & Architecture */}
            <section id="overview" className="scroll-mt-24 space-y-4">
              <div className="flex items-center gap-2.5 border-b border-slate-200 pb-2.5">
                <Layers className="h-5 w-5 text-[#126548]" />
                <h2 className="text-xl font-bold text-slate-900">
                  1. System Overview &amp; Platform Components
                </h2>
              </div>
              <p className="text-sm leading-relaxed text-slate-600">
                SKH Transit combines cloud route provisioning, live vehicle telemetry, and automated
                commuter alerts into three tightly integrated layers:
              </p>

              <div className="grid grid-cols-1 gap-4 md:grid-cols-3">
                <div className="rounded-xl border border-slate-200 bg-white p-5 break-inside-avoid">
                  <div className="mb-2.5 flex items-center gap-2">
                    <Compass className="h-4 w-4 text-[#126548]" />
                    <h3 className="text-sm font-bold text-slate-900">
                      Admin Desktop &amp; Web Portal
                    </h3>
                  </div>
                  <p className="text-xs leading-relaxed text-slate-600">
                    Windows desktop application and Vercel web console used by institutional
                    administrators to manage fleet vehicles, user directories, routes, campus
                    coordinates, live tracking maps, and historical trip replays.
                  </p>
                </div>

                <div className="rounded-xl border border-slate-200 bg-white p-5 break-inside-avoid">
                  <div className="mb-2.5 flex items-center gap-2">
                    <Smartphone className="h-4 w-4 text-amber-600" />
                    <h3 className="text-sm font-bold text-slate-900">
                      SKH Transit Android App (v1.0.18)
                    </h3>
                  </div>
                  <p className="text-xs leading-relaxed text-slate-600">
                    Role-aware Flutter mobile application supporting Bus Coordinators, Drivers,
                    Students, and Staff with background foreground-service GPS streaming, live
                    stop rail timelines, and trip alert notifications.
                  </p>
                </div>

                <div className="rounded-xl border border-slate-200 bg-white p-5 break-inside-avoid">
                  <div className="mb-2.5 flex items-center gap-2">
                    <Navigation className="h-4 w-4 text-[#B84A24]" />
                    <h3 className="text-sm font-bold text-slate-900">
                      Telemetry &amp; Cloud Sync
                    </h3>
                  </div>
                  <p className="text-xs leading-relaxed text-slate-600">
                    FastAPI multi-tenant backend paired with Firebase Authentication, Firebase
                    Realtime Database for low-latency bus movement, Cloud Firestore for alerts and
                    route sync, and Firebase Cloud Messaging (FCM).
                  </p>
                </div>
              </div>
            </section>

            {/* Section 2: Roles & Access */}
            <section id="roles" className="scroll-mt-24 space-y-4">
              <div className="flex items-center gap-2.5 border-b border-slate-200 pb-2.5">
                <Users className="h-5 w-5 text-[#126548]" />
                <h2 className="text-xl font-bold text-slate-900">
                  2. User Roles &amp; Permissions
                </h2>
              </div>
              <p className="text-sm leading-relaxed text-slate-600">
                Every account is scoped to the institution and routed automatically to its dedicated
                workspace upon sign-in.
              </p>

              <div className="overflow-x-auto rounded-xl border border-slate-200 bg-white">
                <table className="w-full border-collapse text-left text-sm">
                  <thead>
                    <tr className="border-b border-slate-200 bg-slate-50/70 text-xs font-bold uppercase tracking-wider text-slate-600">
                      <th className="px-4 py-3">Role</th>
                      <th className="px-4 py-3">Surface</th>
                      <th className="px-4 py-3">Primary Responsibilities</th>
                    </tr>
                  </thead>
                  <tbody className="divide-y divide-slate-200 text-xs leading-relaxed text-slate-700 sm:text-sm">
                    <tr>
                      <td className="px-4 py-3.5 font-semibold text-slate-900 whitespace-nowrap">
                        School Admin
                      </td>
                      <td className="px-4 py-3.5 whitespace-nowrap text-slate-600">
                        Desktop &amp; Web Portal
                      </td>
                      <td className="px-4 py-3.5">
                        Configure Institution Profile &amp; Campus Map pin; enroll Users, Drivers,
                        Students, and Staff (including bulk Excel upload); manage Buses, Routes, and
                        Bus Stops; monitor Live Fleet Tracking and replay completed Trips.
                      </td>
                    </tr>
                    <tr>
                      <td className="px-4 py-3.5 font-semibold text-slate-900 whitespace-nowrap">
                        Bus Coordinator
                      </td>
                      <td className="px-4 py-3.5 whitespace-nowrap text-slate-600">
                        Mobile App &amp; Live Builder
                      </td>
                      <td className="px-4 py-3.5">
                        Create and edit routes using the interactive Live Route Builder, reorder bus
                        stops up or down, and push updated stops immediately to Drivers, Students,
                        and Staff.
                      </td>
                    </tr>
                    <tr>
                      <td className="px-4 py-3.5 font-semibold text-slate-900 whitespace-nowrap">
                        Driver
                      </td>
                      <td className="px-4 py-3.5 whitespace-nowrap text-slate-600">
                        SKH Transit Mobile App
                      </td>
                      <td className="px-4 py-3.5">
                        Select an assigned bus and route (protected against starting an already
                        active trip on the same route), toggle Pickup or Dropoff trips, transmit live
                        GPS telemetry, and view upcoming stops.
                      </td>
                    </tr>
                    <tr>
                      <td className="px-4 py-3.5 font-semibold text-slate-900 whitespace-nowrap">
                        Student &amp; Staff
                      </td>
                      <td className="px-4 py-3.5 whitespace-nowrap text-slate-600">
                        SKH Transit Mobile App
                      </td>
                      <td className="px-4 py-3.5">
                        Track assigned bus and route alongside all active campus routes, view the
                        moving bus symbol on both the interactive map and stop rail timeline, see the
                        Sapkal Knowledge Hub campus marker, and receive automated trip alerts.
                      </td>
                    </tr>
                  </tbody>
                </table>
              </div>
            </section>

            {/* Section 3: Admin Portal Modules */}
            <section id="admin-modules" className="scroll-mt-24 space-y-4">
              <div className="flex items-center gap-2.5 border-b border-slate-200 pb-2.5">
                <Bus className="h-5 w-5 text-[#126548]" />
                <h2 className="text-xl font-bold text-slate-900">
                  3. Admin Portal Modules &amp; Workflows
                </h2>
              </div>

              <div className="grid grid-cols-1 gap-4 md:grid-cols-2">
                <div className="rounded-xl border border-slate-200 bg-white p-5 break-inside-avoid">
                  <div className="mb-2 flex items-center gap-2">
                    <GraduationCap className="h-4 w-4 text-[#126548]" />
                    <h3 className="text-sm font-bold text-slate-900">
                      Students &amp; Staff Directory
                    </h3>
                  </div>
                  <p className="text-xs leading-relaxed text-slate-600">
                    Enroll students with <strong>Full Name</strong>, <strong>Class</strong>,{' '}
                    <strong>Assigned Bus &amp; Route</strong>, <strong>Email</strong>, and{' '}
                    <strong>Password</strong> (or enroll teaching/non-teaching Staff without class
                    fields). Both pages support <strong>Bulk Excel Upload</strong> to provision
                    accounts with mobile app login access.
                  </p>
                </div>

                <div className="rounded-xl border border-slate-200 bg-white p-5 break-inside-avoid">
                  <div className="mb-2 flex items-center gap-2">
                    <RouteIcon className="h-4 w-4 text-amber-600" />
                    <h3 className="text-sm font-bold text-slate-900">
                      Buses, Routes &amp; Bus Stops
                    </h3>
                  </div>
                  <p className="text-xs leading-relaxed text-slate-600">
                    Register college buses, assign drivers, and organize pickup/dropoff stops.
                    Approved routes can be edited and reordered with live synchronization across
                    all portals without breaking commuter assignments.
                  </p>
                </div>

                <div className="rounded-xl border border-slate-200 bg-white p-5 break-inside-avoid">
                  <div className="mb-2 flex items-center gap-2">
                    <MapPin className="h-4 w-4 text-[#126548]" />
                    <h3 className="text-sm font-bold text-slate-900">Live Fleet Tracking</h3>
                  </div>
                  <p className="text-xs leading-relaxed text-slate-600">
                    Monitor active buses on the map with live route polylines, bus stop pins, and
                    the <strong>Sapkal Knowledge Hub</strong> campus crest marker. Stale/ended trips
                    clear cleanly so only active or latest valid positions are displayed.
                  </p>
                </div>

                <div className="rounded-xl border border-slate-200 bg-white p-5 break-inside-avoid">
                  <div className="mb-2 flex items-center gap-2">
                    <History className="h-4 w-4 text-[#B84A24]" />
                    <h3 className="text-sm font-bold text-slate-900">Trips &amp; Route Replay</h3>
                  </div>
                  <p className="text-xs leading-relaxed text-slate-600">
                    Inspect completed and active journeys with total duration, distance, GPS point
                    count, max/average speed, and interactive speed-coded path segments:
                    <span className="mt-1.5 block font-medium text-slate-700">
                      Green (&lt; 20 km/h Slow) &middot; Amber (20–40 km/h Normal) &middot; Red
                      (&gt; 40 km/h Fast)
                    </span>
                  </p>
                </div>

                <div className="rounded-xl border border-slate-200 bg-white p-5 md:col-span-2 break-inside-avoid">
                  <div className="mb-2 flex items-center gap-2">
                    <Settings className="h-4 w-4 text-slate-700" />
                    <h3 className="text-sm font-bold text-slate-900">
                      Institution Profile &amp; Campus Map Settings
                    </h3>
                  </div>
                  <p className="text-xs leading-relaxed text-slate-600">
                    Displays your verified college profile (Name, Admin Email, Support Phone,
                    Address, City, State, Timezone) in read-only mode by default. Click{' '}
                    <strong>Edit Profile</strong> to update institutional details or reposition the{' '}
                    <strong>Campus Map Location</strong> pin via interactive map click or{' '}
                    <strong>Auto-Detect GPS Location</strong>; updated coordinates place the
                    college crest accurately across Admin, Driver, Coordinator, Student, and Staff
                    maps.
                  </p>
                </div>
              </div>
            </section>

            {/* Section 4: Trip Lifecycle & Notifications */}
            <section id="trip-alerts" className="scroll-mt-24 space-y-4">
              <div className="flex items-center gap-2.5 border-b border-slate-200 pb-2.5">
                <BellRing className="h-5 w-5 text-[#126548]" />
                <h2 className="text-xl font-bold text-slate-900">
                  4. Trip Lifecycle &amp; Automated Alerts
                </h2>
              </div>

              <div className="rounded-xl border border-slate-200 bg-white p-5 sm:p-6">
                <ol className="space-y-4 text-xs leading-relaxed text-slate-700 sm:text-sm">
                  <li className="flex gap-3">
                    <span className="flex h-6 w-6 shrink-0 items-center justify-center rounded-full bg-emerald-50 text-xs font-bold text-[#126548]">
                      1
                    </span>
                    <div>
                      <strong className="text-slate-900">Route Selection &amp; Trip Start:</strong>{' '}
                      The driver picks the bus and assigned route on the SKH Transit mobile app.
                      If another driver already has an active live trip running on that route,
                      duplicate selection is blocked until the active trip ends.
                    </div>
                  </li>
                  <li className="flex gap-3">
                    <span className="flex h-6 w-6 shrink-0 items-center justify-center rounded-full bg-emerald-50 text-xs font-bold text-[#126548]">
                      2
                    </span>
                    <div>
                      <strong className="text-slate-900">Instant Start Notification:</strong>{' '}
                      As soon as the driver taps <strong>Start Trip</strong>, students and staff
                      assigned to that bus route receive an alert confirming the bus has departed.
                    </div>
                  </li>
                  <li className="flex gap-3">
                    <span className="flex h-6 w-6 shrink-0 items-center justify-center rounded-full bg-amber-50 text-xs font-bold text-amber-700">
                      3
                    </span>
                    <div>
                      <strong className="text-slate-900">
                        Stop Progression &amp; Approach Notification:
                      </strong>{' '}
                      As the Android foreground service streams GPS coordinates, both the map pin
                      and the vertical stop timeline advance smoothly between stops. Commuters
                      receive a second alert when the bus covers the 2nd stop along its route.
                    </div>
                  </li>
                  <li className="flex gap-3">
                    <span className="flex h-6 w-6 shrink-0 items-center justify-center rounded-full bg-slate-100 text-xs font-bold text-slate-700">
                      4
                    </span>
                    <div>
                      <strong className="text-slate-900">Trip Completion &amp; Replay Archive:</strong>{' '}
                      Ending the trip publishes a trip-completed alert, clears the active trip
                      lock, and stores the full GPS trajectory so administrators can inspect Trip
                      Route Replay anytime.
                    </div>
                  </li>
                </ol>
              </div>
            </section>

            {/* Section 5: Field Operations & FAQ */}
            <section id="troubleshooting" className="scroll-mt-24 space-y-4">
              <div className="flex items-center gap-2.5 border-b border-slate-200 pb-2.5">
                <HelpCircle className="h-5 w-5 text-[#126548]" />
                <h2 className="text-xl font-bold text-slate-900">
                  5. Field Operations &amp; Troubleshooting
                </h2>
              </div>

              <div className="space-y-3">
                <div className="rounded-xl border border-slate-200 bg-white p-4 break-inside-avoid">
                  <div className="flex items-start gap-2.5">
                    <CheckCircle2 className="mt-0.5 h-4 w-4 shrink-0 text-[#126548]" />
                    <div>
                      <h3 className="text-sm font-bold text-slate-900">
                        Driver GPS drops when the phone screen is locked
                      </h3>
                      <p className="mt-1 text-xs leading-relaxed text-slate-600">
                        In Android Settings, set SKH Transit Location permission to{' '}
                        <strong>Allow all the time</strong> with <strong>Precise location</strong>{' '}
                        enabled, and set Battery usage to <strong>Unrestricted</strong> so the
                        foreground tracking service stays active during long routes.
                      </p>
                    </div>
                  </div>
                </div>

                <div className="rounded-xl border border-slate-200 bg-white p-4 break-inside-avoid">
                  <div className="flex items-start gap-2.5">
                    <CheckCircle2 className="mt-0.5 h-4 w-4 shrink-0 text-[#126548]" />
                    <div>
                      <h3 className="text-sm font-bold text-slate-900">
                        Updated bus route or stop order is not showing on a commuter phone
                      </h3>
                      <p className="mt-1 text-xs leading-relaxed text-slate-600">
                        Route edits saved in the Coordinator Live Route Builder or Admin Routes
                        screen sync automatically across cloud listeners. Pull down to refresh or
                        re-open the bus tracking tab if the device briefly lost mobile data.
                      </p>
                    </div>
                  </div>
                </div>

                <div className="rounded-xl border border-slate-200 bg-white p-4 break-inside-avoid">
                  <div className="flex items-start gap-2.5">
                    <CheckCircle2 className="mt-0.5 h-4 w-4 shrink-0 text-[#126548]" />
                    <div>
                      <h3 className="text-sm font-bold text-slate-900">
                        Trip Route Replay shows 0 GPS points
                      </h3>
                      <p className="mt-1 text-xs leading-relaxed text-slate-600">
                        Ensure the driver device had internet connectivity and active GPS lock while
                        moving during the trip. Short trips ended immediately before the first GPS
                        sync interval will not contain road breadcrumbs.
                      </p>
                    </div>
                  </div>
                </div>

                <div className="rounded-xl border border-slate-200 bg-white p-4 break-inside-avoid">
                  <div className="flex items-start gap-2.5">
                    <FileSpreadsheet className="mt-0.5 h-4 w-4 shrink-0 text-[#126548]" />
                    <div>
                      <h3 className="text-sm font-bold text-slate-900">
                        Student or Staff cannot log into the SKH Transit APK
                      </h3>
                      <p className="mt-1 text-xs leading-relaxed text-slate-600">
                        Verify the email address in the Admin Portal{' '}
                        <strong>Students</strong> or <strong>Staff</strong> directory matches the
                        login email used in the app, and confirm an assigned bus route is linked so
                        commuter alerts and map tracking activate immediately.
                      </p>
                    </div>
                  </div>
                </div>
              </div>
            </section>

            {/* Section 6: Project Team, Academic Guidance & Support */}
            <section id="credits" className="scroll-mt-24 space-y-4">
              <div className="flex items-center gap-2.5 border-b border-slate-200 pb-2.5">
                <GraduationCap className="h-5 w-5 text-[#126548]" />
                <h2 className="text-xl font-bold text-slate-900">
                  6. Project Credits, Guidance &amp; Support
                </h2>
              </div>

              <div className="grid grid-cols-1 gap-4 md:grid-cols-2">
                <div className="rounded-xl border border-slate-200 bg-white p-5 break-inside-avoid">
                  <p className="text-xs font-bold uppercase tracking-wider text-slate-500">
                    Development Team
                  </p>
                  <p className="mt-2 text-sm font-bold text-slate-900">
                    Sanket D. Zinjurke &amp; Vinod S. Wagh
                  </p>
                  <p className="mt-1 text-xs text-slate-600">
                    Bachelor of Engineering (B.E.) — Artificial Intelligence &amp; Data Science
                    (AI &amp; DS)
                  </p>
                  <p className="mt-1 text-xs font-medium text-[#126548]">
                    Sapkal Knowledge Hub – College of Engineering (Academic Year 2026–27)
                  </p>
                </div>

                <div className="rounded-xl border border-slate-200 bg-white p-5 break-inside-avoid">
                  <p className="text-xs font-bold uppercase tracking-wider text-slate-500">
                    Academic Guidance
                  </p>
                  <ul className="mt-2 space-y-1.5 text-xs text-slate-700 sm:text-sm">
                    <li>
                      <strong className="text-slate-900">Prof. Seema R. Baji</strong>{' '}
                      <span className="text-slate-500">— Project Guide</span>
                    </li>
                    <li>
                      <strong className="text-slate-900">Prof. Ramesh K. Admane</strong>{' '}
                      <span className="text-slate-500">— Project Co-ordinator</span>
                    </li>
                  </ul>
                </div>

                <div className="rounded-xl border border-slate-200 bg-white p-5 md:col-span-2 break-inside-avoid">
                  <p className="text-xs font-bold uppercase tracking-wider text-slate-500">
                    Technical Support
                  </p>
                  <div className="mt-2 flex flex-wrap gap-3">
                    <a
                      href="mailto:Sanketzinjurke83@gmail.com"
                      className="inline-flex items-center gap-1.5 rounded-lg border border-slate-200 bg-white px-3 py-1.5 text-xs font-medium text-slate-800 hover:border-slate-300 hover:bg-slate-50"
                    >
                      <Mail className="h-3.5 w-3.5 text-[#126548]" />
                      Sanketzinjurke83@gmail.com
                    </a>
                    <a
                      href="mailto:waghv4339@gmail.com"
                      className="inline-flex items-center gap-1.5 rounded-lg border border-slate-200 bg-white px-3 py-1.5 text-xs font-medium text-slate-800 hover:border-slate-300 hover:bg-slate-50"
                    >
                      <Mail className="h-3.5 w-3.5 text-[#126548]" />
                      waghv4339@gmail.com
                    </a>
                  </div>
                </div>
              </div>
            </section>

            {/* Footer */}
            <footer className="border-t border-slate-200 pt-6 text-xs text-slate-500">
              <div className="flex flex-col items-start justify-between gap-2 sm:flex-row sm:items-center">
                <span>
                  SKH Transit Documentation &middot; Sapkal Knowledge Hub &middot; Powered by
                  YellowBird
                </span>
                <span>&copy; 2026 YellowBird. All Rights Reserved.</span>
              </div>
            </footer>
          </main>
        </div>
      </div>
    </div>
  );
}

export default DocumentationPage;
