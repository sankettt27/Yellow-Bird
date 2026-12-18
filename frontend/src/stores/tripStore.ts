/**
 * Trip Store — Persists active trip and GPS state across tab navigation AND app restarts.
 *
 * Key behaviors:
 * - GPS watchPosition runs at the store level, not inside a component,
 *   so switching driver tabs NEVER stops the trip.
 * - `currentTrip` and `isTracking` are persisted to localStorage so the
 *   driver sees "ON TRIP" immediately on app restart (before API confirms).
 * - `resumeTrip()` is called on DriverDashboard mount — it checks the
 *   backend for an active trip and restarts GPS + WebSocket if found.
 */

import { create } from 'zustand';
import toast from 'react-hot-toast';
import api from '@/lib/api';
import { wsClient } from '@/lib/socket';
import {
  publishBusLocationToFirebase,
  publishBusTripEventToFirebase,
} from '@/lib/firebaseLive';
import { auth } from '@/lib/firebase';
import {
  endFirebaseTrip,
  fetchDriverView,
  findActiveFirebaseTrip,
  isMobileRuntime,
  startFirebaseTrip,
} from '@/lib/firebaseMobile';
import {
  getNativeTrackingStatus,
  isNativeAndroid,
  refreshNativeTrackingTokens,
  startNativeBackgroundTracking,
  stopNativeBackgroundTracking,
  subscribeNativeTrackingStatus,
} from '@/lib/backgroundTracking';
import type { Trip } from '@/types';
import { Geolocation } from '@capacitor/geolocation';

// ── localStorage helpers ─────────────────────────────────────────
const STORAGE_KEY = 'yb_active_trip';

function saveTripToStorage(trip: Trip | null) {
  if (trip) {
    localStorage.setItem(STORAGE_KEY, JSON.stringify(trip));
  } else {
    localStorage.removeItem(STORAGE_KEY);
  }
}

function loadTripFromStorage(): Trip | null {
  try {
    const raw = localStorage.getItem(STORAGE_KEY);
    return raw ? JSON.parse(raw) : null;
  } catch {
    return null;
  }
}

// ── Types ────────────────────────────────────────────────────────
export interface GpsData {
  lat: number;
  lng: number;
  speed: number;
  accuracy: number;
}

interface TripState {
  // Trip
  currentTrip: Trip | null;
  isTracking: boolean;
  isResuming: boolean;  // true while checking backend for active trip

  // GPS
  gpsStatus: 'idle' | 'acquiring' | 'active' | 'error';
  gpsError: string | null;
  gpsData: GpsData | null;
  isApproximateOnly: boolean;
  routeProgress: {
    next_stop_name: string;
    stops_remaining: number;
    distance_to_next_km: number;
  } | null;
  pingsCount: number;

  // WebSocket / Live Background Sync
  isWsConnected: boolean;
  bgServiceActive: boolean;
  queuedCount: number;
  internetOnline: boolean;
  lastHeartbeatAtMs: number | null;
  interruptedTripDetected: boolean;

  // Watch handle (not reactive, just stored here for cleanup)
  _watchId: string | null;
  _wakeLock: any | null;
  _visibilityHandler: (() => void) | null;
  _nativeUnsub: (() => void) | null;
  _networkCleanup: (() => void) | null;

  // Actions
  startTrip: (busId: string, driverId: string) => Promise<void>;
  endTrip: () => Promise<void>;
  resumeTrip: () => Promise<void>;
  dismissInterruptedNotice: () => void;
  requestPrecisePermission: () => Promise<void>;
  _beginGps: (busId: string, tripId: string) => void;
  _requestWakeLock: () => Promise<void>;
  _haltGps: () => void;
  reset: () => void;
}

// ── Read initial state from localStorage ─────────────────────────
const savedTrip = loadTripFromStorage();

export const useTripStore = create<TripState>((set, get) => ({
  currentTrip: savedTrip,
  isTracking: !!savedTrip,
  isResuming: false,
  gpsStatus: 'idle',
  gpsError: null,
  gpsData: null,
  isApproximateOnly: false,
  routeProgress: null,
  pingsCount: 0,
  isWsConnected: false,
  bgServiceActive: false,
  queuedCount: 0,
  internetOnline: typeof navigator !== 'undefined' ? navigator.onLine : true,
  lastHeartbeatAtMs: null,
  interruptedTripDetected: false,
  _watchId: null,
  _wakeLock: null,
  _visibilityHandler: null,
  _nativeUnsub: null,
  _networkCleanup: null,

  startTrip: async (busId: string, driverId: string) => {
    try {
      let trip: Trip;
      if (isMobileRuntime()) {
        const uid = auth.currentUser?.uid;
        if (!uid) throw new Error('Not signed in to Firebase.');
        const view = await fetchDriverView(uid);
        trip = await startFirebaseTrip({
          userId: uid,
          driverId,
          busId,
          routeId: view?.route?.id ?? view?.bus?.assigned_route_id ?? null,
          schoolId: view?.bus?.school_id ?? null,
          busNumber: view?.bus?.bus_number ?? view?.driver?.bus_number ?? null,
          parentUserIds: view?.parent_user_ids ?? [],
        });
      } else {
        const res = await api.post('/tracking/trips/start', {
          bus_id: busId,
          driver_id: driverId,
          trip_type: 'MORNING',
        });
        trip = res.data;
      }
      saveTripToStorage(trip);
      set({
        currentTrip: trip,
        isTracking: true,
        interruptedTripDetected: false,
      });
      toast.success('Trip started! Background GPS service active.');
      void publishBusTripEventToFirebase(trip.bus_id, 'TRIP_STARTED', {
        trip_id: trip.id,
        driver_id: trip.driver_id,
        message: 'Bus trip started.',
      });
      if (isNativeAndroid()) {
        await startNativeBackgroundTracking({
          busId: trip.bus_id,
          tripId: trip.id,
          driverId: trip.driver_id,
          driverUserId: auth.currentUser?.uid || trip.driver_id,
        });
        set({ bgServiceActive: true });
      }
      get()._beginGps(trip.bus_id, trip.id);
    } catch (err: any) {
      toast.error(err.response?.data?.detail || err?.message || 'Failed to start trip');
      throw err;
    }
  },

  endTrip: async () => {
    const { currentTrip } = get();
    if (!currentTrip) return;
    try {
      if (isNativeAndroid()) {
        await stopNativeBackgroundTracking().catch(() => {});
      }
      if (isMobileRuntime()) {
        const uid = auth.currentUser?.uid;
        const view = uid ? await fetchDriverView(uid) : null;
        await endFirebaseTrip({
          tripId: currentTrip.id,
          busId: currentTrip.bus_id,
          busNumber: view?.bus?.bus_number ?? view?.driver?.bus_number ?? null,
          parentUserIds: view?.parent_user_ids ?? [],
        });
      } else {
        await api.post(`/tracking/trips/${currentTrip.id}/end`);
      }
      await publishBusTripEventToFirebase(currentTrip.bus_id, 'TRIP_ENDED', {
        trip_id: currentTrip.id,
        driver_id: currentTrip.driver_id,
        message: 'Bus trip completed.',
      });
      await get()._haltGps();
      saveTripToStorage(null);
      set({
        currentTrip: null,
        isTracking: false,
        isWsConnected: false,
        bgServiceActive: false,
        queuedCount: 0,
        lastHeartbeatAtMs: null,
        interruptedTripDetected: false,
        gpsData: null,
        routeProgress: null,
        gpsStatus: 'idle',
        pingsCount: 0,
      });
      toast.success('Trip completed! Location sharing stopped.');
    } catch (err: any) {
      toast.error(err.response?.data?.detail || err?.message || 'Failed to end trip');
      throw err;
    }
  },

  resumeTrip: async () => {
    // Don't resume if already tracking with active GPS
    if (get()._watchId !== null) return;

    set({ isResuming: true });
    try {
      const nativeStatus = await getNativeTrackingStatus().catch(() => null);
      let trip: Trip | null = null;
      if (isMobileRuntime()) {
        await auth.authStateReady();
        const uid = auth.currentUser?.uid;
        trip = uid ? await findActiveFirebaseTrip(uid) : null;
      } else {
        const res = await api.get('/tracking/trips/my-active');
        trip = res.data;
      }

      if (trip) {
        const wasInterrupted =
          !!nativeStatus?.interruptedWasActive ||
          (isNativeAndroid() && nativeStatus != null && !nativeStatus.isRunning);
        saveTripToStorage(trip);
        set({
          currentTrip: trip,
          isTracking: true,
          bgServiceActive: !!nativeStatus?.isRunning,
          queuedCount: nativeStatus?.queuedCount ?? 0,
          lastHeartbeatAtMs: nativeStatus?.lastHeartbeatAtMs || null,
          interruptedTripDetected: wasInterrupted,
        });
        if (isNativeAndroid()) {
          await startNativeBackgroundTracking({
            busId: trip.bus_id,
            tripId: trip.id,
            driverId: trip.driver_id,
            driverUserId: auth.currentUser?.uid || trip.driver_id,
          });
          set({ bgServiceActive: true });
        }
        if (wasInterrupted) {
          toast('Background tracking was interrupted when the app closed. Resuming now.', {
            icon: '⚠️',
            duration: 5000,
          });
        }
        get()._beginGps(trip.bus_id, trip.id);
      } else {
        if (nativeStatus?.isRunning) {
          await stopNativeBackgroundTracking().catch(() => {});
        }
        // No active trip — clear any stale local state
        saveTripToStorage(null);
        set({
          currentTrip: null,
          isTracking: false,
          bgServiceActive: false,
          interruptedTripDetected: false,
          gpsStatus: 'idle',
        });
      }
    } catch (err) {
      // Network error — keep whatever local state we have
      console.warn('Could not check for active trip:', err);
    } finally {
      set({ isResuming: false });
    }
  },

  dismissInterruptedNotice: () => set({ interruptedTripDetected: false }),

  _requestWakeLock: async () => {
    if ('wakeLock' in navigator) {
      try {
        // @ts-ignore
        const lock = await navigator.wakeLock.request('screen');
        set({ _wakeLock: lock });

        const handler = async () => {
          if (document.visibilityState === 'visible' && get().isTracking) {
            try {
              // @ts-ignore
              const newLock = await navigator.wakeLock.request('screen');
              set({ _wakeLock: newLock });
            } catch (e) {
              console.warn('Could not re-acquire wake lock:', e);
            }
          }
        };
        document.addEventListener('visibilitychange', handler);
        set({ _visibilityHandler: handler });
      } catch (err) {
        console.warn('Wake Lock request failed:', err);
      }
    }
  },

  requestPrecisePermission: async () => {
    try {
      const res = await Geolocation.requestPermissions({ permissions: ['location'] });
      const isApproximateOnly = res.coarseLocation === 'granted' && res.location !== 'granted';
      set({ isApproximateOnly });
      if (res.location === 'granted') {
        toast.success('Precise GPS permission granted! Locking pinpoint satellite coordinates.');
        const { isTracking, currentTrip } = get();
        if (isTracking && currentTrip) {
          await get()._haltGps();
          get()._beginGps(currentTrip.bus_id, currentTrip.id);
        }
      } else if (isApproximateOnly) {
        toast.error('Android is still in Approximate mode. Please choose "Precise" in Location permissions.');
      }
    } catch (e: any) {
      toast.error(e?.message || 'Could not request precise location');
    }
  },

  _beginGps: async (busId: string, tripId: string) => {
    set({ gpsStatus: 'acquiring', gpsError: null });

    await get()._requestWakeLock();

    // Check / prompt permissions and verify whether Precise Location is granted
    try {
      let permStatus = await Geolocation.checkPermissions();
      if (permStatus.location === 'prompt' || permStatus.location === 'prompt-with-rationale') {
        permStatus = await Geolocation.requestPermissions({ permissions: ['location'] });
      }
      const isApproximateOnly = permStatus.coarseLocation === 'granted' && permStatus.location !== 'granted';
      set({ isApproximateOnly });
      if (isApproximateOnly) {
        toast('⚠️ Approximate location active. Enable Precise Location for meter-level accuracy like Google Maps.', {
          icon: '📍',
          duration: 6000,
        });
      }
    } catch {
      // Browser or permission API not available — continue
    }

    const firebaseOnly = isMobileRuntime();
    const nativeAndroid = isNativeAndroid();

    if (typeof window !== 'undefined' && !get()._networkCleanup) {
      const handleOnline = () => {
        set({ internetOnline: true });
        void refreshNativeTrackingTokens();
      };
      const handleOffline = () => set({ internetOnline: false });
      window.addEventListener('online', handleOnline);
      window.addEventListener('offline', handleOffline);
      set({
        internetOnline: navigator.onLine,
        _networkCleanup: () => {
          window.removeEventListener('online', handleOnline);
          window.removeEventListener('offline', handleOffline);
        },
      });
    }

    if (nativeAndroid && !get()._nativeUnsub) {
      void subscribeNativeTrackingStatus((status) => {
        set((s) => ({
          bgServiceActive: status.isRunning,
          queuedCount: status.queuedCount ?? 0,
          lastHeartbeatAtMs: status.lastHeartbeatAtMs || s.lastHeartbeatAtMs,
          ...(status.lastLat && status.lastLng
            ? {
                gpsData: {
                  lat: status.lastLat,
                  lng: status.lastLng,
                  speed: status.lastSpeed ?? 0,
                  accuracy: status.lastAccuracy ?? 0,
                },
                gpsStatus: 'active',
              }
            : {}),
        }));
      }).then((unsub) => set({ _nativeUnsub: unsub }));
    }

    if (firebaseOnly) {
      set({ isWsConnected: typeof navigator === 'undefined' ? true : navigator.onLine });
    } else {
      wsClient.connectDriver(busId);
      wsClient.onConnect(() => set({ isWsConnected: true }));
      wsClient.onDisconnect(() => set({ isWsConnected: false }));
      wsClient.onMessage((data) => {
        if (data.route_progress) {
          set({ routeProgress: data.route_progress });
        }
      });
    }

    // ── Phase 1: High-Precision Initial Fix ────────────────────────
    // Always use enableHighAccuracy: true and maximumAge: 0.
    // Never accept stale cell-tower fixes!
    try {
      const initialPos = await Geolocation.getCurrentPosition({
        enableHighAccuracy: true,
        timeout: 7000,
        maximumAge: 0,
      });
      if (initialPos && initialPos.coords) {
        const { latitude, longitude, speed, heading, accuracy } = initialPos.coords;
        const speedKmh = speed !== null ? speed * 3.6 : 0;
        set((s) => ({
          gpsData: { lat: latitude, lng: longitude, speed: speedKmh, accuracy: accuracy ?? 0 },
          gpsStatus: 'active',
          pingsCount: s.pingsCount + 1,
        }));
        if (!firebaseOnly) {
          wsClient.send({
            latitude,
            longitude,
            speed: speedKmh,
            heading: heading ?? 0,
            accuracy: accuracy ?? 0,
            trip_id: tripId,
          });
        }
        void publishBusLocationToFirebase(busId, {
          trip_id: tripId,
          latitude,
          longitude,
          speed: speedKmh,
          heading: heading ?? 0,
          accuracy: accuracy ?? 0,
        });
      }
    } catch {
      // High-accuracy watch below will catch the fix
    }

    // ── Phase 2: High-Frequency Pinpoint Telemetry Stream ─────────
    // 1-second update interval (1000ms), enableHighAccuracy: true, maximumAge: 0
    // enableLocationFallback: false forces Google Play Services Fused GNSS for meter-level accuracy.
    const watchId = await Geolocation.watchPosition(
      {
        enableHighAccuracy: true,
        timeout: 10000,
        maximumAge: 0,
        interval: 1000,
        minimumUpdateInterval: 1000,
        enableLocationFallback: false,
      } as any,
      (position, err) => {
        if (err) {
          if (get().gpsData !== null) {
            console.warn('Transient GPS watch drop ignored:', err.message || err);
            return;
          }

          const msg = (err.message || '').toLowerCase();
          const isTransient =
            msg.includes('timeout') ||
            msg.includes('time') ||
            msg.includes('obtain') ||
            msg.includes('unavailable') ||
            msg.includes('position');

          if (isTransient) {
            return;
          }

          set({ gpsError: err.message || 'GPS error', gpsStatus: 'error' });
          toast.error(`GPS Error: ${err.message || 'Location unavailable'}`);
          return;
        }

        if (position && position.coords) {
          const { latitude, longitude, speed, heading, accuracy } = position.coords;
          const speedKmh = speed !== null ? speed * 3.6 : 0;

          // Precision filter: If current fix is already pinpoint (< 15m),
          // reject sudden coarse jumps (accuracy > 70m) that happen when phone temporarily falls back to a distant cell tower
          const currentGps = get().gpsData;
          if (currentGps && currentGps.accuracy > 0 && currentGps.accuracy < 15 && (accuracy ?? 999) > 70) {
            console.warn(`Ignoring coarse jump (±${Math.round(accuracy ?? 0)}m) to maintain pinpoint lock`);
            return;
          }

          set((s) => ({
            gpsData: { lat: latitude, lng: longitude, speed: speedKmh, accuracy: accuracy ?? 0 },
            gpsStatus: 'active',
            pingsCount: s.pingsCount + 1,
          }));
          if (!firebaseOnly) {
            wsClient.send({
              latitude,
              longitude,
              speed: speedKmh,
              heading: heading ?? 0,
              accuracy: accuracy ?? 0,
              trip_id: tripId,
            });
          }
          if (!nativeAndroid) {
            void publishBusLocationToFirebase(busId, {
              trip_id: tripId,
              latitude,
              longitude,
              speed: speedKmh,
              heading: heading ?? 0,
              accuracy: accuracy ?? 0,
            });
          }
        }
      }
    );

    set({ _watchId: watchId });
  },

  _haltGps: async () => {
    const { _watchId, _wakeLock, _visibilityHandler, _nativeUnsub, _networkCleanup } = get();
    if (_watchId !== null) {
      await Geolocation.clearWatch({ id: _watchId });
    }
    if (_wakeLock !== null) {
      try { _wakeLock.release(); } catch (e) { }
    }
    if (_visibilityHandler !== null) {
      document.removeEventListener('visibilitychange', _visibilityHandler);
    }
    _nativeUnsub?.();
    _networkCleanup?.();
    if (!isMobileRuntime()) {
      wsClient.disconnect();
    }
    set({
      _watchId: null,
      _wakeLock: null,
      _visibilityHandler: null,
      _nativeUnsub: null,
      _networkCleanup: null,
    });
  },

  reset: () => {
    void stopNativeBackgroundTracking().catch(() => {});
    get()._haltGps();
    saveTripToStorage(null);
    set({
      currentTrip: null,
      isTracking: false,
      gpsStatus: 'idle',
      gpsError: null,
      gpsData: null,
      pingsCount: 0,
      isWsConnected: false,
      bgServiceActive: false,
      queuedCount: 0,
      lastHeartbeatAtMs: null,
      interruptedTripDetected: false,
    });
  },
}));
