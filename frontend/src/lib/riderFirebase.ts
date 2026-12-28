/**
 * Firebase & backend real-time service layer for the SKH Transit Student & Staff Web App (PWA).
 * Mirrors `flutter_app/lib/core/services/firebase_rider_repository.dart`,
 * `firebase_trip_repository.dart`, `firebase_telemetry_repository.dart`, and
 * `firebase_notification_repository.dart` so Web/iOS PWA stays 100% in sync with the Android APK.
 */

import {
  collection,
  doc,
  getDoc,
  getDocs,
  onSnapshot,
  query,
  setDoc,
  where,
  writeBatch,
} from 'firebase/firestore';
import { onValue, ref } from 'firebase/database';
import { auth, db, rtdb } from '@/lib/firebase';
import api from '@/lib/api';
import type { User } from '@/types';

export type TripDirection = 'HOME_TO_COLLEGE' | 'COLLEGE_TO_HOME';

export type StopStatus =
  | 'UPCOMING'
  | 'ARRIVING'
  | 'AT_STOP'
  | 'COVERED'
  | 'MISSED'
  | 'DESTINATION';

export type TelemetryHealth = 'live' | 'offline' | 'interrupted' | 'gps_lost' | 'ended';

export interface BusStopItem {
  stopId: string;
  name: string;
  latitude: number;
  longitude: number;
  sequenceOrder: number;
  landmark?: string | null;
}

export interface RouteSummary {
  id: string;
  name: string;
  version: number;
  stops: BusStopItem[];
  routeNumber?: string | null;
  isActive: boolean;
}

export interface CampusBusOverview {
  busId: string;
  busNumber: string;
  schoolId?: string | null;
  registrationNumber?: string | null;
  status?: string | null;
  assignedRouteId?: string | null;
  assignedRouteName?: string | null;
  routeVersion: number;
  routeGeometry?: string | null;
  driverName?: string | null;
  stops: BusStopItem[];
}

export interface RiderProfile {
  userId: string;
  role: string;
  fullName: string;
  schoolId?: string | null;
  assignedBusId?: string | null;
  assignedBusNumber?: string | null;
  assignedRouteId?: string | null;
  assignedRouteName?: string | null;
  pickupStopId?: string | null;
  pickupStopName?: string | null;
  dropStopId?: string | null;
  dropStopName?: string | null;
  departmentOrClass?: string | null;
  schoolName?: string | null;
  schoolLatitude?: number | null;
  schoolLongitude?: number | null;
}

export interface ActiveTripSummary {
  tripId: string;
  busId: string;
  busNumber: string;
  routeId: string;
  routeName: string;
  direction: TripDirection;
  health: TelemetryHealth;
  routeVersion: number;
  schoolId?: string | null;
  driverId?: string | null;
  driverUserId?: string | null;
  encodedPolyline?: string | null;
  startedAt?: Date | null;
  currentStopName?: string | null;
  upcomingStopName?: string | null;
  driverName?: string | null;
  speedKmh: number;
  initialLatitude?: number | null;
  initialLongitude?: number | null;
}

export interface StopProgressItem {
  stop: BusStopItem;
  travelSequence: number;
  status: StopStatus;
  actualArrivalAt?: Date | null;
  actualDepartureAt?: Date | null;
  isAssignedStop?: boolean;
}

export interface BusTelemetrySnapshot {
  busId: string;
  latitude: number;
  longitude: number;
  speedKmh: number;
  heading: number;
  accuracyMeters: number;
  health: TelemetryHealth;
  recordedAt: Date | null;
  queuedCount: number;
  internetOnline: boolean;
}

export interface RiderNotificationItem {
  id: string;
  userId: string;
  title: string;
  message: string;
  type: string;
  isRead: boolean;
  tripId?: string | null;
  busId?: string | null;
  createdAt: Date;
}

export interface StopRailVisualState {
  topLineActive: boolean;
  bottomLineActive: boolean;
  busAtNode: boolean;
  busOnIncomingSegment: boolean;
}

const CLIENT_HEARTBEAT_TIMEOUT_MS = 45_000;
const CLIENT_GPS_STALE_TIMEOUT_MS = 120_000;
const ACTIVE_STALE_CUTOFF_MS = 12 * 60 * 60 * 1000;
const osrmGeometryCache = new Map<string, [number, number][]>();

export function parseDirection(raw?: string | null): TripDirection {
  const norm = (raw || '').trim().toUpperCase();
  if (norm === 'COLLEGE_TO_HOME' || norm === 'DROP' || norm === 'DROPOFF') {
    return 'COLLEGE_TO_HOME';
  }
  return 'HOME_TO_COLLEGE';
}

export function formatDirectionLabel(dir: TripDirection): string {
  return dir === 'COLLEGE_TO_HOME' ? 'College to Home' : 'Home to College';
}

export function orderedStopsForDirection(
  stops: BusStopItem[],
  direction: TripDirection,
): BusStopItem[] {
  const sorted = [...stops].sort((a, b) => a.sequenceOrder - b.sequenceOrder);
  return direction === 'COLLEGE_TO_HOME' ? sorted.reverse() : sorted;
}

export function isCollegeStopName(name?: string | null): boolean {
  const lower = (name || '').trim().toLowerCase();
  if (!lower) return false;
  return (
    lower.includes('college') ||
    lower.includes('sapkal') ||
    lower.includes('campus') ||
    lower.includes('skh')
  );
}

export function buildInitialTimeline(
  canonicalStops: BusStopItem[],
  direction: TripDirection,
  assignedStopId?: string | null,
): StopProgressItem[] {
  const ordered = orderedStopsForDirection(canonicalStops, direction);
  return ordered.map((stop, idx) => {
    const isLast = idx === ordered.length - 1;
    return {
      stop,
      travelSequence: idx + 1,
      status: isLast ? 'DESTINATION' : idx === 0 ? 'ARRIVING' : 'UPCOMING',
      isAssignedStop: Boolean(assignedStopId && stop.stopId === assignedStopId),
    };
  });
}

export function computeStopRailStates(
  timeline: StopProgressItem[],
  isLiveTrip: boolean,
): StopRailVisualState[] {
  if (!isLiveTrip || timeline.length === 0) {
    return timeline.map(() => ({
      topLineActive: false,
      bottomLineActive: false,
      busAtNode: false,
      busOnIncomingSegment: false,
    }));
  }

  const n = timeline.length;
  const atStopIdx = timeline.findIndex((e) => e.status === 'AT_STOP');
  let lastPassedIdx = -1;
  for (let i = n - 1; i >= 0; i--) {
    if (timeline[i].status === 'COVERED' || timeline[i].status === 'MISSED') {
      lastPassedIdx = i;
      break;
    }
  }
  const arrivingIdx = timeline.findIndex((e) => e.status === 'ARRIVING');

  let busNodeIdx: number | null = null;
  let busIncomingIdx: number | null = null;
  let progressedStopBoundary = -1;

  if (atStopIdx >= 0) {
    busNodeIdx = atStopIdx;
    progressedStopBoundary = atStopIdx;
  } else if (lastPassedIdx >= n - 1) {
    busNodeIdx = n - 1;
    progressedStopBoundary = n - 1;
  } else if (lastPassedIdx >= 0) {
    const rawTarget = arrivingIdx > lastPassedIdx ? arrivingIdx : lastPassedIdx + 1;
    busIncomingIdx = Math.max(1, Math.min(n - 1, rawTarget));
    progressedStopBoundary = lastPassedIdx;
  } else if (arrivingIdx > 0) {
    busIncomingIdx = arrivingIdx;
    progressedStopBoundary = 0;
  } else {
    busNodeIdx = 0;
    progressedStopBoundary = 0;
  }

  return timeline.map((_, i) => ({
    topLineActive:
      i > 0 &&
      (i <= progressedStopBoundary || (busIncomingIdx !== null && i <= busIncomingIdx)),
    bottomLineActive:
      i < n - 1 &&
      (i < progressedStopBoundary || (busIncomingIdx !== null && i < busIncomingIdx)),
    busAtNode: busNodeIdx === i,
    busOnIncomingSegment: busIncomingIdx === i,
  }));
}

export function decodePolyline(encoded?: string | null): [number, number][] {
  if (!encoded) return [];
  const coords: [number, number][] = [];
  let index = 0;
  let lat = 0;
  let lng = 0;

  while (index < encoded.length) {
    let shift = 0;
    let result = 0;
    let byte = 0;
    do {
      if (index >= encoded.length) return coords;
      byte = encoded.charCodeAt(index++) - 63;
      result |= (byte & 0x1f) << shift;
      shift += 5;
    } while (byte >= 0x20);
    const dLat = (result & 1) !== 0 ? ~(result >> 1) : result >> 1;
    lat += dLat;

    shift = 0;
    result = 0;
    do {
      if (index >= encoded.length) return coords;
      byte = encoded.charCodeAt(index++) - 63;
      result |= (byte & 0x1f) << shift;
      shift += 5;
    } while (byte >= 0x20);
    const dLng = (result & 1) !== 0 ? ~(result >> 1) : result >> 1;
    lng += dLng;

    coords.push([lat / 1e5, lng / 1e5]);
  }
  return coords;
}

export function computeStopsSignature(route: RouteSummary, direction: TripDirection): string {
  const ordered = orderedStopsForDirection(route.stops, direction);
  return `${route.id}:${route.version}:${direction}:${ordered
    .map((s) => `${s.stopId}@${s.latitude.toFixed(5)},${s.longitude.toFixed(5)}`)
    .join('|')}`;
}

export async function fetchDirectionalGeometry(
  route: RouteSummary,
  direction: TripDirection,
  forceReload = false,
): Promise<[number, number][]> {
  const ordered = orderedStopsForDirection(route.stops, direction).filter(
    (s) => Number.isFinite(s.latitude) && Number.isFinite(s.longitude) && !(s.latitude === 0 && s.longitude === 0),
  );
  if (ordered.length < 2) {
    return ordered.map((s) => [s.latitude, s.longitude]);
  }

  const sig = computeStopsSignature(route, direction);
  if (!forceReload && osrmGeometryCache.has(sig)) {
    return osrmGeometryCache.get(sig)!;
  }

  const fallback: [number, number][] = ordered.map((s) => [s.latitude, s.longitude]);

  try {
    const coordsParam = ordered.map((s) => `${s.longitude},${s.latitude}`).join(';');
    const controller = new AbortController();
    const timer = window.setTimeout(() => controller.abort(), 5000);
    const res = await fetch(
      `https://router.project-osrm.org/route/v1/driving/${coordsParam}?overview=full&geometries=polyline`,
      { signal: controller.signal },
    );
    window.clearTimeout(timer);
    if (res.ok) {
      const json = await res.json();
      const geom = json?.routes?.[0]?.geometry;
      const decoded = decodePolyline(typeof geom === 'string' ? geom : null);
      if (decoded.length >= 2) {
        osrmGeometryCache.set(sig, decoded);
        return decoded;
      }
    }
  } catch {
    // Graceful stop-to-stop polyline fallback when OSRM is unreachable
  }

  osrmGeometryCache.set(sig, fallback);
  return fallback;
}

function parseStops(rawStops: unknown): BusStopItem[] {
  if (!Array.isArray(rawStops)) return [];
  return rawStops
    .filter((item): item is Record<string, any> => Boolean(item && typeof item === 'object'))
    .map((m) => ({
      stopId: String(m.stop_id || m.id || ''),
      name: String(m.name || 'Stop'),
      latitude: Number(m.latitude) || 0,
      longitude: Number(m.longitude) || 0,
      sequenceOrder: Number(m.sequence_order) || 0,
      landmark: typeof m.landmark === 'string' ? m.landmark : null,
    }))
    .sort((a, b) => a.sequenceOrder - b.sequenceOrder);
}

export function parseRouteSummary(routeId: string, data: Record<string, any>): RouteSummary {
  return {
    id: String(data.id || routeId),
    name: String(data.name || 'Route'),
    version: Number(data.version) || 1,
    stops: parseStops(data.stops),
    routeNumber: typeof data.route_number === 'string' ? data.route_number : null,
    isActive: data.is_active !== false,
  };
}

export function parseCampusBus(map: Record<string, any>): CampusBusOverview {
  return {
    busId: String(map.bus_id || map.id || ''),
    busNumber: String(map.bus_number || 'Bus'),
    schoolId: typeof map.school_id === 'string' ? map.school_id : null,
    registrationNumber: typeof map.registration_number === 'string' ? map.registration_number : null,
    status: typeof map.status === 'string' ? map.status : null,
    assignedRouteId: typeof map.assigned_route_id === 'string' ? map.assigned_route_id : null,
    assignedRouteName: typeof map.assigned_route_name === 'string' ? map.assigned_route_name : null,
    routeVersion: Number(map.route_version) || 1,
    routeGeometry: typeof map.route_geometry === 'string' ? map.route_geometry : null,
    driverName: typeof map.driver_name === 'string' ? map.driver_name : null,
    stops: parseStops(map.stops),
  };
}

function parseRiderView(user: User, data: Record<string, any>): RiderProfile {
  const className = typeof data.class_name === 'string' ? data.class_name : null;
  const section = typeof data.section === 'string' ? data.section : null;
  const department = typeof data.department === 'string' ? data.department : null;
  const label =
    department ||
    (className ? (section ? `${className}-${section}` : className) : null);

  return {
    userId: user.id,
    role: user.role,
    fullName: String(data.full_name || user.full_name || 'User'),
    schoolId: (data.school_id as string) || user.school_id || null,
    assignedBusId: typeof data.assigned_bus_id === 'string' ? data.assigned_bus_id : null,
    assignedBusNumber: typeof data.assigned_bus_number === 'string' ? data.assigned_bus_number : null,
    assignedRouteId: typeof data.assigned_route_id === 'string' ? data.assigned_route_id : null,
    assignedRouteName: typeof data.assigned_route_name === 'string' ? data.assigned_route_name : null,
    pickupStopId: typeof data.pickup_stop_id === 'string' ? data.pickup_stop_id : null,
    pickupStopName: typeof data.pickup_stop_name === 'string' ? data.pickup_stop_name : null,
    dropStopId: typeof data.drop_stop_id === 'string' ? data.drop_stop_id : null,
    dropStopName: typeof data.drop_stop_name === 'string' ? data.drop_stop_name : null,
    departmentOrClass: label,
  };
}

export async function fetchRiderProfile(user: User): Promise<RiderProfile> {
  let profile: RiderProfile | null = null;

  try {
    const snap = await getDoc(doc(db, 'rider_views', user.id));
    if (snap.exists() && snap.data()) {
      profile = parseRiderView(user, snap.data());
    }
  } catch {
    // Fallback below
  }

  if (!profile) {
    try {
      const parentSnap = await getDoc(doc(db, 'parent_views', user.id));
      if (parentSnap.exists() && parentSnap.data()) {
        const children = parentSnap.data().children;
        if (Array.isArray(children) && children.length > 0 && typeof children[0] === 'object') {
          const first = children[0] as Record<string, any>;
          profile = {
            userId: user.id,
            role: user.role,
            fullName: String(first.student_name || user.full_name || 'User'),
            schoolId: user.school_id,
            assignedBusId: first.bus_id ?? null,
            assignedBusNumber: first.bus_number ?? null,
            assignedRouteId: first.route_id ?? null,
            assignedRouteName: first.route_name ?? null,
            pickupStopId: first.pickup_stop_id ?? null,
            pickupStopName: first.pickup_stop_name ?? null,
            dropStopId: first.drop_stop_id ?? null,
            dropStopName: first.drop_stop_name ?? null,
          };
        }
      }
    } catch {
      // Fallback below
    }
  }

  if (!profile) {
    profile = {
      userId: user.id,
      role: user.role,
      fullName: user.full_name,
      schoolId: user.school_id,
    };
  }

  const schoolId = (profile.schoolId || '').trim();
  if (schoolId) {
    try {
      const schoolSnap = await getDoc(doc(db, 'schools', schoolId));
      const schoolData = schoolSnap.data();
      if (schoolData) {
        const lat = Number(schoolData.latitude);
        const lng = Number(schoolData.longitude);
        if (typeof schoolData.name === 'string' && schoolData.name.trim()) {
          profile.schoolName = schoolData.name.trim();
        }
        if (Number.isFinite(lat) && Number.isFinite(lng) && !(lat === 0 && lng === 0)) {
          profile.schoolLatitude = lat;
          profile.schoolLongitude = lng;
        }
      }
    } catch {
      // Optional school metadata
    }
  }

  return profile;
}

export async function fetchRouteById(routeId: string): Promise<RouteSummary | null> {
  if (!routeId) return null;
  try {
    const snap = await getDoc(doc(db, 'routes', routeId));
    if (snap.exists() && snap.data()) {
      return parseRouteSummary(routeId, snap.data());
    }
  } catch {
    // Fallback below
  }

  try {
    const overview = await refreshCampusDirectoryFromBackend('');
    const found = overview?.routes.find((r) => r.id === routeId);
    if (found) return found;
  } catch {
    // Ignore
  }
  return null;
}

export async function fetchCampusOverview(schoolId: string): Promise<CampusBusOverview[]> {
  if (schoolId) {
    try {
      const snap = await getDocs(query(collection(db, 'buses'), where('school_id', '==', schoolId)));
      const list = snap.docs
        .map((d) => parseCampusBus({ ...d.data(), bus_id: d.data().id || d.id }))
        .filter((b) => Boolean(b.busId))
        .sort((a, b) => a.busNumber.localeCompare(b.busNumber));
      return list;
    } catch {
      // Fallback below
    }
  }
  const backend = await refreshCampusDirectoryFromBackend(schoolId);
  return backend?.buses ?? [];
}

export async function fetchCampusRoutes(schoolId: string): Promise<RouteSummary[]> {
  if (schoolId) {
    try {
      const snap = await getDocs(query(collection(db, 'routes'), where('school_id', '==', schoolId)));
      const list = snap.docs
        .map((d) => parseRouteSummary(String(d.data().id || d.id), d.data()))
        .filter((r) => Boolean(r.id) && r.isActive)
        .sort((a, b) => a.name.toLowerCase().localeCompare(b.name.toLowerCase()));
      if (list.length > 0) return list;
    } catch {
      // Fallback below
    }
  }
  const backend = await refreshCampusDirectoryFromBackend(schoolId);
  return backend?.routes ?? [];
}

export function watchCampusBuses(
  schoolId: string,
  onUpdate: (buses: CampusBusOverview[]) => void,
): () => void {
  if (!schoolId) return () => {};
  try {
    return onSnapshot(
      query(collection(db, 'buses'), where('school_id', '==', schoolId)),
      (snap) => {
        const items = snap.docs
          .map((d) => parseCampusBus({ ...d.data(), bus_id: d.data().id || d.id }))
          .filter((b) => Boolean(b.busId))
          .sort((a, b) => a.busNumber.localeCompare(b.busNumber));
        onUpdate(items);
      },
      () => {},
    );
  } catch {
    return () => {};
  }
}

export function watchCampusRoutes(
  schoolId: string,
  onUpdate: (routes: RouteSummary[]) => void,
): () => void {
  if (!schoolId) return () => {};
  try {
    return onSnapshot(
      query(collection(db, 'routes'), where('school_id', '==', schoolId)),
      (snap) => {
        const items = snap.docs
          .map((d) => parseRouteSummary(String(d.data().id || d.id), d.data()))
          .filter((r) => Boolean(r.id) && r.isActive)
          .sort((a, b) => a.name.toLowerCase().localeCompare(b.name.toLowerCase()));
        onUpdate(items);
      },
      () => {},
    );
  } catch {
    return () => {};
  }
}

export async function refreshCampusDirectoryFromBackend(
  schoolId: string,
): Promise<{ buses: CampusBusOverview[]; routes: RouteSummary[] } | null> {
  try {
    const token = await resolveBackendOrFirebaseToken();
    if (!token) return null;
    const url = schoolId
      ? `/routes/campus-overview?school_id=${encodeURIComponent(schoolId)}`
      : '/routes/campus-overview';
    const res = await api.get(url, {
      headers: { Authorization: `Bearer ${token}` },
      timeout: 10_000,
    });
    const rawBuses = Array.isArray(res.data?.buses) ? res.data.buses : [];
    const rawRoutes = Array.isArray(res.data?.routes) ? res.data.routes : [];
    const buses = rawBuses
      .map((m: Record<string, any>) => parseCampusBus(m))
      .filter((b: CampusBusOverview) => Boolean(b.busId))
      .sort((a: CampusBusOverview, b: CampusBusOverview) => a.busNumber.localeCompare(b.busNumber));
    const routes = rawRoutes
      .map((m: Record<string, any>) => parseRouteSummary(String(m.id || ''), m))
      .filter((r: RouteSummary) => Boolean(r.id) && r.isActive)
      .sort((a: RouteSummary, b: RouteSummary) =>
        a.name.toLowerCase().localeCompare(b.name.toLowerCase()),
      );
    return { buses, routes };
  } catch {
    return null;
  }
}

function parseDate(raw: unknown): Date | null {
  if (typeof raw !== 'string' || !raw.trim()) return null;
  const d = new Date(raw);
  return Number.isNaN(d.getTime()) ? null : d;
}

export function docToActiveTrip(docId: string, data: Record<string, any>): ActiveTripSummary | null {
  if (data.status !== 'in_progress') return null;
  if (typeof data.ended_at === 'string' && data.ended_at.trim()) return null;

  const startedAt = parseDate(data.started_at);
  const nowMs = Date.now();
  const updatedMs = typeof data.updated_at_ms === 'number' ? data.updated_at_ms : null;
  const touchMs = updatedMs ?? startedAt?.getTime() ?? null;
  if (touchMs && nowMs - touchMs >= ACTIVE_STALE_CUTOFF_MS) return null;

  const busId = String(data.bus_id || '').trim();
  const tripId = String(data.id || docId).trim();
  if (!busId || !tripId) return null;

  return {
    tripId,
    busId,
    busNumber: String(data.bus_number || 'Bus'),
    routeId: String(data.route_id || ''),
    routeName: String(data.route_name || 'Assigned Route'),
    direction: parseDirection(data.direction || data.trip_type),
    health: 'live',
    routeVersion: Number(data.route_version) || 1,
    schoolId: typeof data.school_id === 'string' ? data.school_id : null,
    driverId: typeof data.driver_id === 'string' ? data.driver_id : null,
    driverUserId: typeof data.driver_user_id === 'string' ? data.driver_user_id : null,
    encodedPolyline: typeof data.encoded_polyline === 'string' ? data.encoded_polyline : null,
    startedAt,
    currentStopName: typeof data.current_stop_name === 'string' ? data.current_stop_name : null,
    upcomingStopName: typeof data.upcoming_stop_name === 'string' ? data.upcoming_stop_name : null,
    driverName: typeof data.driver_name === 'string' ? data.driver_name : null,
    speedKmh: Number(data.speed_kmh) || 0,
    initialLatitude: typeof data.initial_latitude === 'number' ? data.initial_latitude : null,
    initialLongitude: typeof data.initial_longitude === 'number' ? data.initial_longitude : null,
  };
}

export function liveBusDocToActiveTrip(
  docId: string,
  data: Record<string, any>,
): ActiveTripSummary | null {
  const statusVal = String(data.status || '').toLowerCase();
  const svcVal = String(data.service_state || '').toLowerCase();
  const eventVal = String(data.event_type || '').toUpperCase();
  if (statusVal === 'completed' || svcVal === 'stopped' || eventVal === 'TRIP_ENDED') {
    return null;
  }
  if (statusVal !== 'in_progress' && svcVal !== 'active') return null;

  const updMs =
    (typeof data.updated_at_ms === 'number' ? data.updated_at_ms : null) ??
    (typeof data.heartbeat_at_ms === 'number' ? data.heartbeat_at_ms : null);
  const nowMs = Date.now();
  if (updMs && updMs > 0 && nowMs - updMs >= ACTIVE_STALE_CUTOFF_MS) {
    return null;
  }

  const busId = String(data.bus_id || docId).trim();
  if (!busId) return null;
  const tripId = String(data.trip_id || busId).trim();
  const lat = typeof data.latitude === 'number' ? data.latitude : null;
  const lng = typeof data.longitude === 'number' ? data.longitude : null;
  const validCoords =
    lat !== null && lng !== null && Number.isFinite(lat) && Number.isFinite(lng) && !(lat === 0 && lng === 0);

  return {
    tripId,
    busId,
    busNumber: String(data.bus_number || 'Bus'),
    routeId: String(data.route_id || ''),
    routeName: String(data.route_name || 'Assigned Route'),
    direction: parseDirection(data.direction || data.trip_type),
    health: 'live',
    routeVersion: Number(data.route_version) || 1,
    schoolId: typeof data.school_id === 'string' ? data.school_id : null,
    driverId: typeof data.driver_id === 'string' ? data.driver_id : null,
    driverUserId: typeof data.driver_user_id === 'string' ? data.driver_user_id : null,
    startedAt: updMs ? new Date(updMs) : null,
    currentStopName: typeof data.current_stop_name === 'string' ? data.current_stop_name : null,
    upcomingStopName: typeof data.upcoming_stop_name === 'string' ? data.upcoming_stop_name : null,
    speedKmh: Number(data.speed) || 0,
    initialLatitude: validCoords ? lat : null,
    initialLongitude: validCoords ? lng : null,
  };
}

export function watchSchoolActiveTrips(
  schoolId: string,
  onUpdate: (trips: ActiveTripSummary[]) => void,
): () => void {
  if (!schoolId) return () => {};
  const tripsByBus = new Map<string, ActiveTripSummary>();
  const liveByBus = new Map<string, ActiveTripSummary>();
  const endedTrips = new Set<string>();
  const endedTsByBus = new Map<string, number>();
  const liveTsByBus = new Map<string, number>();

  const emitMerged = () => {
    const byBus = new Map<string, ActiveTripSummary>();
    for (const [busId, trip] of tripsByBus.entries()) {
      const endedTs = endedTsByBus.get(busId) ?? 0;
      const tripMs = trip.startedAt?.getTime() ?? 0;
      if (endedTs > 0 && endedTs >= tripMs && !liveByBus.has(busId)) {
        continue;
      }
      byBus.set(busId, trip);
    }
    for (const [busId, live] of liveByBus.entries()) {
      if (endedTrips.has(live.tripId)) continue;
      if (!byBus.has(busId)) {
        byBus.set(busId, live);
      }
    }
    const merged = Array.from(byBus.values()).sort(
      (a, b) => (b.startedAt?.getTime() ?? 0) - (a.startedAt?.getTime() ?? 0),
    );
    onUpdate(merged);
  };

  let unsubTrips: (() => void) | null = null;
  let unsubLive: (() => void) | null = null;

  try {
    unsubTrips = onSnapshot(
      query(collection(db, 'trips'), where('school_id', '==', schoolId)),
      (snap) => {
        tripsByBus.clear();
        endedTrips.clear();
        snap.docs.forEach((d) => {
          const data = d.data();
          if (data.status === 'completed' || (typeof data.ended_at === 'string' && data.ended_at)) {
            endedTrips.add(String(data.id || d.id));
            return;
          }
          const trip = docToActiveTrip(d.id, data);
          if (trip && !tripsByBus.has(trip.busId)) {
            tripsByBus.set(trip.busId, trip);
          }
        });
        emitMerged();
      },
      () => {},
    );
  } catch {
    // Continue with live_buses stream
  }

  try {
    unsubLive = onSnapshot(
      query(collection(db, 'live_buses'), where('school_id', '==', schoolId)),
      (snap) => {
        liveByBus.clear();
        endedTsByBus.clear();
        liveTsByBus.clear();
        snap.docs.forEach((d) => {
          const raw = d.data();
          const busId = String(raw.bus_id || d.id).trim();
          if (!busId) return;
          const st = String(raw.status || '').toLowerCase();
          const svc = String(raw.service_state || '').toLowerCase();
          const ev = String(raw.event_type || '').toUpperCase();
          const updMs = Number(raw.updated_at_ms || raw.heartbeat_at_ms || 0);
          if (st === 'completed' || svc === 'stopped' || ev === 'TRIP_ENDED') {
            if (updMs > (endedTsByBus.get(busId) ?? 0)) {
              endedTsByBus.set(busId, updMs);
            }
            return;
          }
          const live = liveBusDocToActiveTrip(d.id, raw);
          if (live && updMs >= (liveTsByBus.get(busId) ?? 0)) {
            liveTsByBus.set(busId, updMs);
            liveByBus.set(busId, live);
          }
        });
        emitMerged();
      },
      () => {},
    );
  } catch {
    // Continue
  }

  return () => {
    unsubTrips?.();
    unsubLive?.();
  };
}

export async function fetchSchoolActiveTripsFromBackend(
  schoolId: string,
): Promise<ActiveTripSummary[] | null> {
  try {
    const token = await resolveBackendOrFirebaseToken();
    if (!token) return null;
    const res = await api.get('/tracking/trips/active', {
      headers: { Authorization: `Bearer ${token}` },
      timeout: 10_000,
    });
    if (!Array.isArray(res.data)) return [];
    const nowMs = Date.now();
    return res.data
      .filter((item: Record<string, any>) => {
        const sid = item.school_id as string | undefined;
        if (schoolId && sid && sid !== schoolId) return false;
        const started = parseDate(item.started_at);
        if (started && nowMs - started.getTime() >= ACTIVE_STALE_CUTOFF_MS) return false;
        return Boolean(item.id && item.bus_id);
      })
      .map((item: Record<string, any>) => ({
        tripId: String(item.id),
        busId: String(item.bus_id),
        busNumber: String(item.bus_number || 'Bus'),
        routeId: String(item.route_id || ''),
        routeName: String(item.route_name || 'Assigned Route'),
        direction: parseDirection(item.direction || item.trip_type),
        health: 'live' as TelemetryHealth,
        routeVersion: 1,
        schoolId: item.school_id ?? schoolId,
        driverId: item.driver_id ?? null,
        driverUserId: item.driver_user_id ?? null,
        startedAt: parseDate(item.started_at),
        upcomingStopName: item.upcoming_stop_name ?? null,
        speedKmh: Number(item.speed_kmh) || 0,
        initialLatitude: typeof item.latitude === 'number' ? item.latitude : null,
        initialLongitude: typeof item.longitude === 'number' ? item.longitude : null,
      }));
  } catch {
    return null;
  }
}

function parseStopStatus(raw?: string | null): StopStatus {
  switch ((raw || '').trim().toUpperCase()) {
    case 'ARRIVING':
      return 'ARRIVING';
    case 'AT_STOP':
      return 'AT_STOP';
    case 'COVERED':
      return 'COVERED';
    case 'MISSED':
      return 'MISSED';
    case 'DESTINATION':
      return 'DESTINATION';
    default:
      return 'UPCOMING';
  }
}

export function watchTripStopTimeline(
  tripId: string,
  onUpdate: (items: StopProgressItem[]) => void,
): () => void {
  if (!tripId) return () => {};
  try {
    return onSnapshot(
      doc(db, 'trips', tripId),
      (snap) => {
        const rawList = snap.data()?.stop_timeline;
        if (!Array.isArray(rawList)) {
          onUpdate([]);
          return;
        }
        const items: StopProgressItem[] = rawList
          .filter((m): m is Record<string, any> => Boolean(m && typeof m === 'object'))
          .map((d) => ({
            stop: {
              stopId: String(d.stop_id || ''),
              name: String(d.stop_name || 'Stop'),
              latitude: Number(d.latitude) || 0,
              longitude: Number(d.longitude) || 0,
              sequenceOrder: Number(d.sequence_order) || 0,
            },
            travelSequence: Number(d.travel_sequence) || 0,
            status: parseStopStatus(d.status),
            actualArrivalAt: parseDate(d.actual_arrival_at),
            actualDepartureAt: parseDate(d.actual_departure_at),
          }))
          .sort((a, b) => a.travelSequence - b.travelSequence);
        onUpdate(items);
      },
      () => {},
    );
  } catch {
    return () => {};
  }
}

export function parseTelemetrySnapshot(
  busId: string,
  raw: Record<string, any>,
): BusTelemetrySnapshot {
  const nowMs = Date.now();
  const status = typeof raw.status === 'string' ? raw.status : undefined;
  const eventType = typeof raw.event_type === 'string' ? raw.event_type : undefined;
  const serviceState = typeof raw.service_state === 'string' ? raw.service_state : undefined;
  const gpsStatus = typeof raw.gps_status === 'string' ? raw.gps_status : undefined;
  const internetOnline = raw.internet_online !== false;

  const lat = Number(raw.latitude) || 0;
  const lng = Number(raw.longitude) || 0;
  const speedKmh = Number(raw.speed_kmh ?? raw.speed ?? 0) || 0;
  const heading = Number(raw.heading) || 0;
  const accuracyMeters = Number(raw.accuracy) || 0;
  const queuedCount = Number(raw.queued_count) || 0;

  const updatedAtMs = typeof raw.updated_at_ms === 'number' ? raw.updated_at_ms : null;
  const heartbeatAtMs =
    (typeof raw.heartbeat_at_ms === 'number' ? raw.heartbeat_at_ms : null) ?? updatedAtMs;
  const recordedAt = updatedAtMs ? new Date(updatedAtMs) : null;

  let health: TelemetryHealth;
  if (status === 'completed' || serviceState === 'stopped' || eventType === 'TRIP_ENDED') {
    health = 'ended';
  } else if (heartbeatAtMs !== null && nowMs - heartbeatAtMs > CLIENT_HEARTBEAT_TIMEOUT_MS) {
    health =
      !internetOnline && nowMs - heartbeatAtMs < CLIENT_GPS_STALE_TIMEOUT_MS
        ? 'offline'
        : 'interrupted';
  } else if (
    serviceState === 'gps_lost' ||
    gpsStatus === 'gps_lost' ||
    serviceState === 'gps_disabled' ||
    gpsStatus === 'gps_disabled' ||
    serviceState === 'permission_denied' ||
    gpsStatus === 'permission_denied' ||
    raw.location_enabled === false
  ) {
    health = 'gps_lost';
  } else if (lat === 0 && lng === 0) {
    health = 'gps_lost';
  } else {
    health = 'live';
  }

  return {
    busId,
    latitude: lat,
    longitude: lng,
    speedKmh: health === 'live' ? speedKmh : 0,
    heading,
    accuracyMeters,
    health,
    recordedAt,
    queuedCount,
    internetOnline,
  };
}

export function watchBusTelemetry(
  busId: string,
  onUpdate: (snapshot: BusTelemetrySnapshot) => void,
): () => void {
  if (!busId) return () => {};
  let latestMerged: Record<string, any> | null = null;
  let lastMarkerTs = 0;

  const handleIncoming = (raw: Record<string, any> | null | undefined) => {
    if (!raw || typeof raw !== 'object') return;
    const hbMs = Number(raw.heartbeat_at_ms) || 0;
    const updMs = Number(raw.updated_at_ms) || 0;
    const incomingTs = Math.max(hbMs, updMs);
    const incomingTripId = String(raw.trip_id || '').trim();
    const currentTripId = String(latestMerged?.trip_id || '').trim();
    const isEnded =
      raw.status === 'completed' ||
      raw.event_type === 'TRIP_ENDED' ||
      raw.service_state === 'stopped';
    const isNewTrip = Boolean(incomingTripId && currentTripId && incomingTripId !== currentTripId);

    if (latestMerged && incomingTs > 0 && lastMarkerTs > 0 && incomingTs < lastMarkerTs) {
      if (!isEnded || isNewTrip || (currentTripId && incomingTripId !== currentTripId)) {
        return;
      }
    }

    if (!latestMerged || incomingTs >= lastMarkerTs || isEnded) {
      latestMerged = isNewTrip && !isEnded ? { ...raw } : { ...(latestMerged || {}), ...raw };
      if (incomingTs > lastMarkerTs) {
        lastMarkerTs = incomingTs;
      }
      onUpdate(parseTelemetrySnapshot(busId, latestMerged));
    }
  };

  let unsubRtdb: (() => void) | null = null;
  let unsubFs: (() => void) | null = null;

  if (rtdb) {
    try {
      unsubRtdb = onValue(
        ref(rtdb, `live_buses/${busId}`),
        (snap) => {
          if (snap.exists()) {
            handleIncoming(snap.val() as Record<string, any>);
          }
        },
        () => {},
      );
    } catch {
      // Continue with Firestore stream
    }
  }

  try {
    unsubFs = onSnapshot(
      doc(db, 'live_buses', busId),
      (snap) => {
        if (snap.exists() && snap.data()) {
          handleIncoming(snap.data());
        }
      },
      () => {},
    );
  } catch {
    // Continue
  }

  return () => {
    unsubRtdb?.();
    unsubFs?.();
  };
}

function parseNotificationDoc(id: string, data: Record<string, any>): RiderNotificationItem {
  const createdMs = typeof data.created_at_ms === 'number' ? data.created_at_ms : null;
  const createdIso = parseDate(data.created_at);
  return {
    id: String(data.id || id),
    userId: String(data.user_id || ''),
    title: String(data.title || 'Bus Update'),
    message: String(data.message || ''),
    type: String(data.type || 'general'),
    isRead: data.is_read === true,
    tripId: typeof data.trip_id === 'string' ? data.trip_id : null,
    busId: typeof data.bus_id === 'string' ? data.bus_id : null,
    createdAt: createdMs ? new Date(createdMs) : createdIso ?? new Date(),
  };
}

export async function fetchNotificationsFromBackend(): Promise<RiderNotificationItem[]> {
  try {
    const token = await resolveBackendOrFirebaseToken();
    if (!token) return [];
    const res = await api.get('/notifications?limit=50', {
      headers: { Authorization: `Bearer ${token}` },
      timeout: 10_000,
    });
    if (!Array.isArray(res.data)) return [];
    return res.data
      .map((m: Record<string, any>) => parseNotificationDoc(String(m.id || ''), m))
      .filter((n: RiderNotificationItem) => Boolean(n.id))
      .sort(
        (a: RiderNotificationItem, b: RiderNotificationItem) =>
          b.createdAt.getTime() - a.createdAt.getTime(),
      );
  } catch {
    return [];
  }
}

export function watchRiderNotifications(
  userId: string,
  onUpdate: (items: RiderNotificationItem[]) => void,
): () => void {
  if (!userId) return () => {};
  let firestoreItems: RiderNotificationItem[] = [];
  let backendItems: RiderNotificationItem[] = [];

  const emitMerged = () => {
    const map = new Map<string, RiderNotificationItem>();
    for (const item of backendItems) map.set(item.id, item);
    for (const item of firestoreItems) map.set(item.id, item);
    onUpdate(
      Array.from(map.values()).sort((a, b) => b.createdAt.getTime() - a.createdAt.getTime()),
    );
  };

  let unsubFs: (() => void) | null = null;
  try {
    unsubFs = onSnapshot(
      query(collection(db, 'notifications'), where('user_id', '==', userId)),
      (snap) => {
        firestoreItems = snap.docs.map((d) => parseNotificationDoc(d.id, d.data()));
        emitMerged();
      },
      () => emitMerged(),
    );
  } catch {
    // Fallback below
  }

  void fetchNotificationsFromBackend().then((items) => {
    if (items.length > 0) {
      backendItems = items;
      emitMerged();
    }
  });

  return () => {
    unsubFs?.();
  };
}

export async function markRiderNotificationRead(notificationId: string): Promise<void> {
  if (!notificationId) return;
  try {
    await setDoc(doc(db, 'notifications', notificationId), { is_read: true }, { merge: true });
  } catch {
    // Fallback below
  }
  try {
    const token = await resolveBackendOrFirebaseToken();
    if (token) {
      await api.patch(
        `/notifications/${encodeURIComponent(notificationId)}/read`,
        undefined,
        { headers: { Authorization: `Bearer ${token}` }, timeout: 8000 },
      );
    }
  } catch {
    // Ignore
  }
}

export async function markAllRiderNotificationsRead(userId: string): Promise<void> {
  if (!userId) return;
  try {
    const snap = await getDocs(query(collection(db, 'notifications'), where('user_id', '==', userId)));
    const batch = writeBatch(db);
    let dirty = false;
    snap.docs.forEach((d) => {
      if (d.data().is_read !== true) {
        batch.update(d.ref, { is_read: true });
        dirty = true;
      }
    });
    if (dirty) await batch.commit();
  } catch {
    // Fallback below
  }
  try {
    const token = await resolveBackendOrFirebaseToken();
    if (token) {
      await api.patch('/notifications/read-all', undefined, {
        headers: { Authorization: `Bearer ${token}` },
        timeout: 8000,
      });
    }
  } catch {
    // Ignore
  }
}

async function resolveBackendOrFirebaseToken(): Promise<string> {
  const backendJwt = localStorage.getItem('yb_backend_jwt') || '';
  if (backendJwt.trim()) return backendJwt.trim();
  const stored = localStorage.getItem('access_token') || '';
  if (stored.trim()) return stored.trim();
  if (auth.currentUser) {
    try {
      return (await auth.currentUser.getIdToken()) || '';
    } catch {
      return '';
    }
  }
  return '';
}

export async function ensureRiderServiceWorker(): Promise<ServiceWorkerRegistration | null> {
  if (typeof window === 'undefined' || !('serviceWorker' in navigator)) {
    return null;
  }
  try {
    return await navigator.serviceWorker.register('/sw.js');
  } catch {
    return null;
  }
}

export async function registerWebPushTokenIfSupported(userId: string): Promise<boolean> {
  if (!userId || typeof window === 'undefined' || !('Notification' in window)) {
    return false;
  }
  if (Notification.permission !== 'granted') {
    const perm = await Notification.requestPermission();
    if (perm !== 'granted') return false;
  }
  const swReg = await ensureRiderServiceWorker();
  try {
    const { getMessaging, getToken, isSupported } = await import('firebase/messaging');
    const supported = await isSupported();
    if (!supported) return true; // Foreground / ServiceWorker local popups work cleanly
    const messaging = getMessaging(auth.app);
    const vapidKey = import.meta.env.VITE_FIREBASE_VAPID_KEY;
    if (!vapidKey) {
      return true;
    }
    const fcmToken = await getToken(messaging, {
      vapidKey,
      serviceWorkerRegistration: swReg || undefined,
    });
    if (fcmToken) {
      await setDoc(
        doc(db, 'fcm_tokens', `${userId}_web`),
        {
          user_id: userId,
          token: fcmToken,
          platform: 'web',
          updated_at_ms: Date.now(),
        },
        { merge: true },
      );
      const jwt = await resolveBackendOrFirebaseToken();
      if (jwt) {
        await api
          .post(
            '/notifications/register-device',
            { fcm_token: fcmToken, platform: 'web' },
            { headers: { Authorization: `Bearer ${jwt}` }, timeout: 8000 },
          )
          .catch(() => {});
      }
    }
    return true;
  } catch {
    return true;
  }
}

export async function showBrowserPopupNotification(
  title: string,
  body: string,
  tag?: string,
): Promise<void> {
  if (typeof window === 'undefined' || !('Notification' in window)) return;
  if (Notification.permission !== 'granted') return;
  try {
    const swReg =
      (await navigator.serviceWorker?.getRegistration()) || (await ensureRiderServiceWorker());
    if (swReg) {
      if (swReg.active) {
        swReg.active.postMessage({
          type: 'SHOW_NOTIFICATION',
          title,
          body,
          tag: tag || 'skh-transit-alert',
          icon: '/bus-icon-192.png',
          url: '/rider/tracking',
        });
        return;
      }
      await swReg.showNotification(title, {
        body,
        icon: '/bus-icon-192.png',
        badge: '/bus-icon.png',
        tag: tag || 'skh-transit-alert',
        data: { url: '/rider/tracking' },
      });
      return;
    }
    new Notification(title, {
      body,
      icon: '/bus-icon-192.png',
      tag: tag || 'skh-transit-alert',
    });
  } catch {
    // Ignore if browser blocks direct Notification constructor
  }
}
