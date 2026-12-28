import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yellowbird/core/models/domain_models.dart';
import 'package:yellowbird/core/services/firebase_notification_repository.dart';
import 'package:yellowbird/core/services/firebase_telemetry_repository.dart';
import 'package:yellowbird/core/services/native_background_gps_bridge.dart';
import 'package:yellowbird/core/services/service_contracts.dart';
import 'package:yellowbird/core/theme/yb_theme.dart';
import 'package:yellowbird/features/auth/auth_controller.dart';
import 'package:yellowbird/features/operator/operator_shell.dart';
import 'package:yellowbird/features/rider/rider_shell.dart';

class _StubAuthRepo implements AuthRepository {
  @override
  Stream<AppUser?> get sessionStream => const Stream.empty();

  @override
  Stream<AppUser?> watchUserSession(String uid) => const Stream.empty();

  @override
  Future<AppUser> signIn({required String email, required String password}) {
    throw UnimplementedError();
  }

  @override
  Future<void> sendPasswordReset(String email) async {}

  @override
  Future<AppUser?> verifyActiveSession() async => null;

  @override
  Future<void> signOut() async {}
}

class _FakeOpRepo implements OperatorRepository {
  _FakeOpRepo(this.workspace);

  final OperatorWorkspace workspace;

  @override
  Future<OperatorWorkspace?> fetchOperatorWorkspace(AppUser user) async => workspace;

  @override
  Future<List<BusInfo>> fetchAuthorizedBuses(String userId) async => workspace.authorizedBuses;

  @override
  Future<List<RouteSummary>> fetchAuthorizedRoutes(String userId) async =>
      workspace.authorizedRoutes;

  @override
  Future<OperatorWorkspace?> selectDriverAssignment({
    required String userId,
    String? busId,
    String? routeId,
  }) async =>
      workspace;

  @override
  Future<String?> suggestLandmark({required double latitude, required double longitude}) async =>
      null;

  @override
  Future<void> submitCoordinatorRoute({
    required String coordinatorUid,
    required String busId,
    required String submissionId,
    required String routeName,
    required List<RouteDraftStop> stops,
  }) async {}

  @override
  Future<RouteSummary> updateCoordinatorApprovedRoute({
    required String routeId,
    required String routeName,
    required List<RouteDraftStop> stops,
  }) async =>
      RouteSummary(id: routeId, name: routeName, version: 2, stops: const []);
}

class _FakeTripRepo implements TripRepository {
  ActiveTripSummary? activeTrip;
  PreTripLocationFix? lastInitialLocation;
  final List<List<StopProgressItem>> syncedTimelines = [];
  final StreamController<List<ActiveTripSummary>> schoolTripsCtrl =
      StreamController<List<ActiveTripSummary>>.broadcast();

  @override
  Future<ActiveTripSummary?> fetchMyActiveTrip(String driverUserId) async => activeTrip;

  @override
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
  }) async {
    lastInitialLocation = initialLocation;
    activeTrip = ActiveTripSummary(
      tripId: 'trip-bg-1',
      busId: busId,
      busNumber: busNumber,
      routeId: routeId,
      routeName: routeName,
      direction: direction,
      health: TelemetryHealth.live,
      routeVersion: routeVersion,
      schoolId: schoolId,
      encodedPolyline: encodedPolyline,
      startedAt: DateTime.now().toUtc(),
      pingsCount: initialLocation != null && initialLocation.hasValidCoordinates ? 1 : 0,
      lastFixAt: initialLocation?.capturedAt,
    );
    return activeTrip!;
  }

  @override
  Future<void> syncStopProgressSnapshot({
    required String tripId,
    required String busId,
    required TripDirection direction,
    required List<StopProgressItem> timeline,
  }) async {
    syncedTimelines.add(timeline);
  }

  @override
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
  }) async {}

  @override
  Future<void> endTrip(String tripId, {String? busIdHint}) async {
    activeTrip = null;
  }

  @override
  Stream<List<ActiveTripSummary>> watchSchoolActiveTrips(String schoolId) =>
      schoolTripsCtrl.stream;

  @override
  Stream<List<StopProgressItem>> watchTripStopTimeline(String tripId) => const Stream.empty();

  Future<void> close() => schoolTripsCtrl.close();
}

class _FakeBackgroundBridge implements BackgroundGpsBridge {
  TrackingPermissionsStatus permissions = const TrackingPermissionsStatus(
    fineLocation: true,
    coarseLocation: true,
    backgroundLocation: false,
    notifications: true,
    batteryOptimizationIgnored: false,
    locationServicesEnabled: true,
    gpsProviderEnabled: true,
    sdkInt: 34,
  );
  NativeTrackingServiceStatus currentStatus = const NativeTrackingServiceStatus();
  final StreamController<NativeTrackingServiceStatus> statusCtrl =
      StreamController<NativeTrackingServiceStatus>.broadcast();

  PreTripLocationFix? initialFixToReturn = PreTripLocationFix(
    latitude: 19.9910,
    longitude: 73.7810,
    accuracyMeters: 10.0,
    capturedAt: DateTime.utc(2026, 12, 19, 18, 29, 0),
  );
  Object? initialFixError;

  int foregroundRequests = 0;
  int backgroundRequests = 0;
  int ensureLocationCalls = 0;
  int batterySettingsOpened = 0;
  int locationSettingsOpened = 0;
  int deviceLocationSettingsOpened = 0;
  int startCalls = 0;
  int stopCalls = 0;

  @override
  Future<TrackingPermissionsStatus> checkPermissionsStatus() async => permissions;

  @override
  Future<TrackingPermissionsStatus> requestStartupPermissions() async => permissions;

  @override
  Future<TrackingPermissionsStatus> requestForegroundPermissions() async {
    foregroundRequests++;
    return permissions;
  }

  @override
  Future<TrackingPermissionsStatus> requestBackgroundPermission() async {
    backgroundRequests++;
    return permissions;
  }

  @override
  Future<TrackingPermissionsStatus> ensureDeviceLocationEnabled() async {
    ensureLocationCalls++;
    return permissions;
  }

  @override
  Future<PreTripLocationFix?> acquireInitialGpsFix() async {
    if (initialFixError != null) {
      throw initialFixError!;
    }
    return initialFixToReturn;
  }

  @override
  Future<void> openLocationSettings() async {
    locationSettingsOpened++;
  }

  @override
  Future<void> openDeviceLocationSettings() async {
    deviceLocationSettingsOpened++;
  }

  @override
  Future<void> openBatteryOptimizationSettings() async {
    batterySettingsOpened++;
  }

  @override
  Future<NativeTrackingServiceStatus> startService({
    required String busId,
    required String tripId,
    required String driverId,
    required String driverUserId,
  }) async {
    startCalls++;
    currentStatus = NativeTrackingServiceStatus(
      isRunning: true,
      isTracking: true,
      busId: busId,
      tripId: tripId,
      gpsStatus: 'active',
    );
    return currentStatus;
  }

  @override
  Future<NativeTrackingServiceStatus> stopService() async {
    stopCalls++;
    currentStatus = const NativeTrackingServiceStatus(isRunning: false, isTracking: false);
    return currentStatus;
  }

  @override
  Future<void> updateAuthTokens() async {}

  @override
  Future<NativeTrackingServiceStatus> getServiceStatus() async => currentStatus;

  @override
  Stream<NativeTrackingServiceStatus> get statusStream => statusCtrl.stream;

  Future<void> close() => statusCtrl.close();
}

class _FakeNotificationRepo implements NotificationRepository {
  final StreamController<List<RiderNotificationItem>> ctrl =
      StreamController<List<RiderNotificationItem>>.broadcast();
  final List<String> registeredUsers = [];
  final List<String> readIds = [];
  final List<({String id, String title, String body, String? dedupKey})> poppedAlerts = [];
  int markAllCount = 0;

  @override
  Future<void> registerFcmToken(String userId) async {
    registeredUsers.add(userId);
  }

  @override
  Stream<List<RiderNotificationItem>> watchNotifications(String userId) => ctrl.stream;

  @override
  Future<void> markAsRead(String notificationId) async {
    readIds.add(notificationId);
  }

  @override
  Future<void> markAllAsRead(String userId) async {
    markAllCount++;
  }

  @override
  Future<void> showLocalAlert({
    required String id,
    required String title,
    required String body,
    String? dedupKey,
  }) async {
    poppedAlerts.add((id: id, title: title, body: body, dedupKey: dedupKey));
  }

  Future<void> close() => ctrl.close();
}

class _FakeRiderRepo implements RiderRepository {
  @override
  Future<RiderProfile?> fetchRiderProfile(AppUser user) async => RiderProfile(
        userId: user.id,
        role: user.role,
        fullName: user.fullName,
        schoolId: user.schoolId,
      );

  @override
  Future<RouteSummary?> fetchRouteById(String routeId) async => null;

  @override
  Future<List<CampusBusOverview>> fetchCampusOverview(String schoolId) async => const [];

  @override
  Future<List<RouteSummary>> fetchCampusRoutes(String schoolId) async => const [];
}

class _FakeTelemetryRepo implements TelemetryRepository {
  @override
  Stream<BusTelemetrySnapshot?> watchBusTelemetry(String busId) => const Stream.empty();
}

const _sampleBus = BusInfo(
  id: 'bus-9',
  busNumber: 'MH-15-YB-09',
  schoolId: 'school-1',
  assignedRouteId: 'route-9',
);

const _sampleRoute = RouteSummary(
  id: 'route-9',
  name: 'Bardan Phata',
  version: 1,
  stops: [
    BusStopItem(stopId: 's1', name: 'Bardan Phata', latitude: 19.9975, longitude: 73.7898, sequenceOrder: 1),
    BusStopItem(stopId: 's2', name: 'College', latitude: 20.0150, longitude: 73.8150, sequenceOrder: 2),
  ],
);

void main() {
  test('Native bridge and notification mappers decode payload contracts faithfully', () {
    final perms = MethodChannelBackgroundGpsBridge.parsePermissionsMap({
      'fineLocation': false,
      'coarseLocation': true,
      'backgroundLocation': false,
      'notifications': true,
      'batteryOptimizationIgnored': false,
      'sdkInt': 34,
    });
    expect(perms.isApproximateOnly, isTrue);
    expect(perms.needsBackgroundSetup, isTrue);

    final status = MethodChannelBackgroundGpsBridge.parseStatusMap({
      'isRunning': true,
      'isTracking': true,
      'interruptedWasActive': false,
      'busId': 'bus-9',
      'queuedCount': 4,
      'internetOnline': false,
      'latitude': 19.9975,
      'longitude': 73.7898,
      'speedKmh': 32.4,
    });
    expect(status.hasValidCoordinates, isTrue);
    expect(status.queuedCount, 4);
    expect(status.internetOnline, isFalse);
    expect(status.speedKmh, 32.4);

    final notif = FirebaseNotificationRepository.parseNotificationDoc('n-1', {
      'user_id': 'stu-1',
      'title': 'Bus Started',
      'message': 'Bus MH-15-YB-09 is on the way',
      'type': 'trip_started',
      'is_read': false,
      'trip_id': 'trip-bg-1',
      'created_at_ms': 1797650000000,
    });
    expect(notif.tripId, 'trip-bg-1');
    expect(notif.isRead, isFalse);
  });

  testWidgets('DRIVER requests foreground + Always permissions on Start Trip, guides battery setup, and displays offline queue & live telemetry',
      (tester) async {
    final opRepo = _FakeOpRepo(
      const OperatorWorkspace(
        profile: OperatorProfileInfo(id: 'drv-9', userId: 'u-drv-9', assignedBusId: 'bus-9'),
        assignedBus: _sampleBus,
        authorizedBuses: [_sampleBus],
        authorizedRoutes: [_sampleRoute],
      ),
    );
    final tripRepo = _FakeTripRepo();
    final bridge = _FakeBackgroundBridge();
    final authCtrl = AuthController(repository: _StubAuthRepo());

    addTearDown(() async {
      authCtrl.dispose();
      await tripRepo.close();
      await bridge.close();
    });

    const driver = AppUser(
      id: 'u-drv-9',
      email: 'driver9@sapkal.edu.in',
      fullName: 'Ramesh Pawar',
      role: UserRole.driver,
      schoolId: 'school-1',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: YbTheme.lightTheme,
        home: OperatorShell(
          user: driver,
          authController: authCtrl,
          operatorRepository: opRepo,
          tripRepository: tripRepo,
          backgroundGpsBridge: bridge,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Location permission must NOT be requested before tapping Start trip
    expect(bridge.foregroundRequests, 0);
    expect(bridge.backgroundRequests, 0);

    await tester.tap(find.text('Set up trip'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Start trip'),
      200,
      scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).last,
    );
    await tester.ensureVisible(find.text('Start trip'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start trip'));
    await tester.pumpAndSettle();

    expect(bridge.foregroundRequests, 1);
    expect(bridge.backgroundRequests, 1);
    expect(find.text('Ready to start your trip?'), findsOneWidget);
    await tester.tap(find.text('Confirm & Start'));
    await tester.pumpAndSettle();

    expect(bridge.startCalls, 1);
    expect(find.text('Background Service Active ("SKH Transit – Bus Tracking Active")'), findsOneWidget);

    // Background GPS & battery guidance card opens Android battery settings when tapped
    await tester.scrollUntilVisible(
      find.text('Disable Battery Optimization'),
      -200,
      scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).last,
    );
    await tester.ensureVisible(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(bridge.batterySettingsOpened, 1);

    // Stream offline buffering telemetry fix -> updates UI queued badge & advances stop timeline
    final fixTime = DateTime.utc(2026, 12, 19, 18, 30, 0).millisecondsSinceEpoch;
    bridge.statusCtrl.add(
      NativeTrackingServiceStatus(
        isRunning: true,
        isTracking: true,
        busId: 'bus-9',
        tripId: 'trip-bg-1',
        queuedCount: 3,
        gpsStatus: 'active',
        internetOnline: false,
        latitude: 19.9975,
        longitude: 73.7898,
        speedKmh: 27.0,
        accuracyMeters: 9.0,
        lastGpsAtMs: fixTime,
      ),
    );
    await tester.pumpAndSettle();

    // Duplicate sample with identical lastGpsAtMs must not double-count ping
    bridge.statusCtrl.add(
      NativeTrackingServiceStatus(
        isRunning: true,
        isTracking: true,
        busId: 'bus-9',
        tripId: 'trip-bg-1',
        queuedCount: 3,
        gpsStatus: 'active',
        internetOnline: false,
        latitude: 19.9975,
        longitude: 73.7898,
        speedKmh: 27.0,
        accuracyMeters: 9.0,
        lastGpsAtMs: fixTime,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Offline (3 queued)'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('27 km/h'),
      -200,
      scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).last,
    );
    expect(find.text('27 km/h'), findsOneWidget);
    expect(find.text('2'), findsWidgets);
    expect(tripRepo.syncedTimelines.length, 1);

    // End Trip stops foreground location service
    await tester.scrollUntilVisible(
      find.text('End Trip'),
      200,
      scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).last,
    );
    await tester.ensureVisible(find.text('End Trip'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('End Trip'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yes, End Trip'));
    await tester.pumpAndSettle();

    expect(bridge.stopCalls, 1);
  });

  testWidgets('Force-stopped trip shows interrupted notice on reopen and resumes foreground service',
      (tester) async {
    final opRepo = _FakeOpRepo(
      const OperatorWorkspace(
        profile: OperatorProfileInfo(id: 'drv-9', userId: 'u-drv-9', assignedBusId: 'bus-9'),
        assignedBus: _sampleBus,
        authorizedBuses: [_sampleBus],
        authorizedRoutes: [_sampleRoute],
      ),
    );
    final tripRepo = _FakeTripRepo()
      ..activeTrip = ActiveTripSummary(
        tripId: 'trip-interrupted',
        busId: 'bus-9',
        busNumber: 'MH-15-YB-09',
        routeId: 'route-9',
        routeName: 'Bardan Phata',
        direction: TripDirection.homeToCollege,
        health: TelemetryHealth.live,
        startedAt: DateTime.now().toUtc().subtract(const Duration(minutes: 6)),
      );
    final bridge = _FakeBackgroundBridge()
      ..currentStatus = const NativeTrackingServiceStatus(
        isRunning: false,
        isTracking: true,
        interruptedWasActive: true,
        busId: 'bus-9',
        tripId: 'trip-interrupted',
      );
    final authCtrl = AuthController(repository: _StubAuthRepo());

    addTearDown(() async {
      authCtrl.dispose();
      await tripRepo.close();
      await bridge.close();
    });

    const driver = AppUser(
      id: 'u-drv-9',
      email: 'driver9@sapkal.edu.in',
      fullName: 'Ramesh Pawar',
      role: UserRole.driver,
      schoolId: 'school-1',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: YbTheme.lightTheme,
        home: OperatorShell(
          user: driver,
          authController: authCtrl,
          operatorRepository: opRepo,
          tripRepository: tripRepo,
          backgroundGpsBridge: bridge,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Tracking Was Interrupted'), findsOneWidget);
    expect(bridge.startCalls, 1);

    await tester.tap(find.text('Dismiss'));
    await tester.pumpAndSettle();
    expect(find.text('Tracking Was Interrupted'), findsNothing);
  });

  testWidgets('STUDENT & STAFF Alerts tab streams verified notifications, registers FCM, and marks read',
      (tester) async {
    const staff = AppUser(
      id: 'staff-9',
      email: 'staff9@sapkal.edu.in',
      fullName: 'Prof. Kulkarni',
      role: UserRole.staff,
      schoolId: 'school-1',
    );
    final notifRepo = _FakeNotificationRepo();
    final tripRepo = _FakeTripRepo();
    final authCtrl = AuthController(repository: _StubAuthRepo());

    addTearDown(() async {
      authCtrl.dispose();
      await notifRepo.close();
      await tripRepo.close();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: YbTheme.lightTheme,
        home: RiderShell(
          user: staff,
          authController: authCtrl,
          riderRepository: _FakeRiderRepo(),
          tripRepository: tripRepo,
          telemetryRepository: _FakeTelemetryRepo(),
          notificationRepository: notifRepo,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(notifRepo.registeredUsers, ['staff-9']);

    notifRepo.ctrl.add([
      RiderNotificationItem(
        id: 'n-101',
        userId: 'staff-9',
        title: 'Bus MH-15-YB-09 started',
        message: 'Heading from Bardan Phata toward College.',
        type: 'trip_started',
        createdAt: DateTime.now().toUtc(),
        isRead: false,
        tripId: 'trip-bg-1',
      ),
      RiderNotificationItem(
        id: 'n-102',
        userId: 'staff-9',
        title: 'Trip completed',
        message: 'Bus arrived safely.',
        type: 'trip_ended',
        createdAt: DateTime.now().toUtc().subtract(const Duration(hours: 1)),
        isRead: true,
      ),
    ]);
    await tester.pumpAndSettle();

    // Fresh unread alert pops once as a system notification; old read alert does not.
    expect(notifRepo.poppedAlerts.length, 1);
    expect(notifRepo.poppedAlerts.first.id, 'n-101');
    expect(notifRepo.poppedAlerts.first.title, 'Bus MH-15-YB-09 started');
    expect(notifRepo.poppedAlerts.first.dedupKey, 'trip-bg-1|Bus MH-15-YB-09 started');

    await tester.tap(find.text('Alerts'));
    await tester.pumpAndSettle();

    expect(find.text('Bus MH-15-YB-09 started'), findsOneWidget);
    expect(find.text('Unread (1)'), findsOneWidget);

    await tester.tap(find.text('Unread (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Trip completed'), findsNothing);

    await tester.tap(find.text('Mark all read'));
    await tester.pumpAndSettle();
    expect(notifRepo.markAllCount, 1);
  });

  testWidgets('Start Trip blocks when Device Location is OFF and prompts Turn On Location',
      (tester) async {
    final opRepo = _FakeOpRepo(
      const OperatorWorkspace(
        profile: OperatorProfileInfo(id: 'drv-9', userId: 'u-drv-9', assignedBusId: 'bus-9'),
        assignedBus: _sampleBus,
        authorizedBuses: [_sampleBus],
        authorizedRoutes: [_sampleRoute],
      ),
    );
    final tripRepo = _FakeTripRepo();
    final bridge = _FakeBackgroundBridge()
      ..permissions = const TrackingPermissionsStatus(
        fineLocation: true,
        coarseLocation: true,
        backgroundLocation: true,
        notifications: true,
        batteryOptimizationIgnored: true,
        locationServicesEnabled: false,
        gpsProviderEnabled: false,
        sdkInt: 34,
      );
    final authCtrl = AuthController(repository: _StubAuthRepo());

    addTearDown(() async {
      authCtrl.dispose();
      await tripRepo.close();
      await bridge.close();
    });

    const driver = AppUser(
      id: 'u-drv-9',
      email: 'driver9@sapkal.edu.in',
      fullName: 'Ramesh Pawar',
      role: UserRole.driver,
      schoolId: 'school-1',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: YbTheme.lightTheme,
        home: OperatorShell(
          user: driver,
          authController: authCtrl,
          operatorRepository: opRepo,
          tripRepository: tripRepo,
          backgroundGpsBridge: bridge,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Set up trip'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Start trip'),
      200,
      scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).last,
    );
    await tester.ensureVisible(find.text('Start trip'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start trip'));
    await tester.pumpAndSettle();

    expect(bridge.ensureLocationCalls, 1);
    expect(find.text('Turn On Device Location'), findsWidgets);
    expect(find.text('Ready to start your trip?'), findsNothing);
    expect(tripRepo.activeTrip, isNull);
    expect(bridge.startCalls, 0);

    await tester.tap(find.text('Turn On Location'));
    await tester.pumpAndSettle();
    expect(bridge.deviceLocationSettingsOpened, 1);
  });

  testWidgets('Start Trip blocks before backend write when live GPS fix cannot be acquired, and detects mid-trip GPS OFF',
      (tester) async {
    final opRepo = _FakeOpRepo(
      const OperatorWorkspace(
        profile: OperatorProfileInfo(id: 'drv-9', userId: 'u-drv-9', assignedBusId: 'bus-9'),
        assignedBus: _sampleBus,
        authorizedBuses: [_sampleBus],
        authorizedRoutes: [_sampleRoute],
      ),
    );
    final tripRepo = _FakeTripRepo();
    final bridge = _FakeBackgroundBridge()
      ..permissions = const TrackingPermissionsStatus(
        fineLocation: true,
        coarseLocation: true,
        backgroundLocation: true,
        notifications: true,
        batteryOptimizationIgnored: true,
        locationServicesEnabled: true,
        gpsProviderEnabled: true,
        sdkInt: 34,
      )
      ..initialFixToReturn = null;
    final authCtrl = AuthController(repository: _StubAuthRepo());

    addTearDown(() async {
      authCtrl.dispose();
      await tripRepo.close();
      await bridge.close();
    });

    const driver = AppUser(
      id: 'u-drv-9',
      email: 'driver9@sapkal.edu.in',
      fullName: 'Ramesh Pawar',
      role: UserRole.driver,
      schoolId: 'school-1',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: YbTheme.lightTheme,
        home: OperatorShell(
          user: driver,
          authController: authCtrl,
          operatorRepository: opRepo,
          tripRepository: tripRepo,
          backgroundGpsBridge: bridge,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Set up trip'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Start trip'),
      200,
      scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).last,
    );
    await tester.ensureVisible(find.text('Start trip'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start trip'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Confirm & Start'));
    await tester.pumpAndSettle();

    // Must NOT create any active trip when initial GPS lock returns null.
    expect(tripRepo.activeTrip, isNull);
    expect(bridge.startCalls, 0);
    expect(
      find.textContaining('Could not acquire a live GPS coordinate yet'),
      findsOneWidget,
    );

    // Provide a valid initial GPS fix -> trip starts cleanly with recorded initial fix.
    bridge.initialFixToReturn = PreTripLocationFix(
      latitude: 19.9975,
      longitude: 73.7898,
      accuracyMeters: 9.0,
      capturedAt: DateTime.utc(2026, 12, 20, 14, 0, 0),
    );
    await tester.scrollUntilVisible(
      find.text('Start trip'),
      200,
      scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).last,
    );
    await tester.ensureVisible(find.text('Start trip'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start trip'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm & Start'));
    await tester.pumpAndSettle();

    expect(tripRepo.activeTrip, isNotNull);
    expect(tripRepo.lastInitialLocation, isNotNull);
    expect(bridge.startCalls, 1);

    // Turning Location OFF mid-trip pauses backend tracking, zeros stale speed, and warns driver.
    bridge.statusCtrl.add(
      const NativeTrackingServiceStatus(
        isRunning: true,
        isTracking: true,
        busId: 'bus-9',
        tripId: 'trip-bg-1',
        gpsStatus: 'gps_disabled',
        locationEnabled: false,
        speedKmh: 24.0,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Phone Location Turned OFF'), findsOneWidget);
    expect(find.text('0 km/h'), findsOneWidget);

    final disabledTelemetry = FirebaseTelemetryRepository.parseSnapshot(
      'bus-9',
      {
        'status': 'in_progress',
        'gps_status': 'gps_disabled',
        'service_state': 'gps_disabled',
        'location_enabled': false,
        'latitude': 19.9975,
        'longitude': 73.7898,
        'heartbeat_at_ms': DateTime.now().toUtc().millisecondsSinceEpoch,
      },
    );
    expect(disabledTelemetry.health, TelemetryHealth.gpsLost);
  });

  testWidgets('Background GPS shows green Done pills when permissions are granted and updates feedback on Refresh GPS status',
      (tester) async {
    final opRepo = _FakeOpRepo(
      const OperatorWorkspace(
        profile: OperatorProfileInfo(id: 'drv-9', userId: 'u-drv-9', assignedBusId: 'bus-9'),
        assignedBus: _sampleBus,
        authorizedBuses: [_sampleBus],
        authorizedRoutes: [_sampleRoute],
      ),
    );
    final tripRepo = _FakeTripRepo();
    final bridge = _FakeBackgroundBridge()
      ..permissions = const TrackingPermissionsStatus(
        fineLocation: true,
        coarseLocation: true,
        backgroundLocation: true,
        notifications: true,
        batteryOptimizationIgnored: true,
        locationServicesEnabled: true,
        gpsProviderEnabled: true,
        sdkInt: 34,
      );
    final authCtrl = AuthController(repository: _StubAuthRepo());

    addTearDown(() async {
      authCtrl.dispose();
      await tripRepo.close();
      await bridge.close();
    });

    const driver = AppUser(
      id: 'u-drv-9',
      email: 'driver9@sapkal.edu.in',
      fullName: 'Ramesh Pawar',
      role: UserRole.driver,
      schoolId: 'school-1',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: YbTheme.lightTheme,
        home: OperatorShell(
          user: driver,
          authController: authCtrl,
          operatorRepository: opRepo,
          tripRepository: tripRepo,
          backgroundGpsBridge: bridge,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Background GPS'),
      150,
      scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).last,
    );
    await tester.tap(find.text('Background GPS'));
    await tester.pumpAndSettle();

    expect(find.text('Done'), findsNWidgets(3));
    expect(find.byIcon(Icons.check_circle_rounded), findsNWidgets(4));

    await tester.tap(find.text('Refresh GPS status'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Background GPS & permissions are Done.'), findsOneWidget);
  });
}
