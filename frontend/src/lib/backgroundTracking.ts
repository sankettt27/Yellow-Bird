/**
 * Capacitor TypeScript bridge to Android's native BackgroundTrackingPlugin
 * (Foreground Location Service, Allow-all-the-time permission, battery optimization, offline queue).
 */

import { Capacitor, registerPlugin, type PluginListenerHandle } from '@capacitor/core';
import { auth, FIREBASE_RTDB_URL, FIREBASE_WEB_API_KEY } from '@/lib/firebase';

export interface TrackingPermissionsStatus {
  fineLocation: boolean;
  coarseLocation: boolean;
  backgroundLocation: boolean;
  notifications: boolean;
  batteryOptimizationIgnored: boolean;
  sdkInt: number;
}

export interface NativeTrackingServiceStatus {
  isRunning: boolean;
  isTracking: boolean;
  interruptedWasActive: boolean;
  busId: string;
  tripId: string;
  queuedCount: number;
  lastLat: number;
  lastLng: number;
  lastSpeed: number;
  lastAccuracy: number;
  lastGpsAtMs: number;
  lastHeartbeatAtMs: number;
}

interface BackgroundTrackingPluginInterface {
  checkPermissionsStatus(): Promise<TrackingPermissionsStatus>;
  requestStartupPermissions(): Promise<TrackingPermissionsStatus>;
  requestForegroundPermissions(): Promise<TrackingPermissionsStatus>;
  requestBackgroundPermission(): Promise<TrackingPermissionsStatus>;
  openAppLocationSettings(): Promise<void>;
  openBatteryOptimizationSettings(): Promise<void>;
  startTrackingService(options: {
    busId: string;
    tripId: string;
    driverId: string;
    driverUserId: string;
    rtdbUrl: string;
    idToken: string;
    refreshToken: string;
    apiKey: string;
  }): Promise<NativeTrackingServiceStatus>;
  stopTrackingService(): Promise<NativeTrackingServiceStatus>;
  updateAuthTokens(options: { idToken: string; refreshToken: string }): Promise<void>;
  getServiceStatus(): Promise<NativeTrackingServiceStatus>;
  addListener(
    eventName: 'trackingStatusUpdate',
    listenerFunc: (status: NativeTrackingServiceStatus) => void
  ): Promise<PluginListenerHandle>;
}

const BackgroundTracking = registerPlugin<BackgroundTrackingPluginInterface>('BackgroundTracking');

export function isNativeAndroid(): boolean {
  return Capacitor.isNativePlatform() && Capacitor.getPlatform() === 'android';
}

export async function checkTrackingReadiness(): Promise<TrackingPermissionsStatus> {
  if (!isNativeAndroid()) {
    return {
      fineLocation: true,
      coarseLocation: true,
      backgroundLocation: true,
      notifications: typeof Notification !== 'undefined' ? Notification.permission === 'granted' : true,
      batteryOptimizationIgnored: true,
      sdkInt: 0,
    };
  }
  return BackgroundTracking.checkPermissionsStatus();
}

export async function requestStartupNotificationPermission(): Promise<TrackingPermissionsStatus> {
  if (!isNativeAndroid()) return checkTrackingReadiness();
  return BackgroundTracking.requestStartupPermissions();
}

export async function requestForegroundAndNotifications(): Promise<TrackingPermissionsStatus> {
  if (!isNativeAndroid()) return checkTrackingReadiness();
  return BackgroundTracking.requestForegroundPermissions();
}

export async function requestBackgroundAlwaysPermission(): Promise<TrackingPermissionsStatus> {
  if (!isNativeAndroid()) return checkTrackingReadiness();
  return BackgroundTracking.requestBackgroundPermission();
}

export async function openAndroidLocationSettings(): Promise<void> {
  if (!isNativeAndroid()) return;
  await BackgroundTracking.openAppLocationSettings();
}

export async function openAndroidBatterySettings(): Promise<void> {
  if (!isNativeAndroid()) return;
  await BackgroundTracking.openBatteryOptimizationSettings();
}

export async function startNativeBackgroundTracking(params: {
  busId: string;
  tripId: string;
  driverId: string;
  driverUserId: string;
}): Promise<NativeTrackingServiceStatus | null> {
  if (!isNativeAndroid()) return null;

  let idToken = '';
  let refreshToken = '';
  if (auth.currentUser) {
    try {
      idToken = await auth.currentUser.getIdToken(true);
      refreshToken = auth.currentUser.refreshToken || '';
    } catch {
      idToken = await auth.currentUser.getIdToken().catch(() => '');
    }
  }

  return BackgroundTracking.startTrackingService({
    busId: params.busId,
    tripId: params.tripId,
    driverId: params.driverId,
    driverUserId: params.driverUserId,
    rtdbUrl: FIREBASE_RTDB_URL,
    idToken,
    refreshToken,
    apiKey: FIREBASE_WEB_API_KEY,
  });
}

export async function stopNativeBackgroundTracking(): Promise<NativeTrackingServiceStatus | null> {
  if (!isNativeAndroid()) return null;
  return BackgroundTracking.stopTrackingService();
}

export async function refreshNativeTrackingTokens(): Promise<void> {
  if (!isNativeAndroid() || !auth.currentUser) return;
  try {
    const idToken = await auth.currentUser.getIdToken();
    const refreshToken = auth.currentUser.refreshToken || '';
    await BackgroundTracking.updateAuthTokens({ idToken, refreshToken });
  } catch {
    // Non-fatal
  }
}

export async function getNativeTrackingStatus(): Promise<NativeTrackingServiceStatus | null> {
  if (!isNativeAndroid()) return null;
  return BackgroundTracking.getServiceStatus();
}

export async function subscribeNativeTrackingStatus(
  listener: (status: NativeTrackingServiceStatus) => void
): Promise<() => void> {
  if (!isNativeAndroid()) return () => {};
  const handle = await BackgroundTracking.addListener('trackingStatusUpdate', listener);
  return () => {
    void handle.remove();
  };
}
