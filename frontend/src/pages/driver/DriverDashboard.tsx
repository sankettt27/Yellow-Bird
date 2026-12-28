/**
 * Driver Dashboard — Trip Tab.
 * GPS & trip state live in useTripStore (Zustand) so switching tabs
 * NEVER stops the trip or kills the GPS watchPosition.
 */

import { useState, useCallback, useEffect } from 'react';
import { useQuery } from '@tanstack/react-query';
import { MapContainer, TileLayer, Marker, Circle, Popup, useMap } from 'react-leaflet';
import L from 'leaflet';
import 'leaflet/dist/leaflet.css';
import {
  Play, Square, Activity, Gauge,
  Clock, Wifi, WifiOff, AlertTriangle, CheckCircle2,
  Satellite, MapPin, Lock, Map as MapIcon, ChevronDown, ChevronUp, LocateFixed,
  ShieldCheck, BatteryWarning, Radio,
} from 'lucide-react';
import { motion, AnimatePresence } from 'framer-motion';
import { useAuthStore } from '@/stores/authStore';
import { useTripStore } from '@/stores/tripStore';
import { useRouteBuilderStore } from '@/stores/routeBuilderStore';
import { DriverBusTab } from './DriverBusTab';
import { LiveRouteBuilder } from './LiveRouteBuilder';
import api from '@/lib/api';
import { collegeLogoIcon, DEFAULT_COLLEGE_COORDS, DEFAULT_COLLEGE_NAME } from '@/lib/collegeMarker';
import { fetchDriverView, isMobileRuntime } from '@/lib/firebaseMobile';
import {
  checkTrackingReadiness,
  isNativeAndroid,
  openAndroidBatterySettings,
  openAndroidLocationSettings,
  requestBackgroundAlwaysPermission,
  requestForegroundAndNotifications,
  type TrackingPermissionsStatus,
} from '@/lib/backgroundTracking';
import type { Driver } from '@/types';
import { Geolocation } from '@capacitor/geolocation';
import { Capacitor } from '@capacitor/core';

// ── Trip Timer ────────────────────────────────────────────────────

function TripTimer({ startedAt }: { startedAt: string }) {
  const [elapsed, setElapsed] = useState('00:00:00');
  const start = new Date(startedAt).getTime();

  // Use a simple ref-less interval pattern
  const tick = useCallback(() => {
    const diff = Math.floor((Date.now() - start) / 1000);
    const h = String(Math.floor(diff / 3600)).padStart(2, '0');
    const m = String(Math.floor((diff % 3600) / 60)).padStart(2, '0');
    const s = String(diff % 60).padStart(2, '0');
    setElapsed(`${h}:${m}:${s}`);
  }, [start]);

  useEffect(() => {
    tick();
    const id = window.setInterval(tick, 1000);
    return () => window.clearInterval(id);
  }, [tick]);

  return <span className="font-mono text-xl font-bold text-brand-500">{elapsed}</span>;
}

// ── GPS Denied Modal ─────────────────────────────────────────────

function GpsDeniedModal({ onClose }: { onClose: () => void }) {
  return (
    <div className="fixed inset-0 z-50 flex items-end justify-center bg-black/60 backdrop-blur-sm">
      <motion.div
        initial={{ opacity: 0, y: '100%' }}
        animate={{ opacity: 1, y: 0 }}
        exit={{ opacity: 0, y: '100%' }}
        className="w-full max-w-lg bg-white dark:bg-gray-900 rounded-t-3xl p-6 text-center shadow-2xl"
        style={{ paddingBottom: 'env(safe-area-inset-bottom, 16px)' }}
      >
        <div className="w-16 h-16 bg-red-100 dark:bg-red-900/30 rounded-2xl flex items-center justify-center mx-auto mb-4">
          <MapPin className="w-8 h-8 text-red-500" />
        </div>
        <h3 className="text-lg font-bold text-gray-900 dark:text-white mb-2">Location Access Denied</h3>
        <p className="text-sm text-gray-500 mb-4 leading-relaxed">
          Please enable location permissions in your browser settings and try again.
        </p>
        <div className="bg-amber-50 dark:bg-amber-900/20 border border-amber-200 dark:border-amber-800 rounded-xl p-4 text-left mb-5">
          <p className="text-xs text-amber-700 dark:text-amber-300 font-bold mb-1">How to enable on your phone:</p>
          <ol className="text-xs text-amber-600 dark:text-amber-400 space-y-1 list-decimal ml-4">
            <li>Open your phone <strong>Settings</strong></li>
            <li>Go to <strong>Location</strong> → turn it <strong>ON</strong></li>
            <li>Open browser app permissions → allow <strong>Location</strong></li>
            <li>Come back and tap <strong>Start Trip</strong> again</li>
          </ol>
        </div>
        <button
          onClick={onClose}
          className="w-full py-4 rounded-2xl bg-gray-100 dark:bg-gray-800 text-gray-700 dark:text-gray-200 font-medium text-sm"
        >
          Close
        </button>
      </motion.div>
    </div>
  );
}

// ── Leaflet Icon Fix ─────────────────────────────────────────────
delete (L.Icon.Default.prototype as any)._getIconUrl;
L.Icon.Default.mergeOptions({
  iconRetinaUrl: 'https://unpkg.com/leaflet@1.9.4/dist/images/marker-icon-2x.png',
  iconUrl:       'https://unpkg.com/leaflet@1.9.4/dist/images/marker-icon.png',
  shadowUrl:     'https://unpkg.com/leaflet@1.9.4/dist/images/marker-shadow.png',
});

function makeDriverMarkerIcon() {
  return L.divIcon({
    html: `
      <div style="position:relative;width:44px;height:44px;">
        <div style="position:absolute;inset:0;background:#3b82f644;border-radius:50%;animation:bus-ping 1.5s cubic-bezier(0,0,0.2,1) infinite;"></div>
        <div style="position:absolute;inset:4px;background:#2563eb;border-radius:50%;border:3px solid white;box-shadow:0 4px 14px rgba(37,99,235,0.45);display:flex;align-items:center;justify-content:center;">
          <svg width="18" height="18" viewBox="0 0 24 24" fill="white">
            <path d="M4 16c0 .88.39 1.67 1 2.22V20c0 .55.45 1 1 1h1c.55 0 1-.45 1-1v-1h8v1c0 .55.45 1 1 1h1c.55 0 1-.45 1-1v-1.78c.61-.55 1-1.34 1-2.22V6c0-3.5-3.58-4-8-4s-8 .5-8 4v10zm3.5 1c-.83 0-1.5-.67-1.5-1.5S6.67 14 7.5 14s1.5.67 1.5 1.5S8.33 17 7.5 17zm9 0c-.83 0-1.5-.67-1.5-1.5s.67-1.5 1.5-1.5 1.5.67 1.5 1.5-.67 1.5-1.5 1.5zm1.5-6H6V6h12v5z"/>
          </svg>
        </div>
      </div>`,
    className: '',
    iconSize: [44, 44],
    iconAnchor: [22, 22],
    popupAnchor: [0, -22],
  });
}

function DriverMapFollower({ lat, lng }: { lat: number; lng: number }) {
  const map = useMap();
  useEffect(() => {
    map.panTo([lat, lng], { animate: true, duration: 1.0 });
  }, [lat, lng, map]);
  return null;
}

function DriverLiveMap({ lat, lng, accuracy }: { lat: number; lng: number; accuracy: number }) {
  const [mapInstance, setMapInstance] = useState<L.Map | null>(null);

  const handleRecenter = () => {
    if (mapInstance) {
      mapInstance.flyTo([lat, lng], 16, { animate: true, duration: 0.8 });
    }
  };

  return (
    <div className="relative w-full h-56 rounded-2xl overflow-hidden border border-gray-100 dark:border-gray-800 shadow-inner">
      <MapContainer
        center={[lat, lng]}
        zoom={16}
        zoomControl={false}
        ref={setMapInstance}
        style={{ height: '100%', width: '100%' }}
      >
        <TileLayer
          attribution='&copy; <a href="https://www.openstreetmap.org/copyright">OSM</a>'
          url="https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png"
        />
        <DriverMapFollower lat={lat} lng={lng} />
        {accuracy > 0 && (
          <Circle
            center={[lat, lng]}
            radius={Math.min(accuracy, 100)}
            pathOptions={{ color: '#3b82f6', fillColor: '#3b82f6', fillOpacity: 0.15, weight: 1 }}
          />
        )}
        <Marker position={DEFAULT_COLLEGE_COORDS} icon={collegeLogoIcon}>
          <Popup>
            <div className="p-0.5 text-center text-xs">
              <p className="font-bold m-0">{DEFAULT_COLLEGE_NAME}</p>
              <p className="text-[10px] text-gray-500 m-0">College Campus</p>
            </div>
          </Popup>
        </Marker>
        <Marker position={[lat, lng]} icon={makeDriverMarkerIcon()} />
      </MapContainer>

      {/* Floating Recenter Button */}
      <button
        type="button"
        onClick={handleRecenter}
        className="absolute top-2.5 right-2.5 z-[400] w-9 h-9 rounded-full bg-white dark:bg-gray-900 shadow-md flex items-center justify-center text-gray-700 dark:text-gray-300 active:scale-95 transition-transform"
        title="Recenter Map"
      >
        <LocateFixed className="w-4 h-4 text-brand-500" />
      </button>

      {/* Live Driver Badge */}
      <div className="absolute bottom-2.5 left-2.5 z-[400] px-2.5 py-1 rounded-full bg-white/90 dark:bg-gray-900/90 backdrop-blur-sm text-[10px] font-bold text-gray-700 dark:text-gray-300 shadow-sm flex items-center gap-1.5">
        <span className="w-2 h-2 rounded-full bg-[#D49B24] animate-pulse" />
        Live Vehicle Position
      </div>
    </div>
  );
}

// ── End Trip Confirmation Modal ───────────────────────────────────

function EndTripConfirmModal({
  startedAt,
  pingsCount,
  isEnding,
  onConfirm,
  onCancel,
}: {
  startedAt?: string | null;
  pingsCount: number;
  isEnding: boolean;
  onConfirm: () => void;
  onCancel: () => void;
}) {
  return (
    <div className="fixed inset-0 z-50 flex items-end justify-center bg-black/60 backdrop-blur-sm p-0">
      <motion.div
        initial={{ opacity: 0, y: '100%' }}
        animate={{ opacity: 1, y: 0 }}
        exit={{ opacity: 0, y: '100%' }}
        transition={{ type: 'spring', damping: 25, stiffness: 280 }}
        className="w-full max-w-lg bg-white dark:bg-gray-900 rounded-t-3xl p-6 text-center shadow-2xl border-t border-gray-100 dark:border-gray-800"
        style={{ paddingBottom: 'env(safe-area-inset-bottom, 20px)' }}
      >
        {/* Warning Icon */}
        <div className="w-16 h-16 bg-red-100 dark:bg-red-900/30 rounded-2xl flex items-center justify-center mx-auto mb-4 text-red-600">
          <Square className="w-8 h-8 fill-red-500 text-red-500" />
        </div>

        <h3 className="text-xl font-bold text-gray-900 dark:text-white mb-1.5">
          End Current Trip?
        </h3>
        <p className="text-sm text-gray-500 dark:text-gray-400 mb-5 leading-relaxed">
          Parents and school admins will no longer receive your live GPS broadcasts. Make sure all students have disembarked safely.
        </p>

        {/* Trip Summary Card */}
        <div className="bg-gray-50 dark:bg-gray-800/60 rounded-2xl p-4 border border-gray-100 dark:border-gray-700/60 mb-6 flex items-center justify-around">
          <div>
            <p className="text-[10px] text-gray-400 font-semibold uppercase tracking-wider mb-1">Duration</p>
            {startedAt ? (
              <TripTimer startedAt={startedAt} />
            ) : (
              <span className="font-mono text-lg font-bold text-gray-700 dark:text-gray-300">--:--</span>
            )}
          </div>
          <div className="w-px h-8 bg-gray-200 dark:bg-gray-700" />
          <div>
            <p className="text-[10px] text-gray-400 font-semibold uppercase tracking-wider mb-1">GPS Broadcasts</p>
            <span className="font-mono text-lg font-bold text-gray-900 dark:text-white">{pingsCount}</span>
          </div>
        </div>

        {/* Action Buttons */}
        <div className="flex flex-col gap-2.5">
          <button
            onClick={onConfirm}
            disabled={isEnding}
            className="w-full py-4 rounded-2xl bg-gradient-to-r from-red-500 to-red-600 text-white font-bold text-base shadow-lg shadow-red-500/30 flex items-center justify-center gap-2 active:scale-[0.98] transition-transform disabled:opacity-50"
          >
            {isEnding ? (
              <>
                <div className="w-5 h-5 rounded-full border-2 border-white border-t-transparent animate-spin" />
                Ending Trip…
              </>
            ) : (
              <>
                <Square className="w-4 h-4 fill-white" />
                Yes, End Trip
              </>
            )}
          </button>

          <button
            onClick={onCancel}
            disabled={isEnding}
            className="w-full py-3.5 rounded-2xl bg-gray-100 dark:bg-gray-800 text-gray-700 dark:text-gray-200 font-semibold text-sm active:scale-[0.98] transition-transform"
          >
            Keep Driving (Cancel)
          </button>
        </div>
      </motion.div>
    </div>
  );
}

// ── Main Component ───────────────────────────────────────────────

export function DriverDashboard() {
  const { user } = useAuthStore();

  // All trip/GPS state comes from the persistent store
  const {
    isTracking, currentTrip, gpsStatus, gpsData, gpsError, routeProgress,
    pingsCount, isWsConnected, bgServiceActive, queuedCount, internetOnline,
    lastHeartbeatAtMs, interruptedTripDetected, dismissInterruptedNotice,
    startTrip, endTrip, resumeTrip, isResuming,
    isApproximateOnly, requestPrecisePermission,
  } = useTripStore();

  const [showDeniedModal, setShowDeniedModal] = useState(false);
  const [showStartReview, setShowStartReview] = useState(false);
  const [isStarting, setIsStarting] = useState(false);
  const [showEndConfirm, setShowEndConfirm] = useState(false);
  const [isEnding, setIsEnding] = useState(false);
  const [showMap, setShowMap] = useState(true);
  const [hasAttemptedStart, setHasAttemptedStart] = useState(false);
  const [readiness, setReadiness] = useState<TrackingPermissionsStatus | null>(null);

  const refreshReadiness = useCallback(async () => {
    if (!isNativeAndroid()) return;
    try {
      const status = await checkTrackingReadiness();
      setReadiness(status);
    } catch {
      // Ignore readiness check error
    }
  }, []);

  useEffect(() => {
    void refreshReadiness();
    const onVisible = () => {
      if (document.visibilityState === 'visible') {
        void refreshReadiness();
      }
    };
    document.addEventListener('visibilitychange', onVisible);
    return () => document.removeEventListener('visibilitychange', onVisible);
  }, [refreshReadiness]);

  const isMobileBrowserHttp =
    typeof window !== 'undefined' &&
    !window.isSecureContext &&
    !Capacitor.isNativePlatform() &&
    window.location.hostname !== 'localhost' &&
    window.location.hostname !== '127.0.0.1';

  const { openLiveBuilder } = useRouteBuilderStore();
  const { data: driver, isLoading } = useQuery<Driver | null>({
    queryKey: ['driver-me', user?.id],
    queryFn: async () => {
      if (isMobileRuntime() && user?.id) {
        const view = await fetchDriverView(user.id, user.role);
        return view?.driver ?? null;
      }
      const res = await api.get('/drivers/me');
      return res.data;
    },
    enabled: user?.role === 'driver' || user?.role === 'bus_coordinator',
  });

  // ── Auto-resume active trip on app restart ──────────────────
  useEffect(() => {
    if (driver && user?.role === 'driver') {
      resumeTrip();
    }
  }, [driver, user?.role, resumeTrip]);

  const handleStartPress = useCallback(async () => {
    if (!driver || !driver.assigned_bus_id || isTracking) return;
    setHasAttemptedStart(true);

    if (isNativeAndroid()) {
      const fg = await requestForegroundAndNotifications();
      setReadiness(fg);
      if (!fg.fineLocation && !fg.coarseLocation) {
        setShowDeniedModal(true);
        return;
      }
      if (!fg.backgroundLocation) {
        const bg = await requestBackgroundAlwaysPermission();
        setReadiness(bg);
      }
    } else {
      try {
        let permStatus = await Geolocation.checkPermissions();
        if (permStatus.location !== 'granted') {
          permStatus = await Geolocation.requestPermissions();
        }
        if (permStatus.location !== 'granted') {
          setShowDeniedModal(true);
          return;
        }
      } catch {
        // Proceed in browsers without Permissions API
      }
    }

    setShowStartReview(true);
  }, [driver, isTracking]);

  const confirmStartTrip = useCallback(async () => {
    if (!driver?.assigned_bus_id || isStarting) return;
    try {
      setIsStarting(true);
      await startTrip(driver.assigned_bus_id, driver.id);
      setShowStartReview(false);
      void refreshReadiness();
    } catch {
      // The trip store reports API/GPS errors to the user.
    } finally {
      setIsStarting(false);
    }
  }, [driver, isStarting, startTrip, refreshReadiness]);

  const handleEndTrip = useCallback(async () => {
    try {
      setIsEnding(true);
      await endTrip();
      setShowEndConfirm(false);
    } finally {
      setIsEnding(false);
    }
  }, [endTrip]);

  if (isLoading) {
    return (
      <div className="flex h-64 items-center justify-center">
        <div className="text-center">
          <div className="w-12 h-12 border-4 border-brand-200 border-t-brand-500 rounded-full animate-spin mx-auto mb-3" />
          <p className="text-sm text-gray-500">Loading your profile…</p>
        </div>
      </div>
    );
  }

  if (!driver) {
    return (
      <div className="flex h-64 items-center justify-center p-4">
        <div className="text-center max-w-sm bg-red-50 dark:bg-red-900/20 rounded-3xl p-8 border border-red-100 dark:border-red-800">
          <AlertTriangle className="w-12 h-12 text-red-500 mx-auto mb-3" />
          <h3 className="text-lg font-bold text-gray-900 dark:text-white mb-2">Profile Not Found</h3>
          <p className="text-sm text-gray-500">Contact your administrator.</p>
        </div>
      </div>
    );
  }

  const busAssigned = driver.assigned_bus_id;

  return (
    <>
      {/* Live Route Builder */}
      <AnimatePresence>
        {user?.role === "bus_coordinator" && busAssigned && <LiveRouteBuilder uid={user.id} busId={busAssigned} />}
      </AnimatePresence>

      {/* GPS Denied Modal */}
      <AnimatePresence>
        {showDeniedModal && <GpsDeniedModal onClose={() => setShowDeniedModal(false)} />}
      </AnimatePresence>

      {/* Start Trip Review */}
      <AnimatePresence>
        {showStartReview && (
          <div className="fixed inset-0 z-[800] flex items-end justify-center bg-[#1D2922]/55 backdrop-blur-sm">
            <motion.div initial={{ opacity: 0, y: 30 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: 30 }} className="w-full max-w-lg rounded-t-[28px] bg-[#FFFDF8] p-6 shadow-2xl" style={{ paddingBottom: 'max(24px, env(safe-area-inset-bottom))' }}>
              <div className="mx-auto mb-4 h-1.5 w-10 rounded-full bg-[#E7DFD0]" />
              <p className="text-[11px] font-bold uppercase tracking-[0.16em] text-[#A9791C]">Pre-trip check</p>
              <h2 className="mt-1 text-xl font-extrabold text-[#35433B]">Ready to start your trip?</h2>
              <p className="mt-2 text-sm leading-relaxed text-[#817A6D]">Confirm that you are using your assigned bus and route. Your location will be shared with linked parents only while this trip is active.</p>
              <div className="mt-4 space-y-2 rounded-2xl border border-[#E7DFD0] bg-white p-4">
                <div className="flex items-center justify-between gap-3 text-sm"><span className="text-[#9B927F]">Assigned bus</span><strong className="max-w-[60%] truncate text-right text-[#35433B]">{driver?.assigned_bus_id ? 'Assignment loaded' : 'Not assigned'}</strong></div>
                <div className="flex items-center justify-between gap-3 text-sm"><span className="text-[#9B927F]">Driver</span><strong className="text-right text-[#35433B]">{user?.full_name || 'Driver account'}</strong></div>
                <div className="flex items-center justify-between gap-3 text-sm">
                  <span className="text-[#9B927F]">GPS permission</span>
                  <strong className="text-right text-[#35433B]">
                    {!isNativeAndroid()
                      ? 'Location granted'
                      : readiness?.fineLocation
                        ? readiness?.backgroundLocation
                          ? 'Precise • Allow all the time'
                          : 'Precise (Foreground)'
                        : 'Coarse / Required'}
                  </strong>
                </div>
              </div>
              <div className="mt-5 grid grid-cols-2 gap-3">
                <button type="button" onClick={() => setShowStartReview(false)} disabled={isStarting} className="rounded-xl border border-[#E7DFD0] bg-white py-3.5 text-sm font-bold text-[#6E6A5F] disabled:opacity-50">Cancel</button>
                <button type="button" onClick={confirmStartTrip} disabled={isStarting || !driver?.assigned_bus_id} className="rounded-xl bg-[#35433B] py-3.5 text-sm font-bold text-white disabled:opacity-50">{isStarting ? 'Starting…' : 'Confirm & Start'}</button>
              </div>
            </motion.div>
          </div>
        )}
      </AnimatePresence>

      {/* End Trip Confirmation Modal */}
      <AnimatePresence>
        {showEndConfirm && (
          <EndTripConfirmModal
            startedAt={currentTrip?.started_at}
            pingsCount={pingsCount}
            isEnding={isEnding}
            onConfirm={handleEndTrip}
            onCancel={() => setShowEndConfirm(false)}
          />
        )}
      </AnimatePresence>

      <div className="p-4 space-y-3">

        {/* Status Header Card */}
        <motion.div
          initial={{ opacity: 0, y: -8 }}
          animate={{ opacity: 1, y: 0 }}
          className="bg-gradient-to-br from-[#F7C948] to-[#F4A261] text-[#35433B] rounded-2xl p-4 text-[#35433B] relative overflow-hidden"
        >
          <div className="absolute -top-6 -right-6 w-24 h-24 bg-white/10 rounded-full" />
          <div className="relative flex items-center justify-between">
            <div>
              <p className="text-[#35433B]/65 text-xs font-medium">Welcome back,</p>
              <h2 className="text-lg font-bold text-[#35433B]">{user?.full_name?.split(' ')[0]}</h2>
            </div>
            <div className={`px-3 py-1.5 rounded-xl text-xs font-bold border ${
              isTracking
                ? 'bg-green-400/20 border-green-400/30 text-green-200'
                : 'bg-white/35 border-white/50 text-[#35433B]'
            }`}>
              {isTracking ? '● ON TRIP' : '● OFF DUTY'}
            </div>
          </div>
        </motion.div>

        {busAssigned && <DriverBusTab />}
        {user?.role === 'bus_coordinator' && busAssigned ? (
          <>
            <button onClick={() => openLiveBuilder(user.id, busAssigned)} className="w-full rounded-xl bg-[#35433B] py-4 font-bold text-white">
              Open Live Route Builder
            </button>
          </>
        ) : busAssigned ? (
          <div className="space-y-3">
            {/* Interrupted Tracking Notice (after force-stop or process termination) */}
            {interruptedTripDetected && (
              <div className="rounded-2xl border border-[#F4A261] bg-[#FFF9ED] p-4 text-xs text-[#35433B] space-y-2 shadow-sm">
                <div className="flex items-center justify-between gap-2">
                  <div className="flex items-center gap-2 font-bold text-sm">
                    <AlertTriangle className="w-4 h-4 text-[#D97706] shrink-0" />
                    <span>Tracking Was Interrupted</span>
                  </div>
                  <button
                    type="button"
                    onClick={dismissInterruptedNotice}
                    className="text-[11px] font-semibold text-[#817A6D]"
                  >
                    Dismiss
                  </button>
                </div>
                <p className="text-[#6E6A5F] leading-relaxed">
                  SKH Transit was closed or force-stopped while your trip was active. Reopening the app has resumed background tracking. Keep the trip notification active and avoid force-stopping Android apps during a route.
                </p>
              </div>
            )}

            {/* Background Location & Battery Readiness Card (only shown after clicking Start Trip or while active) */}
            {(isTracking || hasAttemptedStart) && isNativeAndroid() && readiness && (!readiness.fineLocation || !readiness.backgroundLocation || !readiness.batteryOptimizationIgnored) && (
              <div className="rounded-2xl border border-[#F7C948] bg-[#FFFDF7] p-4 text-xs text-[#35433B] space-y-3 shadow-sm">
                <div className="flex items-center gap-2 font-bold text-sm">
                  <ShieldCheck className="w-4 h-4 text-[#D49B24] shrink-0" />
                  <span>Background GPS Setup</span>
                </div>

                {(!readiness.fineLocation || !readiness.backgroundLocation) && (
                  <div className="flex items-center justify-between gap-3 rounded-xl bg-[#FFF9ED] p-3 border border-[#E7DFD0]">
                    <div>
                      <p className="font-bold text-[#35433B]">
                        {!readiness.fineLocation ? 'Enable Precise Location' : 'Allow All The Time'}
                      </p>
                      <p className="text-[11px] text-[#817A6D] mt-0.5">
                        Required so GPS continues when the screen is locked or app is minimized.
                      </p>
                    </div>
                    <button
                      type="button"
                      onClick={async () => {
                        if (!readiness.fineLocation) {
                          const next = await requestForegroundAndNotifications();
                          setReadiness(next);
                        } else {
                          const next = await requestBackgroundAlwaysPermission();
                          setReadiness(next);
                          if (!next.backgroundLocation) {
                            await openAndroidLocationSettings();
                          }
                        }
                      }}
                      className="px-3 py-2 rounded-xl bg-[#35433B] text-white font-bold text-[11px] shrink-0"
                    >
                      Enable
                    </button>
                  </div>
                )}

                {!readiness.batteryOptimizationIgnored && (
                  <div className="flex items-center justify-between gap-3 rounded-xl bg-[#FFF9ED] p-3 border border-[#E7DFD0]">
                    <div>
                      <p className="font-bold text-[#35433B] flex items-center gap-1.5">
                        <BatteryWarning className="w-3.5 h-3.5 text-[#D97706]" />
                        Disable Battery Optimization
                      </p>
                      <p className="text-[11px] text-[#817A6D] mt-0.5">
                        Set SKH Transit battery usage to Unrestricted so Android does not pause GPS.
                      </p>
                    </div>
                    <button
                      type="button"
                      onClick={() => {
                        void openAndroidBatterySettings();
                      }}
                      className="px-3 py-2 rounded-xl bg-[#F4A261] text-[#35433B] font-bold text-[11px] shrink-0"
                    >
                      Settings
                    </button>
                  </div>
                )}
              </div>
            )}

            {/* Android Approximate Location Warning */}
            {isApproximateOnly && (
              <div className="bg-rose-50 dark:bg-rose-900/20 border border-rose-300 dark:border-rose-700 rounded-2xl p-4 text-xs text-rose-800 dark:text-rose-200 space-y-2.5 shadow-sm">
                <div className="flex items-center gap-2 font-bold text-rose-900 dark:text-rose-100 text-sm">
                  <AlertTriangle className="w-4 h-4 text-rose-600 shrink-0" />
                  <span>Precise Location Required</span>
                </div>
                <p>
                  Android is currently providing <strong>Approximate Location</strong> (~1 km off). Apps like Zomato & Google Maps require <strong>Precise Location</strong> to lock onto your exact meter-level GPS.
                </p>
                <button
                  type="button"
                  onClick={requestPrecisePermission}
                  className="px-4 py-2 rounded-xl bg-gradient-to-r from-rose-500 to-rose-600 text-white font-bold text-xs shadow-md shadow-rose-500/30 active:scale-95 transition-transform"
                >
                  Enable Precise Location
                </button>
              </div>
            )}

            {/* Mobile Browser HTTP Notice */}
            {isMobileBrowserHttp && (
              <div className="bg-amber-50 dark:bg-amber-900/20 border border-amber-300 dark:border-amber-700 rounded-2xl p-4 text-xs text-amber-800 dark:text-amber-200 space-y-1.5 shadow-sm">
                <div className="flex items-center gap-2 font-bold text-amber-900 dark:text-amber-100 text-sm">
                  <AlertTriangle className="w-4 h-4 text-amber-600 shrink-0" />
                  <span>Mobile Browser Notice</span>
                </div>
                <p>
                  Testing via plain HTTP on mobile (<code className="bg-amber-100 dark:bg-amber-800/40 px-1 py-0.5 rounded font-mono text-[11px]">{window.location.host}</code>). Mobile Chrome restricts GPS on non-HTTPS networks.
                </p>
                <p className="font-medium text-amber-700 dark:text-amber-300">
                  For full native GPS functionality, use the <strong>SKH Transit Android APK</strong> or configure Chrome's insecure origin flag.
                </p>
              </div>
            )}

            {/* GPS Status Banner */}
            <AnimatePresence mode="wait">
              <motion.div
                key={gpsStatus}
                initial={{ opacity: 0, y: 8 }}
                animate={{ opacity: 1, y: 0 }}
                exit={{ opacity: 0, y: -8 }}
                className={`rounded-2xl px-4 py-3.5 flex items-center gap-3 border text-sm font-medium ${
                  gpsStatus === 'active'   ? 'bg-green-50 dark:bg-green-900/20 border-green-200 dark:border-green-800 text-green-700 dark:text-green-400'
                  : gpsStatus === 'acquiring' ? 'bg-[#F8F6F0] border-[#E7DFD0] text-[#35433B]'
                  : gpsStatus === 'error'  ? 'bg-red-50 dark:bg-red-900/20 border-red-200 dark:border-red-800 text-red-700 dark:text-red-400'
                  : 'bg-gray-50 dark:bg-gray-800 border-gray-200 dark:border-gray-700 text-gray-600 dark:text-gray-400'
                }`}
              >
                {gpsStatus === 'active'    && <><CheckCircle2 className="w-5 h-5 shrink-0" /><span>GPS Active — Broadcasting live</span></>}
                {gpsStatus === 'acquiring' && <><div className="w-5 h-5 border-2 border-[#D49B24] border-t-transparent rounded-full animate-spin shrink-0" /><span>Acquiring GPS signal…</span></>}
                {gpsStatus === 'error'     && <><AlertTriangle className="w-5 h-5 shrink-0" /><span>{gpsError || 'GPS error'}</span></>}
                {gpsStatus === 'idle'      && <><Satellite className="w-5 h-5 shrink-0" /><span>Tap Start Trip to begin</span></>}
                {isTracking && (
                  <div className="ml-auto flex items-center gap-1.5 text-xs shrink-0">
                    {!internetOnline ? (
                      <><WifiOff className="w-4 h-4 text-[#D97706]" /><span>Offline ({queuedCount} queued)</span></>
                    ) : queuedCount > 0 ? (
                      <><Wifi className="w-4 h-4 text-[#D49B24]" /><span>Syncing ({queuedCount})</span></>
                    ) : isWsConnected ? (
                      <><Wifi className="w-4 h-4" /><span>Live</span></>
                    ) : (
                      <><WifiOff className="w-4 h-4" /><span>Reconnecting…</span></>
                    )}
                  </div>
                )}
              </motion.div>
            </AnimatePresence>

            {/* Foreground Service & Heartbeat Bar during Active Trip */}
            {isTracking && (
              <div className="rounded-2xl border border-[#E7DFD0] bg-white px-4 py-3 flex items-center justify-between gap-2 text-xs text-[#35433B]">
                <div className="flex items-center gap-2 min-w-0">
                  <Radio className={`w-4 h-4 shrink-0 ${bgServiceActive || !isNativeAndroid() ? 'text-green-600' : 'text-[#D97706]'}`} />
                  <span className="truncate font-semibold">
                    {bgServiceActive
                      ? 'Background Service Active ("SKH Transit – Bus Tracking Active")'
                      : isNativeAndroid()
                        ? 'Background Service Starting…'
                        : 'Live Tracking Active'}
                  </span>
                </div>
                <span className="text-[11px] text-[#817A6D] shrink-0">
                  {lastHeartbeatAtMs
                    ? `Heartbeat ${new Date(lastHeartbeatAtMs).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit', second: '2-digit' })}`
                    : queuedCount > 0
                      ? `${queuedCount} buffered`
                      : 'Monitoring'}
                </span>
              </div>
            )}

            {/* Live Stats (only during trip) */}
            <AnimatePresence>
              {isTracking && (
                <motion.div
                  initial={{ opacity: 0, height: 0 }}
                  animate={{ opacity: 1, height: 'auto' }}
                  exit={{ opacity: 0, height: 0 }}
                  className="space-y-2.5"
                >
                  <div className="grid grid-cols-3 gap-2.5">
                    {[
                      { label: 'Speed', value: gpsData ? `${Math.round(gpsData.speed)}` : '--', unit: 'km/h', icon: Gauge, color: 'text-[#35433B] bg-[#E9EFE6]', sub: null },
                      { label: 'Pings',  value: String(pingsCount), unit: '', icon: Activity, color: 'text-green-500 bg-green-50 dark:bg-green-900/20', sub: null },
                      {
                        label: 'Accuracy',
                        value: gpsData ? `±${Math.round(gpsData.accuracy)}` : '--',
                        unit: 'm',
                        icon: Satellite,
                        color: gpsData && gpsData.accuracy <= 15 ? 'text-emerald-500 bg-emerald-50 dark:bg-emerald-900/20' : 'text-purple-500 bg-purple-50 dark:bg-purple-900/20',
                        sub: gpsData ? (gpsData.accuracy <= 10 ? 'Pinpoint' : gpsData.accuracy <= 25 ? 'High' : 'Refining...') : null,
                      },
                    ].map(({ label, value, unit, icon: Icon, color, sub }) => (
                      <div key={label} className="bg-white dark:bg-gray-900 rounded-2xl p-3 border border-gray-100 dark:border-gray-800 text-center">
                        <div className={`w-8 h-8 rounded-xl ${color} flex items-center justify-center mx-auto mb-1.5`}>
                          <Icon className="w-4 h-4" />
                        </div>
                        <p className="text-base font-bold text-gray-900 dark:text-white">
                          {value}<span className="text-[10px] font-normal text-gray-400 ml-0.5">{unit}</span>
                        </p>
                        <p className="text-[10px] text-gray-400">{label}</p>
                        {sub && (
                          <p className={`text-[9px] font-bold mt-0.5 ${sub.includes('Pinpoint') ? 'text-emerald-600 dark:text-emerald-400' : 'text-amber-500'}`}>
                            {sub}
                          </p>
                        )}
                      </div>
                    ))}
                  </div>

                  {currentTrip?.started_at && (
                    <div className="bg-white dark:bg-gray-900 rounded-2xl p-3.5 border border-gray-100 dark:border-gray-800 flex items-center justify-between">
                      <div className="flex items-center gap-2">
                        <Clock className="w-5 h-5 text-brand-500" />
                        <span className="text-xs text-gray-500">Duration</span>
                      </div>
                      <TripTimer startedAt={currentTrip.started_at} />
                    </div>
                  )}

                  {gpsData && (
                    <div className="bg-gray-50 dark:bg-gray-900 rounded-2xl px-3.5 py-2.5 border border-gray-100 dark:border-gray-800">
                      <p className="text-[10px] text-gray-400 mb-0.5">LIVE COORDINATES</p>
                      <p className="font-mono text-xs text-gray-700 dark:text-gray-300">
                        {gpsData.lat.toFixed(6)}, {gpsData.lng.toFixed(6)}
                      </p>
                    </div>
                  )}

                  {/* Driver Live Map */}
                  {gpsData && (
                    <div className="space-y-2">
                      <div className="flex items-center justify-between px-1">
                        <span className="text-xs font-bold text-gray-700 dark:text-gray-300 flex items-center gap-1.5">
                          <MapIcon className="w-3.5 h-3.5 text-brand-500" />
                          Live Vehicle Map
                        </span>
                        <button
                          type="button"
                          onClick={() => setShowMap(!showMap)}
                          className="text-xs font-semibold text-brand-600 dark:text-brand-400 flex items-center gap-1 hover:underline"
                        >
                          {showMap ? (
                            <>Hide Map <ChevronUp className="w-3.5 h-3.5" /></>
                          ) : (
                            <>Show Map <ChevronDown className="w-3.5 h-3.5" /></>
                          )}
                        </button>
                      </div>

                      {showMap && (
                        <DriverLiveMap
                          lat={gpsData.lat}
                          lng={gpsData.lng}
                          accuracy={gpsData.accuracy}
                        />
                      )}
                    </div>
                  )}

                  {/* Route Progress Card */}
                  {routeProgress && (
                    <div className="bg-brand-50 dark:bg-brand-900/20 rounded-2xl p-4 border border-brand-200 dark:border-brand-800/50 relative overflow-hidden">
                      <div className="absolute top-0 right-0 p-2 opacity-10">
                        <MapPin className="w-16 h-16 text-brand-500" />
                      </div>
                      <p className="text-[10px] text-brand-600 dark:text-brand-400 font-bold uppercase tracking-wider mb-1">Next Stop</p>
                      <h3 className="text-lg font-bold text-gray-900 dark:text-white mb-3 pr-12">{routeProgress.next_stop_name}</h3>
                      <div className="flex items-center gap-4">
                        <div>
                          <p className="text-xs text-gray-500 dark:text-gray-400">Distance</p>
                          <p className="text-sm font-bold text-brand-600 dark:text-brand-400">{routeProgress.distance_to_next_km} km</p>
                        </div>
                        <div className="w-px h-6 bg-brand-200 dark:bg-brand-800/50" />
                        <div>
                          <p className="text-xs text-gray-500 dark:text-gray-400">Remaining</p>
                          <p className="text-sm font-bold text-gray-900 dark:text-white">{routeProgress.stops_remaining} stops</p>
                        </div>
                      </div>
                    </div>
                  )}
                </motion.div>
              )}
            </AnimatePresence>

            {/* Start / End Trip Button */}
            {!isTracking ? (
              <motion.button
                whileTap={{ scale: 0.97 }}
                onClick={handleStartPress}
                disabled={isResuming}
                className={`w-full py-5 rounded-2xl bg-gradient-to-r from-brand-500 to-brand-600 text-white font-bold text-lg shadow-xl shadow-brand-500/30 flex items-center justify-center gap-3 active:scale-[0.98] transition-transform ${isResuming ? 'opacity-50' : ''}`}
              >
                <div className="w-10 h-10 bg-white/20 rounded-xl flex items-center justify-center">
                  {isResuming ? (
                    <div className="w-5 h-5 rounded-full border-2 border-white border-t-transparent animate-spin" />
                  ) : (
                    <Play className="w-5 h-5 fill-white" />
                  )}
                </div>
                {isResuming ? 'Checking...' : 'Start Trip'}
              </motion.button>
            ) : (
              <motion.button
                whileTap={{ scale: 0.97 }}
                onClick={() => setShowEndConfirm(true)}
                className="w-full py-5 rounded-2xl bg-gradient-to-r from-red-500 to-red-600 text-white font-bold text-lg shadow-xl shadow-red-500/30 flex items-center justify-center gap-3 active:scale-[0.98] transition-transform"
              >
                <div className="w-10 h-10 bg-white/20 rounded-xl flex items-center justify-center">
                  <Square className="w-5 h-5 fill-white" />
                </div>
                End Trip
              </motion.button>
            )}

            {!isTracking && (
              <div className="flex items-center gap-2 p-3.5 rounded-xl bg-gray-50 dark:bg-gray-800/50 border border-gray-100 dark:border-gray-700">
                <Lock className="w-4 h-4 text-gray-400 shrink-0" />
                <p className="text-xs text-gray-400">
                  Your location is <strong className="text-gray-600 dark:text-gray-300">only shared</strong> when a trip is active.
                </p>
              </div>
            )}
          </div>
        ) : (
          <motion.div
            initial={{ opacity: 0, scale: 0.95 }}
            animate={{ opacity: 1, scale: 1 }}
            className="bg-amber-50 dark:bg-amber-900/20 border border-amber-200 dark:border-amber-800 rounded-2xl p-5 flex items-center gap-4"
          >
            <MapPin className="w-10 h-10 text-amber-500 shrink-0" />
            <div>
              <h3 className="text-sm font-bold text-gray-900 dark:text-white">No Bus Assigned</h3>
              <p className="text-xs text-gray-500 mt-0.5">Contact your school admin to assign a bus.</p>
            </div>
          </motion.div>
        )}
      </div>
    </>
  );
}
