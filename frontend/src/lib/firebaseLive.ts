/**
 * Firebase real-time GPS & trip event layer for the Mobile APK.
 * Uses Cloud Firestore (and optional Realtime Database) to stream bus coordinates
 * and trip lifecycle state directly to Parent & Driver apps without WebSocket drop lag.
 */

import { collection, doc, onSnapshot, serverTimestamp, setDoc } from 'firebase/firestore';
import { onValue, ref, serverTimestamp as rtdbTimestamp, set as rtdbSet } from 'firebase/database';
import { auth, db, rtdb } from '@/lib/firebase';
import type { LocationData } from '@/types';

export interface FirebaseBusPayload {
  bus_id: string;
  trip_id?: string | null;
  driver_id?: string | null;
  driver_user_id?: string | null;
  latitude: number;
  longitude: number;
  speed: number;
  heading: number;
  accuracy: number;
  status: 'in_progress' | 'completed';
  event_type?: 'TRIP_STARTED' | 'TRIP_ENDED' | 'LOCATION_UPDATE';
  message?: string;
  gps_status?: string;
  service_state?: 'active' | 'gps_lost' | 'stopped' | 'permission_denied';
  background_service?: boolean;
  internet_online?: boolean;
  queued_count?: number;
  heartbeat_at_ms?: number;
  updated_at_ms: number;
}

export type BusTrackingHealth = 'live' | 'gps_lost' | 'offline' | 'interrupted' | 'ended';

export interface BusTelemetryStatus {
  busId: string;
  health: BusTrackingHealth;
  lastHeartbeatAtMs: number | null;
  lastGpsAtMs: number | null;
  queuedCount: number;
  internetOnline: boolean;
  backgroundService: boolean;
}

const HEARTBEAT_TIMEOUT_MS = 45_000;
const GPS_STALE_TIMEOUT_MS = 120_000;

export function computeBusTelemetryStatus(
  busId: string,
  raw: Partial<FirebaseBusPayload> | null | undefined,
  nowMs = Date.now()
): BusTelemetryStatus {
  if (!raw || raw.status === 'completed' || raw.service_state === 'stopped' || raw.event_type === 'TRIP_ENDED') {
    return {
      busId,
      health: 'ended',
      lastHeartbeatAtMs: typeof raw?.heartbeat_at_ms === 'number' ? raw.heartbeat_at_ms : null,
      lastGpsAtMs: typeof raw?.updated_at_ms === 'number' ? raw.updated_at_ms : null,
      queuedCount: raw?.queued_count ?? 0,
      internetOnline: raw?.internet_online !== false,
      backgroundService: !!raw?.background_service,
    };
  }

  const lastHb =
    typeof raw.heartbeat_at_ms === 'number'
      ? raw.heartbeat_at_ms
      : typeof raw.updated_at_ms === 'number'
        ? raw.updated_at_ms
        : null;
  const lastGps = typeof raw.updated_at_ms === 'number' ? raw.updated_at_ms : null;

  let health: BusTrackingHealth = 'live';
  if (lastHb !== null && nowMs - lastHb > HEARTBEAT_TIMEOUT_MS) {
    health = raw.internet_online === false && nowMs - lastHb < GPS_STALE_TIMEOUT_MS ? 'offline' : 'interrupted';
  } else if (raw.service_state === 'gps_lost' || raw.gps_status === 'gps_lost') {
    health = 'gps_lost';
  } else if (raw.internet_online === false) {
    health = 'offline';
  } else if (lastGps !== null && nowMs - lastGps > HEARTBEAT_TIMEOUT_MS && lastHb === null) {
    health = 'interrupted';
  }

  return {
    busId,
    health,
    lastHeartbeatAtMs: lastHb,
    lastGpsAtMs: lastGps,
    queuedCount: raw.queued_count ?? 0,
    internetOnline: raw.internet_online !== false,
    backgroundService: !!raw.background_service,
  };
}

const lastFirestorePublishMs: Record<string, number> = {};
const FIRESTORE_THROTTLE_MS = 1800;

export async function publishBusLocationToFirebase(
  busId: string,
  payload: {
    trip_id?: string | null;
    driver_id?: string | null;
    latitude: number;
    longitude: number;
    speed: number;
    heading: number;
    accuracy: number;
  }
): Promise<void> {
  if (!busId || !auth.currentUser) return;

  const now = Date.now();
  const data = {
    bus_id: busId,
    trip_id: payload.trip_id ?? null,
    driver_id: payload.driver_id ?? auth.currentUser.uid,
    latitude: payload.latitude,
    longitude: payload.longitude,
    speed: payload.speed,
    heading: payload.heading,
    accuracy: payload.accuracy,
    status: 'in_progress',
    event_type: 'LOCATION_UPDATE',
    updated_at_ms: now,
  };

  if (rtdb) {
    void rtdbSet(rtdbRef(busId), { ...data, updated_at: rtdbTimestamp() }).catch(() => {});
  }

  // Throttle Firestore writes to protect quota while keeping smooth sub-2s updates
  if (now - (lastFirestorePublishMs[busId] || 0) < FIRESTORE_THROTTLE_MS) {
    return;
  }
  lastFirestorePublishMs[busId] = now;

  try {
    await setDoc(
      doc(db, 'live_buses', busId),
      { ...data, updated_at: serverTimestamp() },
      { merge: true }
    );
  } catch (err) {
    console.warn('Firestore live GPS publish skipped:', err);
  }
}

export async function publishBusTripEventToFirebase(
  busId: string,
  eventType: 'TRIP_STARTED' | 'TRIP_ENDED',
  extra: { trip_id?: string | null; driver_id?: string | null; message?: string } = {}
): Promise<void> {
  if (!busId || !auth.currentUser) return;

  const now = Date.now();
  const data = {
    bus_id: busId,
    trip_id: extra.trip_id ?? null,
    driver_id: extra.driver_id ?? auth.currentUser.uid,
    status: eventType === 'TRIP_STARTED' ? 'in_progress' : 'completed',
    event_type: eventType,
    message: extra.message || '',
    updated_at_ms: now,
  };

  if (rtdb) {
    void rtdbSet(rtdbRef(busId), { ...data, updated_at: rtdbTimestamp() }).catch(() => {});
  }

  try {
    await setDoc(
      doc(db, 'live_buses', busId),
      { ...data, updated_at: serverTimestamp() },
      { merge: true }
    );
  } catch (err) {
    console.warn('Firestore trip event publish skipped:', err);
  }
}

function rtdbRef(busId: string) {
  return ref(rtdb!, `live_buses/${busId}`);
}

export function subscribeBusFromFirebase(
  busId: string,
  handlers: {
    onLocation: (loc: LocationData) => void;
    onTripEvent?: (eventType: 'TRIP_STARTED' | 'TRIP_ENDED', payload: FirebaseBusPayload) => void;
    onStatus?: (status: BusTelemetryStatus) => void;
  }
): () => void {
  if (!busId || !auth.currentUser) {
    return () => {};
  }

  let lastEventMarker = '';
  let latestRaw: Partial<FirebaseBusPayload> | null = null;

  const evaluateStatus = () => {
    if (!latestRaw) return;
    handlers.onStatus?.(computeBusTelemetryStatus(busId, latestRaw));
  };

  const handlePayload = (raw: Partial<FirebaseBusPayload> | null | undefined) => {
    if (!raw) return;
    // Merge newer timestamped packets cleanly so RTDB + Firestore stay consistent
    const incomingTs = Math.max(raw.heartbeat_at_ms ?? 0, raw.updated_at_ms ?? 0);
    const currentTs = Math.max(latestRaw?.heartbeat_at_ms ?? 0, latestRaw?.updated_at_ms ?? 0);
    if (!latestRaw || incomingTs >= currentTs || raw.event_type === 'TRIP_ENDED') {
      latestRaw = { ...latestRaw, ...raw };
    }

    // Only emit trip start/end transition once per event timestamp
    if (raw.event_type === 'TRIP_STARTED' || raw.event_type === 'TRIP_ENDED') {
      const marker = `${raw.event_type}:${raw.trip_id || ''}:${raw.updated_at_ms || ''}`;
      if (marker !== lastEventMarker) {
        lastEventMarker = marker;
        handlers.onTripEvent?.(raw.event_type, raw as FirebaseBusPayload);
      }
    }

    evaluateStatus();

    const status = computeBusTelemetryStatus(busId, latestRaw);
    const hasCoords =
      typeof latestRaw.latitude === 'number' &&
      typeof latestRaw.longitude === 'number' &&
      !(latestRaw.latitude === 0 && latestRaw.longitude === 0);

    // Emit valid GPS coordinates when live; preserve valid timestamp for Last Known Location
    if (
      latestRaw.status === 'in_progress' &&
      hasCoords &&
      typeof latestRaw.updated_at_ms === 'number' &&
      (status.health === 'live' || Date.now() - latestRaw.updated_at_ms < GPS_STALE_TIMEOUT_MS)
    ) {
      handlers.onLocation({
        bus_id: busId,
        driver_id: latestRaw.driver_id || '',
        latitude: latestRaw.latitude!,
        longitude: latestRaw.longitude!,
        speed: status.health === 'live' ? (latestRaw.speed ?? 0) : 0,
        heading: latestRaw.heading ?? 0,
        accuracy: latestRaw.accuracy ?? 0,
        timestamp: new Date(latestRaw.updated_at_ms).toISOString(),
      });
    }
  };

  const unsubscribers: Array<() => void> = [];
  const watchdogId = window.setInterval(evaluateStatus, 5000);

  if (rtdb) {
    try {
      const unsubRtdb = onValue(rtdbRef(busId), (snap) => {
        if (snap.exists()) {
          handlePayload(snap.val() as Partial<FirebaseBusPayload>);
        }
      });
      unsubscribers.push(unsubRtdb);
    } catch {
      // RTDB unavailable
    }
  }

  try {
    const unsubFs = onSnapshot(
      doc(db, 'live_buses', busId),
      (snap) => {
        if (snap.exists()) {
          handlePayload(snap.data() as Partial<FirebaseBusPayload>);
        }
      },
      (err) => {
        console.warn('Firestore bus listener warning:', err.message);
      }
    );
    unsubscribers.push(unsubFs);
  } catch {
    // Firestore unavailable
  }

  return () => {
    window.clearInterval(watchdogId);
    unsubscribers.forEach((fn) => fn());
  };
}

const ACTIVE_STALE_CUTOFF_MS = 12 * 60 * 60 * 1000;

/**
 * Subscribe to all active buses in Firebase Realtime Database for the Admin Fleet Portal.
 */
export function subscribeAllRtdbBuses(
  onUpdate: (
    locations: Record<string, LocationData>,
    telemetry: Record<string, BusTelemetryStatus>,
    endedBusIds?: string[]
  ) => void
): () => void {
  if (!rtdb || !auth.currentUser) {
    return () => {};
  }

  let latestMap: Record<string, Partial<FirebaseBusPayload>> = {};

  const emit = () => {
    const locations: Record<string, LocationData> = {};
    const telemetry: Record<string, BusTelemetryStatus> = {};
    const endedBusIds: string[] = [];
    const now = Date.now();

    for (const [busId, raw] of Object.entries(latestMap)) {
      if (!raw || typeof raw !== 'object') continue;
      const status = computeBusTelemetryStatus(busId, raw, now);
      if (status.health === 'ended') {
        endedBusIds.push(busId);
        continue;
      }
      const ts = Math.max(raw.updated_at_ms ?? 0, raw.heartbeat_at_ms ?? 0);
      if (ts > 0 && now - ts > ACTIVE_STALE_CUTOFF_MS) {
        continue;
      }
      telemetry[busId] = status;

      if (
        typeof raw.latitude === 'number' &&
        typeof raw.longitude === 'number' &&
        !(raw.latitude === 0 && raw.longitude === 0)
      ) {
        locations[busId] = {
          bus_id: busId,
          driver_id: raw.driver_id || raw.driver_user_id || '',
          latitude: raw.latitude,
          longitude: raw.longitude,
          speed: status.health === 'live' ? (raw.speed ?? 0) : 0,
          heading: raw.heading ?? 0,
          accuracy: raw.accuracy ?? 0,
          timestamp: new Date(raw.updated_at_ms || now).toISOString(),
        };
      }
    }
    onUpdate(locations, telemetry, endedBusIds);
  };

  const unsub = onValue(ref(rtdb, 'live_buses'), (snap) => {
    latestMap = snap.exists() ? (snap.val() as Record<string, Partial<FirebaseBusPayload>>) : {};
    emit();
  });
  const watchdogId = window.setInterval(emit, 5000);

  return () => {
    window.clearInterval(watchdogId);
    unsub();
  };
}

/**
 * Subscribe to Firestore `live_buses` collection so trips started in Flutter APK
 * appear in Admin Live Tracking immediately even before RTDB updates arrive.
 */
export function subscribeAllFirestoreBuses(
  onUpdate: (
    locations: Record<string, LocationData>,
    telemetry: Record<string, BusTelemetryStatus>,
    endedBusIds?: string[]
  ) => void
): () => void {
  if (!auth.currentUser) {
    return () => {};
  }

  let latestMap: Record<string, Partial<FirebaseBusPayload>> = {};

  const emit = () => {
    const locations: Record<string, LocationData> = {};
    const telemetry: Record<string, BusTelemetryStatus> = {};
    const endedBusIds: string[] = [];
    const now = Date.now();

    for (const [busId, raw] of Object.entries(latestMap)) {
      if (!raw || typeof raw !== 'object') continue;
      const status = computeBusTelemetryStatus(busId, raw, now);
      if (status.health === 'ended') {
        endedBusIds.push(busId);
        continue;
      }
      const ts = Math.max(raw.updated_at_ms ?? 0, raw.heartbeat_at_ms ?? 0);
      if (ts > 0 && now - ts > ACTIVE_STALE_CUTOFF_MS) {
        continue;
      }
      telemetry[busId] = status;

      if (
        typeof raw.latitude === 'number' &&
        typeof raw.longitude === 'number' &&
        !(raw.latitude === 0 && raw.longitude === 0)
      ) {
        locations[busId] = {
          bus_id: busId,
          driver_id: raw.driver_id || raw.driver_user_id || '',
          latitude: raw.latitude,
          longitude: raw.longitude,
          speed: status.health === 'live' ? (raw.speed ?? 0) : 0,
          heading: raw.heading ?? 0,
          accuracy: raw.accuracy ?? 0,
          timestamp: new Date(raw.updated_at_ms || now).toISOString(),
        };
      }
    }
    onUpdate(locations, telemetry, endedBusIds);
  };

  const unsub = onSnapshot(
    collection(db, 'live_buses'),
    (snap) => {
      const next: Record<string, Partial<FirebaseBusPayload>> = {};
      snap.forEach((docSnap) => {
        const data = docSnap.data() as Partial<FirebaseBusPayload>;
        const busId = data.bus_id || docSnap.id;
        if (busId) next[busId] = data;
      });
      latestMap = next;
      emit();
    },
    (err) => {
      console.warn('Firestore live fleet listener warning:', err.message);
    }
  );
  const watchdogId = window.setInterval(emit, 5000);

  return () => {
    window.clearInterval(watchdogId);
    unsub();
  };
}
