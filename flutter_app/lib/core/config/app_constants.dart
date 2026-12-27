/// Core configuration constants and preserved telemetry thresholds for YellowBird.
class AppConstants {
  const AppConstants._();

  static const String appName = 'SKH Transit';
  static const String appVersion = '1.0.15';
  static const String campusTitle = 'Sapkal Knowledge Hub';
  static const String androidApplicationId = 'com.yellowbird.app';

  // Existing backend & Firebase endpoints (preserved, read-only reference).
  static const String defaultApiBaseUrl = 'https://yellow-bird.onrender.com/api/v1';
  static const String firebaseProjectId = 'yellowbird-bustracker';
  static const String firebaseRtdbUrl =
      'https://yellowbird-bustracker-default-rtdb.asia-southeast1.firebasedatabase.app';

  // Preserved native Android GPS & telemetry thresholds (BackgroundLocationService.java / firebaseLive.ts).
  static const int gpsIntervalMs = 3000;
  static const int gpsMinIntervalMs = 1500;
  static const int heartbeatIntervalMs = 10000;
  static const int nativeGpsStaleThresholdMs = 20000;
  static const double coarseAccuracyRejectThresholdMeters = 70.0;
  static const double pinpointLockThresholdMeters = 15.0;
  static const int accuracyRejectWindowMs = 30000;
  static const int clientHeartbeatTimeoutMs = 45000;
  static const int clientGpsStaleTimeoutMs = 120000;
  static const double stopProximityCandidateMeters = 100.0;
  static const double overspeedLimitKmh = 60.0;
}
