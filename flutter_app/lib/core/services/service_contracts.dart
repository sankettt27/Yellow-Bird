import '../models/domain_models.dart';

/// Repository contracts separating Flutter presentation from backend/Firebase
/// implementations. Concrete implementations are introduced in Phases 3–9.
abstract class AuthRepository {
  Stream<AppUser?> get sessionStream;
  Stream<AppUser?> watchUserSession(String uid);
  Future<AppUser> signIn({required String email, required String password});
  Future<void> sendPasswordReset(String email);
  Future<AppUser?> verifyActiveSession();
  Future<void> signOut();
}

abstract class OperatorRepository {
  Future<OperatorWorkspace?> fetchOperatorWorkspace(AppUser user);
  Future<List<BusInfo>> fetchAuthorizedBuses(String userId);
  Future<List<RouteSummary>> fetchAuthorizedRoutes(String userId);
  Future<OperatorWorkspace?> selectDriverAssignment({
    required String userId,
    String? busId,
    String? routeId,
  });
  Future<String?> suggestLandmark({required double latitude, required double longitude});
  Future<void> submitCoordinatorRoute({
    required String coordinatorUid,
    required String busId,
    required String submissionId,
    required String routeName,
    required List<RouteDraftStop> stops,
  });
  Future<RouteSummary> updateCoordinatorApprovedRoute({
    required String routeId,
    required String routeName,
    required List<RouteDraftStop> stops,
  });
}

class RouteSubmissionException implements Exception {
  const RouteSubmissionException(this.message);
  final String message;

  @override
  String toString() => message;
}

abstract class TripRepository {
  Future<ActiveTripSummary?> fetchMyActiveTrip(String driverUserId);
  Future<ActiveTripSummary> startTrip({
    required String driverUserId,
    required String driverId,
    required String? schoolId,
    required String busId,
    required String busNumber,
    required String routeId,
    required String routeName,
    required TripDirection direction,
    int routeVersion = 1,
    List<BusStopItem> canonicalStops = const [],
    String? encodedPolyline,
    PreTripLocationFix? initialLocation,
  });
  Future<void> syncStopProgressSnapshot({
    required String tripId,
    required String busId,
    required TripDirection direction,
    required List<StopProgressItem> timeline,
  });
  Future<void> syncLiveTelemetry({
    required String tripId,
    required String busId,
    required double latitude,
    required double longitude,
    required double speedKmh,
    required double heading,
    required double accuracyMeters,
    String gpsStatus = 'active',
    String serviceState = 'active',
    String? routeName,
    TripDirection? direction,
    String? currentStopName,
    String? upcomingStopName,
    DateTime? sampleTime,
  });
  Future<void> endTrip(String tripId, {String? busIdHint});
  Stream<List<ActiveTripSummary>> watchSchoolActiveTrips(String schoolId);
  Stream<List<StopProgressItem>> watchTripStopTimeline(String tripId);
}

abstract class TelemetryRepository {
  Stream<BusTelemetrySnapshot?> watchBusTelemetry(String busId);
}

abstract class RiderRepository {
  Future<RiderProfile?> fetchRiderProfile(AppUser user);
  Future<RouteSummary?> fetchRouteById(String routeId);
  Future<List<CampusBusOverview>> fetchCampusOverview(String schoolId);
  Future<List<RouteSummary>> fetchCampusRoutes(String schoolId);
}

abstract class NotificationRepository {
  Future<void> registerFcmToken(String userId);
  Stream<List<RiderNotificationItem>> watchNotifications(String userId);
  Future<void> markAsRead(String notificationId);
  Future<void> markAllAsRead(String userId);
  Future<void> showLocalAlert({
    required String id,
    required String title,
    required String body,
    String? dedupKey,
  });
}

abstract class BackgroundGpsBridge {
  Future<TrackingPermissionsStatus> checkPermissionsStatus();
  Future<TrackingPermissionsStatus> requestStartupPermissions();
  Future<TrackingPermissionsStatus> requestForegroundPermissions();
  Future<TrackingPermissionsStatus> requestBackgroundPermission();
  Future<TrackingPermissionsStatus> ensureDeviceLocationEnabled();
  Future<PreTripLocationFix?> acquireInitialGpsFix();
  Future<void> openLocationSettings();
  Future<void> openDeviceLocationSettings();
  Future<void> openBatteryOptimizationSettings();
  Future<NativeTrackingServiceStatus> startService({
    required String busId,
    required String tripId,
    required String driverId,
    required String driverUserId,
  });
  Future<NativeTrackingServiceStatus> stopService();
  Future<void> updateAuthTokens();
  Future<NativeTrackingServiceStatus> getServiceStatus();
  Stream<NativeTrackingServiceStatus> get statusStream;
}
