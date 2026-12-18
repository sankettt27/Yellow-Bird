import { initializeApp, getApps, getApp } from 'firebase/app';
import { getAuth, signInWithCustomToken, signOut } from 'firebase/auth';
import {
  getFirestore,
  initializeFirestore,
  persistentLocalCache,
  persistentSingleTabManager,
  type Firestore,
} from 'firebase/firestore';
import { getDatabase, type Database } from 'firebase/database';

export const FIREBASE_WEB_API_KEY =
  import.meta.env.VITE_FIREBASE_API_KEY || 'AIzaSyDNZXlgYGIHsLuN3QQA3HBj8qUAll-_HRc';

export const FIREBASE_RTDB_URL =
  import.meta.env.VITE_FIREBASE_DATABASE_URL ||
  'https://yellowbird-bustracker-default-rtdb.asia-southeast1.firebasedatabase.app';

const firebaseConfig = {
  apiKey: FIREBASE_WEB_API_KEY,
  authDomain: import.meta.env.VITE_FIREBASE_AUTH_DOMAIN || 'yellowbird-bustracker.firebaseapp.com',
  projectId: import.meta.env.VITE_FIREBASE_PROJECT_ID || 'yellowbird-bustracker',
  storageBucket: import.meta.env.VITE_FIREBASE_STORAGE_BUCKET || 'yellowbird-bustracker.firebasestorage.app',
  messagingSenderId: import.meta.env.VITE_FIREBASE_MESSAGING_SENDER_ID || '321132977935',
  appId: import.meta.env.VITE_FIREBASE_APP_ID || '1:321132977935:web:61ab7c26ca7ef1cf80287a',
  measurementId: import.meta.env.VITE_FIREBASE_MEASUREMENT_ID || 'G-5NTE1MKRWT',
  databaseURL: FIREBASE_RTDB_URL,
};

const app = getApps().length > 0 ? getApp() : initializeApp(firebaseConfig);
export const auth = getAuth(app);

let firestoreInstance: Firestore;
try {
  firestoreInstance = initializeFirestore(app, {
    localCache: persistentLocalCache({
      tabManager: persistentSingleTabManager(undefined),
    }),
  });
} catch {
  firestoreInstance = getFirestore(app);
}
export const db = firestoreInstance;

let rtdbInstance: Database | null = null;
try {
  rtdbInstance = getDatabase(app, FIREBASE_RTDB_URL);
} catch {
  rtdbInstance = null;
}
export const rtdb = rtdbInstance;

export async function signInFirebaseWithBridgeToken(customToken: string): Promise<boolean> {
  if (!customToken) return false;
  try {
    if (auth.currentUser) {
      return true;
    }
    await signInWithCustomToken(auth, customToken);
    return true;
  } catch (err) {
    console.warn('Firebase custom token sign-in skipped:', err);
    return false;
  }
}

export async function signOutFirebase(): Promise<void> {
  try {
    await signOut(auth);
  } catch {
    // Ignore sign-out errors if not signed in
  }
}
