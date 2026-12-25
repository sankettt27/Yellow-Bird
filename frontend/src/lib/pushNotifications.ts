/**
 * Native Firebase Cloud Messaging (FCM) push notification setup for the Android APK.
 * Registers the device token with both the backend API and Firestore.
 */

import { Capacitor } from '@capacitor/core';
import { PushNotifications, type Token, type PushNotificationSchema, type ActionPerformed } from '@capacitor/push-notifications';
import { deleteDoc, doc, serverTimestamp, setDoc } from 'firebase/firestore';
import toast from 'react-hot-toast';
import api from '@/lib/api';
import { auth, db } from '@/lib/firebase';
import { isMobileRuntime } from '@/lib/firebaseMobile';

const TOKEN_STORAGE_KEY = 'yb_fcm_token';
let initializedForUser: string | null = null;

async function persistDeviceToken(fcmToken: string, userId: string): Promise<void> {
  localStorage.setItem(TOKEN_STORAGE_KEY, fcmToken);

  if (!isMobileRuntime()) {
    try {
      await api.post('/notifications/register-device', {
        fcm_token: fcmToken,
        platform: Capacitor.getPlatform(),
      });
    } catch (err) {
      console.warn('Backend FCM token registration failed:', err);
    }
  }

  if (auth.currentUser) {
    try {
      await setDoc(
        doc(db, 'fcm_tokens', `${userId}_${Capacitor.getPlatform()}`),
        {
          user_id: userId,
          token: fcmToken,
          platform: Capacitor.getPlatform(),
          updated_at: serverTimestamp(),
        },
        { merge: true }
      );
    } catch (err) {
      console.warn('Firestore FCM token sync skipped:', err);
    }
  }
}

export async function initNativePushNotifications(
  userId: string,
  onNavigate?: (path: string) => void,
  onNotificationReceived?: () => void
): Promise<void> {
  if (!Capacitor.isNativePlatform() || !userId) return;
  if (initializedForUser === userId) return;
  initializedForUser = userId;

  try {
    await PushNotifications.createChannel({
      id: 'yellowbird_alerts',
      name: 'SKH Transit Bus Alerts',
      description: 'Trip start, bus approaching, and arrival alerts',
      importance: 5,
      visibility: 1,
      sound: 'default',
      vibration: true,
    });
  } catch {
    // Channel creation not needed on older Android or iOS
  }

  try {
    await PushNotifications.removeAllListeners();

    await PushNotifications.addListener('registration', (token: Token) => {
      if (token.value) {
        void persistDeviceToken(token.value, userId);
      }
    });

    await PushNotifications.addListener('registrationError', (err) => {
      console.warn('FCM registration error:', err);
    });

    await PushNotifications.addListener('pushNotificationReceived', (notification: PushNotificationSchema) => {
      const title = notification.title || 'SKH Transit Alert';
      const body = notification.body || '';
      toast.success(body ? `${title}: ${body}` : title, { duration: 6000 });
      onNotificationReceived?.();
    });

    await PushNotifications.addListener('pushNotificationActionPerformed', (action: ActionPerformed) => {
      const targetRoute = action.notification.data?.route || '/parent/tracking';
      onNavigate?.(targetRoute);
    });

    let perm = await PushNotifications.checkPermissions();
    if (perm.receive === 'prompt') {
      perm = await PushNotifications.requestPermissions();
    }
    if (perm.receive === 'granted') {
      await PushNotifications.register();
    }
  } catch (err) {
    console.warn('Push notification initialization failed:', err);
    initializedForUser = null;
  }
}

export async function unregisterPushDevice(): Promise<void> {
  initializedForUser = null;
  const cachedToken = localStorage.getItem(TOKEN_STORAGE_KEY);
  localStorage.removeItem(TOKEN_STORAGE_KEY);
  if (!cachedToken) return;

  if (isMobileRuntime()) {
    if (auth.currentUser) {
      try {
        await deleteDoc(
          doc(db, 'fcm_tokens', `${auth.currentUser.uid}_${Capacitor.getPlatform()}`)
        );
      } catch {
        // Ignore cleanup errors on logout
      }
    }
    return;
  }

  try {
    await api.delete('/notifications/register-device', {
      data: { fcm_token: cachedToken },
    });
  } catch {
    // Ignore errors during logout cleanup
  }
}
