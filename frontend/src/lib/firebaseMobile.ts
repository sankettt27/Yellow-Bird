/**
 * Pure Firebase backend layer for the YellowBird Mobile APK (Driver & Parent).
 * Runs directly against Firebase Authentication + Cloud Firestore on the Spark Free plan
 * without making runtime REST/WebSocket calls to Render.
 */

import {
  sendPasswordResetEmail,
  signInWithEmailAndPassword,
  signInWithCustomToken,
  signOut,
} from 'firebase/auth';
import {
  collection,
  doc,
  getDoc,
  getDocs,
  onSnapshot,
  query,
  serverTimestamp,
  setDoc,
  updateDoc,
  where,
  writeBatch,
  runTransaction,
  type Unsubscribe,
} from 'firebase/firestore';
import { auth, db } from '@/lib/firebase';
import api from '@/lib/api';
import { ROLES, type UserRole } from '@/lib/constants';
import type { Bus, Driver, Trip, User } from '@/types';

let runtimeMode: 'mobile' | 'admin' | null = null;

export function setAppRuntimeMode(mode: 'mobile' | 'admin'): void {
  runtimeMode = mode;
}

export function isMobileRuntime(): boolean {
  if (runtimeMode === 'mobile') return true;
  if (runtimeMode === 'admin') return false;
  if (typeof window !== 'undefined' && window.location.pathname.startsWith('/admin')) {
    return false;
  }
  return true;
}

export interface FirebasePublicSchool {
  id: string;
  name: string;
  city: string | null;
  state: string | null;
  address: string | null;
  latitude: number | null;
  longitude: number | null;
  logo_url: string | null;
  phone: string | null;
  email: string | null;
}

export interface DriverViewDoc {
  driver: Driver & { user_name?: string | null; user_phone?: string | null; bus_number?: string | null };
  bus: Bus | null;
  route: {
    id: string;
    name: string;
    stops: Array<{
      stop_id: string;
      name: string;
      latitude: number;
      longitude: number;
      sequence_order: number;
    }>;
  } | null;
  connections: {
    driver_name: string;
    bus_number: string | null;
    route_name: string | null;
    students: Array<{
      student_id: string;
      student_name: string;
      class_name: string | null;
      section: string | null;
      roll_number: string | null;
      pickup_stop_name: string | null;
      drop_stop_name: string | null;
      parent_user_id: string | null;
      parent_name: string | null;
      parent_phone: string | null;
      parent_email: string | null;
    }>;
  };
  parent_user_ids: string[];
}

export interface ParentNotificationDoc {
  id: string;
  user_id: string;
  title: string;
  message: string;
  type: string;
  is_read: boolean;
  trip_id: string | null;
  bus_id: string | null;
  created_at: string;
  created_at_ms: number;
}

function mapFirebaseAuthError(err: any): string {
  const code = err?.code || '';
  if (
    code === 'auth/invalid-credential' ||
    code === 'auth/wrong-password' ||
    code === 'auth/user-not-found' ||
    code === 'auth/invalid-email'
  ) {
    return 'Invalid email or password.';
  }
  if (code === 'auth/user-disabled') {
    return 'Account is disabled. Please contact your school admin.';
  }
  if (code === 'auth/too-many-requests') {
    return 'Too many attempts. Please wait a few minutes and try again.';
  }
  if (code === 'auth/network-request-failed') {
    return 'Network error. Please check your internet connection.';
  }
  return err?.message || 'Sign-in failed.';
}

function docToUser(uid: string, data: Record<string, any>): User {
  return {
    id: data.id || uid,
    email: data.email || '',
    full_name: data.full_name || data.email || 'User',
    phone: data.phone ?? null,
    avatar_url: data.avatar_url ?? null,
    role: (data.role || ROLES.PARENT) as UserRole,
    school_id: data.school_id ?? null,
    is_active: data.is_active !== false,
    last_login: data.last_login ?? null,
    created_at: data.created_at || new Date().toISOString(),
  };
}

export async function firebaseMobileLogin(
  email: string,
  password: string
): Promise<{ token: string; user: User }> {
  const normalizedEmail = email.trim();
  try {
    const cred = await signInWithEmailAndPassword(auth, normalizedEmail, password);
    const uid = cred.user.uid;
    const snap = await getDoc(doc(db, 'users', uid));

    if (!snap.exists()) {
      await signOut(auth).catch(() => {});
      throw new Error('Profile not synced yet. Ask your school admin to sync your account.');
    }

    const user = docToUser(uid, snap.data());
    if (!user.is_active) {
      await signOut(auth).catch(() => {});
      throw new Error('Account is disabled. Please contact your school admin.');
    }
    if (user.role === ROLES.SUPER_ADMIN || user.role === ROLES.SCHOOL_ADMIN) {
      await signOut(auth).catch(() => {});
      throw new Error('Please sign in through the Windows Admin Portal.');
    }
    if (user.role === ROLES.DRIVER || user.role === ROLES.BUS_COORDINATOR) {
      await signOut(auth).catch(() => {});
      throw new Error('Driver & Coordinator access is on the SKH Transit Android App. This web app is for Students and Staff.');
    }
    if (user.role !== ROLES.STUDENT && user.role !== ROLES.STAFF) {
      await signOut(auth).catch(() => {});
      throw new Error('This web app is for Students and Staff only.');
    }

    const token = await cred.user.getIdToken();
    // Cache backend JWT silently in background so optional Render API fallbacks succeed.
    void (async () => {
      try {
        const res = await api.post('/auth/login', { email: normalizedEmail, password });
        if (res.data?.access_token) {
          localStorage.setItem('yb_backend_jwt', res.data.access_token);
        }
      } catch {
        // Non-fatal; Firebase reads work immediately without Render JWT.
      }
    })();
    return { token, user };
  } catch (firebaseError: any) {
    // Admin-created coordinator accounts originate in PostgreSQL. If the
    // Firebase Auth mirror has not finished yet, authenticate through the API,
    // then bridge the session into Firebase with a custom token.
    try {
      const configuredApiUrl = import.meta.env.VITE_API_URL?.trim();
      const apiOrigin = import.meta.env.PROD
        ? (configuredApiUrl?.startsWith('http') ? configuredApiUrl : 'https://yellow-bird.onrender.com')
        : (configuredApiUrl || '');
      const response = await fetch(`${apiOrigin}/api/v1/auth/login`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ email: normalizedEmail, password }),
      });
      const payload = await response.json().catch(() => ({}));
      if (!response.ok || !payload.firebase_token || !payload.user) {
        throw new Error(payload.detail || 'Coordinator account is not ready yet.');
      }
      await signOut(auth).catch(() => {});
      const bridged = await signInWithCustomToken(auth, payload.firebase_token);
      const snap = await getDoc(doc(db, 'users', bridged.user.uid));
      const user = snap.exists() ? docToUser(bridged.user.uid, snap.data()) : payload.user as User;
      if (user.role === ROLES.SUPER_ADMIN || user.role === ROLES.SCHOOL_ADMIN) {
        await signOut(auth).catch(() => {});
        throw new Error('Please sign in through the Windows Admin Portal.');
      }
      if (user.role === ROLES.DRIVER || user.role === ROLES.BUS_COORDINATOR) {
        await signOut(auth).catch(() => {});
        throw new Error('Driver & Coordinator access is on the SKH Transit Android App. This web app is for Students and Staff.');
      }
      if (user.role !== ROLES.STUDENT && user.role !== ROLES.STAFF) {
        await signOut(auth).catch(() => {});
        throw new Error('This web app is for Students and Staff only.');
      }
      if (payload.access_token) {
        localStorage.setItem('yb_backend_jwt', payload.access_token);
      }
      return { token: payload.access_token, user };
    } catch (bridgeError: any) {
      throw new Error(bridgeError?.message || mapFirebaseAuthError(firebaseError));
    }
  }
}

export async function firebaseValidateCurrentUser(): Promise<User | null> {
  await auth.authStateReady();
  const current = auth.currentUser;
  if (!current) return null;

  try {
    const snap = await getDoc(doc(db, 'users', current.uid));
    if (!snap.exists()) return null;
    const user = docToUser(current.uid, snap.data());
    if (!user.is_active) return null;
    if (user.role !== ROLES.STUDENT && user.role !== ROLES.STAFF) {
      return null;
    }
    return user;
  } catch {
    return null;
  }
}

export async function firebaseSendResetEmail(email: string): Promise<void> {
  try {
    await sendPasswordResetEmail(auth, email.trim());
  } catch (err: any) {
    const code = err?.code || '';
    if (code === 'auth/user-not-found') {
      // Avoid enumerating whether an email exists, matching backend behavior
      return;
    }
    throw new Error(mapFirebaseAuthError(err));
  }
}

export async function firebaseUpdateProfile(
  uid: string,
  updates: {
    full_name?: string;
    phone?: string | null;
    license_number?: string | null;
    emergency_contact?: string | null;
  }
): Promise<void> {
  const nowMs = Date.now();
  const userPatch: Record<string, any> = { updated_at_ms: nowMs };
  if (updates.full_name !== undefined) userPatch.full_name = updates.full_name;
  if (updates.phone !== undefined) userPatch.phone = updates.phone;

  await setDoc(doc(db, 'users', uid), userPatch, { merge: true });

  const driverSnap = await getDoc(doc(db, 'driver_views', uid));
  if (driverSnap.exists()) {
    const existing = driverSnap.data() as DriverViewDoc;
    const nextDriver = {
      ...existing.driver,
      ...(updates.full_name !== undefined ? { user_name: updates.full_name } : {}),
      ...(updates.phone !== undefined ? { user_phone: updates.phone } : {}),
      ...(updates.license_number !== undefined ? { license_number: updates.license_number } : {}),
      ...(updates.emergency_contact !== undefined ? { emergency_contact: updates.emergency_contact } : {}),
    };
    const nextConn = {
      ...existing.connections,
      ...(updates.full_name !== undefined ? { driver_name: updates.full_name } : {}),
    };
    await updateDoc(doc(db, 'driver_views', uid), {
      driver: nextDriver,
      connections: nextConn,
      updated_at_ms: nowMs,
    });
  }
}

export async function fetchFirebaseSchools(): Promise<FirebasePublicSchool[]> {
  const snap = await getDocs(collection(db, 'schools'));
  return snap.docs
    .map((d) => d.data() as FirebasePublicSchool & { is_active?: boolean })
    .filter((s) => s.is_active !== false);
}

export async function fetchDriverView(userId: string, role?: string): Promise<DriverViewDoc | null> {
  const collectionName = role === 'bus_coordinator' ? 'coordinator_views' : 'driver_views';
  if (role === 'bus_coordinator') {
    const response = await api.get<DriverViewDoc>('/coordinators/me');
    return response.data;
  }
  const snap = await getDoc(doc(db, collectionName, userId));
  if (snap.exists()) return snap.data() as DriverViewDoc;
  if (role === 'bus_coordinator') {
    try {
      const response = await api.get<DriverViewDoc>('/coordinators/me');
      return response.data;
    } catch {
      // The caller renders the profile-not-found state with a retry path.
    }
  }
  return null;
}

export function subscribeDriverView(
  userId: string,
  onData: (view: DriverViewDoc | null) => void
): Unsubscribe {
  return onSnapshot(doc(db, 'driver_views', userId), (snap) => {
    onData(snap.exists() ? (snap.data() as DriverViewDoc) : null);
  });
}

export async function fetchParentView(userId: string): Promise<{ parent_name: string; children: any[] }> {
  const snap = await getDoc(doc(db, 'parent_views', userId));
  if (!snap.exists()) {
    return { parent_name: '', children: [] };
  }
  const d = snap.data();
  return {
    parent_name: d.parent_name || '',
    children: Array.isArray(d.children) ? d.children : [],
  };
}

export function subscribeParentView(
  userId: string,
  onData: (data: { parent_name: string; children: any[] }) => void
): Unsubscribe {
  return onSnapshot(doc(db, 'parent_views', userId), (snap) => {
    if (!snap.exists()) {
      onData({ parent_name: '', children: [] });
      return;
    }
    const d = snap.data();
    onData({
      parent_name: d.parent_name || '',
      children: Array.isArray(d.children) ? d.children : [],
    });
  });
}

function generateId(): string {
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') {
    return crypto.randomUUID();
  }
  return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (c) => {
    const r = (Math.random() * 16) | 0;
    const v = c === 'x' ? r : (r & 0x3) | 0x8;
    return v.toString(16);
  });
}

export async function findActiveFirebaseTrip(userId: string): Promise<Trip | null> {
  const q = query(collection(db, 'trips'), where('driver_user_id', '==', userId));
  const snap = await getDocs(q);
  const active = snap.docs
    .map((d) => d.data() as Trip & { driver_user_id?: string })
    .filter((t) => t.status === 'in_progress')
    .sort((a, b) => (b.started_at || '').localeCompare(a.started_at || ''));
  return active[0] || null;
}

export async function dispatchParentNotificationsToFirestore(params: {
  parentUserIds: string[];
  title: string;
  message: string;
  type: 'trip_started' | 'trip_ended' | 'bus_near_stop';
  tripId?: string | null;
  busId?: string | null;
}): Promise<void> {
  if (!params.parentUserIds.length) return;
  const nowIso = new Date().toISOString();
  const nowMs = Date.now();
  const batch = writeBatch(db);

  for (const uid of new Set(params.parentUserIds)) {
    if (!uid) continue;
    const notifId = generateId();
    batch.set(doc(db, 'notifications', notifId), {
      id: notifId,
      user_id: uid,
      title: params.title,
      message: params.message,
      type: params.type,
      is_read: false,
      trip_id: params.tripId ?? null,
      bus_id: params.busId ?? null,
      created_at: nowIso,
      created_at_ms: nowMs,
    });
  }

  await batch.commit().catch((err) => {
    console.warn('Firestore parent notification write failed:', err);
  });
}

export async function startFirebaseTrip(params: {
  userId: string;
  driverId: string;
  busId: string;
  routeId: string | null;
  schoolId: string | null;
  busNumber: string | null;
  parentUserIds: string[];
}): Promise<Trip> {
  // Re-use any already active trip for this driver
  const existing = await findActiveFirebaseTrip(params.userId);
  if (existing) {
    return existing;
  }

  const tripId = generateId();
  const nowIso = new Date().toISOString();
  const trip: Trip & { driver_user_id: string; school_id: string | null } = {
    id: tripId,
    bus_id: params.busId,
    driver_id: params.driverId,
    driver_user_id: params.userId,
    route_id: params.routeId,
    school_id: params.schoolId,
    status: 'in_progress',
    trip_type: 'pickup',
    started_at: nowIso,
    ended_at: null,
    distance_km: 0,
    avg_speed_kmh: 0,
    created_at: nowIso,
  };

  await setDoc(doc(db, 'trips', tripId), trip);
  await dispatchParentNotificationsToFirestore({
    parentUserIds: params.parentUserIds,
    title: 'Bus Trip Started',
    message: `Bus ${params.busNumber || ''} has started its trip and live GPS tracking is active.`.trim(),
    type: 'trip_started',
    tripId,
    busId: params.busId,
  });

  return trip;
}

export async function endFirebaseTrip(params: {
  tripId: string;
  busId: string;
  busNumber: string | null;
  parentUserIds: string[];
}): Promise<void> {
  const nowIso = new Date().toISOString();
  await setDoc(
    doc(db, 'trips', params.tripId),
    {
      status: 'completed',
      ended_at: nowIso,
    },
    { merge: true }
  );

  await dispatchParentNotificationsToFirestore({
    parentUserIds: params.parentUserIds,
    title: 'Bus Trip Completed',
    message: `Bus ${params.busNumber || ''} has completed its trip safely.`.trim(),
    type: 'trip_ended',
    tripId: params.tripId,
    busId: params.busId,
  });
}

export async function fetchParentNotifications(
  userId: string,
  unreadOnly = false
): Promise<ParentNotificationDoc[]> {
  const q = query(collection(db, 'notifications'), where('user_id', '==', userId));
  const snap = await getDocs(q);
  const items = snap.docs
    .map((d) => d.data() as ParentNotificationDoc)
    .sort((a, b) => (b.created_at_ms || 0) - (a.created_at_ms || 0));
  return unreadOnly ? items.filter((n) => !n.is_read) : items;
}

export function subscribeParentNotifications(
  userId: string,
  onData: (items: ParentNotificationDoc[]) => void
): Unsubscribe {
  const q = query(collection(db, 'notifications'), where('user_id', '==', userId));
  return onSnapshot(q, (snap) => {
    const items = snap.docs
      .map((d) => d.data() as ParentNotificationDoc)
      .sort((a, b) => (b.created_at_ms || 0) - (a.created_at_ms || 0));
    onData(items);
  });
}

export async function markNotificationReadFirebase(notifId: string): Promise<void> {
  await updateDoc(doc(db, 'notifications', notifId), { is_read: true });
}

export async function markAllNotificationsReadFirebase(userId: string): Promise<void> {
  const q = query(collection(db, 'notifications'), where('user_id', '==', userId));
  const snap = await getDocs(q);
  const batch = writeBatch(db);
  let dirty = false;
  for (const d of snap.docs) {
    if (!d.data().is_read) {
      batch.update(d.ref, { is_read: true });
      dirty = true;
    }
  }
  if (dirty) {
    await batch.commit();
  }
}

export async function reverseGeocodeNominatim(
  lat: number,
  lng: number
): Promise<{ name?: string; landmark?: string; locality?: string }> {
  try {
    const res = await fetch(
      `https://nominatim.openstreetmap.org/reverse?format=jsonv2&lat=${lat}&lon=${lng}`,
      { headers: { Accept: 'application/json' } }
    );
    if (!res.ok) return {};
    const json = await res.json();
    const addr = json?.address || {};
    return {
      landmark: json?.name || addr.amenity || addr.building || undefined,
      name: addr.road || addr.neighbourhood || addr.suburb || undefined,
      locality: addr.suburb || addr.city_district || addr.city || addr.town || undefined,
    };
  } catch {
    return {};
  }
}

export async function saveLiveRouteStopsFirebase(
  tripId: string,
  driverUserId: string,
  stops: Array<{ latitude: number; longitude: number; name: string }>
): Promise<void> {
  const payload = {
    trip_id: tripId,
    driver_user_id: driverUserId,
    stops,
    submitted_at: serverTimestamp(),
    submitted_at_ms: Date.now(),
  };
  await setDoc(doc(db, 'live_route_submissions', tripId), payload, { merge: true });
  await setDoc(doc(db, 'trips', tripId), { live_stops: stops }, { merge: true });
}

export async function submitCoordinatorRoute(uid: string, busId: string, id: string, name: string,
  stops: Array<{ latitude: number; longitude: number; name: string }>) {
  if (auth.currentUser?.uid !== uid) throw new Error('Sign in to your coordinator account.');
  const submission = doc(db, 'coordinator_views', uid, 'submissions', id);
  await runTransaction(db, async transaction => {
    if (!(await transaction.get(submission)).exists()) {
      transaction.set(submission, { bus_id: busId, name, stops, submitted_at: serverTimestamp() });
    }
  });
}

