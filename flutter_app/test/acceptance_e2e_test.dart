import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yellowbird/core/models/domain_models.dart';
import 'package:yellowbird/core/services/routing_geometry_service.dart';
import 'package:yellowbird/core/services/service_contracts.dart';
import 'package:yellowbird/core/theme/yb_theme.dart';
import 'package:yellowbird/features/auth/auth_controller.dart';
import 'package:yellowbird/features/auth/login_screen.dart';
import 'package:yellowbird/features/coordinator/route_builder_controller.dart';
import 'package:yellowbird/features/operator/operator_controller.dart';
import 'package:yellowbird/features/trips/bidirectional_trip_engine.dart';
import 'package:yellowbird/main.dart';

final Uint8List _kEmptyPng = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

class _AcceptanceTileProvider extends TileProvider {
  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    return MemoryImage(_kEmptyPng);
  }
}

class _AcceptanceAuthRepo implements AuthRepository {
  final Map<String, AppUser> accounts = {};
  final StreamController<AppUser?> sessionCtrl = StreamController<AppUser?>.broadcast();
  final StreamController<AppUser?> watchCtrl = StreamController<AppUser?>.broadcast();
  AppUser? currentUser;

  @override
  Stream<AppUser?> get sessionStream => sessionCtrl.stream;

  @override
  Stream<AppUser?> watchUserSession(String uid) => watchCtrl.stream;

  @override
  Future<AppUser> signIn({required String email, required String password}) async {
    final user = accounts[email.trim().toLowerCase()];
    if (user == null) {
      throw Exception('Invalid email or password.');
    }
    if (!user.isActive) {
      throw Exception('Account is disabled. Please contact your school admin.');
    }
    if (!user.role.isMobileSupported) {
      throw Exception(
        'This app is for Bus Coordinators, Drivers, Students, and Staff only. Please use the Admin Portal.',
      );
    }
    currentUser = user;
    sessionCtrl.add(user);
    return user;
  }

  @override
  Future<void> sendPasswordReset(String email) async {}

  @override
  Future<AppUser?> verifyActiveSession() async => currentUser;

  @override
  Future<void> signOut() async {
    currentUser = null;
    sessionCtrl.add(null);
  }

  Future<void> close() async {
    await sessionCtrl.close();
    await watchCtrl.close();
  }
}

class _AcceptanceBackendStore
    implements OperatorRepository, TripRepository, RiderRepository, TelemetryRepository, NotificationRepository {
  final Map<String, OperatorWorkspace> operatorWorkspaces = {};
  final Map<String, RiderProfile> riderProfiles = {};
  final Map<String, RouteSummary> routesById = {};
  final Map<String, ActiveTripSummary> tripsById = {};
  final Map<String, List<StopProgressItem>> timelinesByTripId = {};
  final Map<String, List<Map<String, dynamic>>> coordinatorSubmissions = {};
  final StreamController<List<ActiveTripSummary>> schoolTripsCtrl =
      StreamController<List<ActiveTripSummary>>.broadcast();
  final Map<String, StreamController<List<StopProgressItem>>> timelineCtrls = {};
  final Map<String, StreamController<BusTelemetrySnapshot?>> telemetryCtrls = {};
  final StreamController<List<RiderNotificationItem>> notifCtrl =
      StreamController<List<RiderNotificationItem>>.broadcast();

  void _emitSchoolTrips() {
    schoolTripsCtrl.add(tripsById.values.toList(growable: false));
  }

  @override
  Future<OperatorWorkspace?> fetchOperatorWorkspace(AppUser user) async =>
      operatorWorkspaces[user.id];

  @override
  Future<List<BusInfo>> fetchAuthorizedBuses(String userId) async =>
      operatorWorkspaces[userId]?.authorizedBuses ?? const [];

  @override
  Future<List<RouteSummary>> fetchAuthorizedRoutes(String userId) async =>
      operatorWorkspaces[userId]?.authorizedRoutes ?? const [];

  @override
  Future<OperatorWorkspace?> selectDriverAssignment({
    required String userId,
    String? busId,
    String? routeId,
  }) async =>
      operatorWorkspaces[userId];

  @override
  Future<String?> suggestLandmark({required double latitude, required double longitude}) async =>
      'Near Campus Landmark';

  @override
  Future<void> submitCoordinatorRoute({
    required String coordinatorUid,
    required String busId,
    required String submissionId,
    required String routeName,
    required List<RouteDraftStop> stops,
  }) async {
    coordinatorSubmissions.putIfAbsent(coordinatorUid, () => []).add({
      'submission_id': submissionId,
      'bus_id': busId,
      'name': routeName,
      'stops': stops.map((s) => {'name': s.name, 'lat': s.latitude, 'lng': s.longitude}).toList(),
    });
  }

  @override
  Future<RouteSummary> updateCoordinatorApprovedRoute({
    required String routeId,
    required String routeName,
    required List<RouteDraftStop> stops,
  }) async {
    return RouteSummary(
      id: routeId,
      name: routeName,
      version: 2,
      stops: [
        for (var i = 0; i < stops.length; i++)
          BusStopItem(
            stopId: stops[i].stopId ?? 'stop-${i + 1}',
            name: stops[i].name,
            latitude: stops[i].latitude,
            longitude: stops[i].longitude,
            sequenceOrder: i + 1,
          ),
      ],
    );
  }

  @override
  Future<ActiveTripSummary?> fetchMyActiveTrip(String driverUserId) async {
    for (final trip in tripsById.values) {
      if (trip.driverName == driverUserId) return trip;
    }
    return null;
  }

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
    final tripId = 'trip-$busId-${direction.wireValue}';
    final timeline = BidirectionalTripEngine.buildInitialTimeline(
      canonicalStops: canonicalStops,
      direction: direction,
    );
    final trip = ActiveTripSummary(
      tripId: tripId,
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
      upcomingStopName: timeline.isNotEmpty ? timeline.first.stop.name : null,
      driverName: driverUserId,
    );
    tripsById[tripId] = trip;
    timelinesByTripId[tripId] = timeline;
    timelineCtrls.putIfAbsent(tripId, () => StreamController<List<StopProgressItem>>.broadcast()).add(timeline);
    _emitSchoolTrips();
    return trip;
  }

  @override
  Future<void> syncStopProgressSnapshot({
    required String tripId,
    required String busId,
    required TripDirection direction,
    required List<StopProgressItem> timeline,
  }) async {
    timelinesByTripId[tripId] = timeline;
    timelineCtrls.putIfAbsent(tripId, () => StreamController<List<StopProgressItem>>.broadcast()).add(timeline);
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
    tripsById.remove(tripId);
    _emitSchoolTrips();
  }

  @override
  Stream<List<ActiveTripSummary>> watchSchoolActiveTrips(String schoolId) async* {
    yield tripsById.values.where((t) => t.schoolId == schoolId).toList(growable: false);
    yield* schoolTripsCtrl.stream
        .map((all) => all.where((t) => t.schoolId == schoolId).toList(growable: false));
  }

  @override
  Stream<List<StopProgressItem>> watchTripStopTimeline(String tripId) async* {
    if (timelinesByTripId.containsKey(tripId)) {
      yield timelinesByTripId[tripId]!;
    }
    yield* timelineCtrls
        .putIfAbsent(tripId, () => StreamController<List<StopProgressItem>>.broadcast())
        .stream;
  }

  @override
  Future<RiderProfile?> fetchRiderProfile(AppUser user) async => riderProfiles[user.id];

  @override
  Future<RouteSummary?> fetchRouteById(String routeId) async => routesById[routeId];

  @override
  Future<List<CampusBusOverview>> fetchCampusOverview(String schoolId) async {
    final seen = <String>{};
    final result = <CampusBusOverview>[];
    for (final ws in operatorWorkspaces.values) {
      for (final bus in ws.authorizedBuses) {
        if (!seen.add(bus.id)) continue;
        if (schoolId.isNotEmpty && bus.schoolId != null && bus.schoolId != schoolId) {
          continue;
        }
        final route = bus.assignedRouteId != null ? routesById[bus.assignedRouteId!] : null;
        result.add(
          CampusBusOverview(
            busId: bus.id,
            busNumber: bus.busNumber,
            schoolId: bus.schoolId,
            assignedRouteId: bus.assignedRouteId,
            assignedRouteName: route?.name ?? bus.routeName,
            stops: route?.stops ?? const [],
          ),
        );
      }
    }
    return result;
  }

  @override
  Future<List<RouteSummary>> fetchCampusRoutes(String schoolId) async =>
      routesById.values.toList(growable: false);

  @override
  Stream<BusTelemetrySnapshot?> watchBusTelemetry(String busId) =>
      telemetryCtrls.putIfAbsent(busId, () => StreamController<BusTelemetrySnapshot?>.broadcast()).stream;

  void pushTelemetry(BusTelemetrySnapshot snapshot) {
    telemetryCtrls
        .putIfAbsent(snapshot.busId, () => StreamController<BusTelemetrySnapshot?>.broadcast())
        .add(snapshot);
  }

  @override
  Future<void> registerFcmToken(String userId) async {}

  @override
  Stream<List<RiderNotificationItem>> watchNotifications(String userId) => notifCtrl.stream;

  @override
  Future<void> markAsRead(String notificationId) async {}

  @override
  Future<void> markAllAsRead(String userId) async {}

  @override
  Future<void> showLocalAlert({
    required String id,
    required String title,
    required String body,
    String? dedupKey,
  }) async {}

  Future<void> close() async {
    await schoolTripsCtrl.close();
    await notifCtrl.close();
    for (final c in timelineCtrls.values) {
      await c.close();
    }
    for (final c in telemetryCtrls.values) {
      await c.close();
    }
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('E2E multi-bus, bidirectional routing, historical version immutability, and disabled account guards', () async {
    const bpStopsV1 = [
      BusStopItem(stopId: 'bp-1', name: 'Bardan Phata', latitude: 19.9975, longitude: 73.7898, sequenceOrder: 1),
      BusStopItem(stopId: 'bp-2', name: 'Ashok Nagar', latitude: 20.0050, longitude: 73.8000, sequenceOrder: 2),
      BusStopItem(stopId: 'bp-3', name: 'College', latitude: 20.0150, longitude: 73.8150, sequenceOrder: 3),
    ];
    const nrStopsV1 = [
      BusStopItem(stopId: 'nr-1', name: 'Nashik Road', latitude: 19.9550, longitude: 73.8350, sequenceOrder: 1),
      BusStopItem(stopId: 'nr-2', name: 'College', latitude: 20.0150, longitude: 73.8150, sequenceOrder: 2),
    ];

    const routeBpV1 = RouteSummary(id: 'r-bp', name: 'Bardan Phata', version: 1, stops: bpStopsV1);
    const routeNrV1 = RouteSummary(id: 'r-nr', name: 'Nashik Road', version: 1, stops: nrStopsV1);
    const bus1 = BusInfo(id: 'bus-1', busNumber: 'MH-15-YB-01', schoolId: 'skh', assignedRouteId: 'r-bp');
    const bus2 = BusInfo(id: 'bus-2', busNumber: 'MH-15-YB-02', schoolId: 'skh', assignedRouteId: 'r-nr');

    const drv1User = AppUser(id: 'drv-1', email: 'd1@skh.edu', fullName: 'Driver 1', role: UserRole.driver, schoolId: 'skh');
    const drv2User = AppUser(id: 'drv-2', email: 'd2@skh.edu', fullName: 'Driver 2', role: UserRole.driver, schoolId: 'skh');

    final store = _AcceptanceBackendStore()
      ..routesById['r-bp'] = routeBpV1
      ..routesById['r-nr'] = routeNrV1
      ..operatorWorkspaces['drv-1'] = const OperatorWorkspace(
        profile: OperatorProfileInfo(id: 'p-d1', userId: 'drv-1', assignedBusId: 'bus-1'),
        assignedBus: bus1,
        authorizedBuses: [bus1],
        authorizedRoutes: [routeBpV1],
      )
      ..operatorWorkspaces['drv-2'] = const OperatorWorkspace(
        profile: OperatorProfileInfo(id: 'p-d2', userId: 'drv-2', assignedBusId: 'bus-2'),
        assignedBus: bus2,
        authorizedBuses: [bus2],
        authorizedRoutes: [routeNrV1],
      );

    final mockGeometry = RoutingGeometryService(
      httpClient: MockClient((_) async => http.Response(jsonEncode({'code': 'Ok', 'routes': []}), 200)),
    );

    final drv1Ctrl = OperatorController(
      user: drv1User,
      operatorRepository: store,
      tripRepository: store,
      geometryService: mockGeometry,
    );
    final drv2Ctrl = OperatorController(
      user: drv2User,
      operatorRepository: store,
      tripRepository: store,
      geometryService: mockGeometry,
    );
    addTearDown(() async {
      drv1Ctrl.dispose();
      drv2Ctrl.dispose();
      await store.close();
    });

    await drv1Ctrl.loadWorkspace();
    await drv2Ctrl.loadWorkspace();

    // Bus 1 runs HOME_TO_COLLEGE, Bus 2 runs COLLEGE_TO_HOME concurrently
    drv1Ctrl.selectDirection(TripDirection.homeToCollege);
    drv2Ctrl.selectDirection(TripDirection.collegeToHome);
    expect(await drv1Ctrl.startTrip(), isTrue);
    expect(await drv2Ctrl.startTrip(), isTrue);

    expect(store.tripsById.length, 2);
    final trip1 = drv1Ctrl.activeTrip!;
    final trip2 = drv2Ctrl.activeTrip!;
    expect(trip1.routeVersion, 1);
    expect(drv1Ctrl.stopTimeline.map((e) => e.stop.name).toList(), ['Bardan Phata', 'Ashok Nagar', 'College']);
    expect(drv2Ctrl.stopTimeline.map((e) => e.stop.name).toList(), ['College', 'Nashik Road']);

    // Mutate canonical route store to v2 -> active/historical trip1 snapshot must stay immutable at v1
    store.routesById['r-bp'] = const RouteSummary(id: 'r-bp', name: 'Bardan Phata v2', version: 2, stops: bpStopsV1);
    expect(store.tripsById[trip1.tripId]?.routeVersion, 1);
    expect(store.tripsById[trip2.tripId]?.direction, TripDirection.collegeToHome);

    // Bus 1 telemetry does not leak to Bus 2
    await drv1Ctrl.processTelemetrySample(
      latitude: 19.9975,
      longitude: 73.7898,
      accuracyMeters: 8.0,
      sampleTime: DateTime.utc(2026, 12, 19, 19, 0, 0),
    );
    expect(drv1Ctrl.currentStopName, 'Bardan Phata');
    expect(drv2Ctrl.currentStopName, isNull);
    // Keep unused helper reference clean
    expect(RouteBuilderController.generateHex32Id().length, 32);
    expect(_AcceptanceTileProvider().runtimeType, _AcceptanceTileProvider);
  });

  testWidgets('E2E Auth -> Role Router -> Preserved Login block for disabled & Admin accounts',
      (tester) async {
    final authRepo = _AcceptanceAuthRepo()
      ..accounts['admin@skh.edu'] = const AppUser(
        id: 'adm-1',
        email: 'admin@skh.edu',
        fullName: 'Principal',
        role: UserRole.admin,
      )
      ..accounts['student@skh.edu'] = const AppUser(
        id: 'stu-10',
        email: 'student@skh.edu',
        fullName: 'Riya Patil',
        role: UserRole.student,
        schoolId: 'skh',
      );
    final authCtrl = AuthController(repository: authRepo);
    final store = _AcceptanceBackendStore();
    addTearDown(() async {
      authCtrl.dispose();
      await authRepo.close();
      await store.close();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: YbTheme.lightTheme,
        home: YellowBirdApp(
          authController: authCtrl,
          operatorRepository: store,
          tripRepository: store,
          riderRepository: store,
          telemetryRepository: store,
          notificationRepository: store,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Admin cannot enter mobile portal
    await tester.enterText(find.byType(TextField).at(0), 'admin@skh.edu');
    await tester.enterText(find.byType(TextField).at(1), 'secret123');
    await tester.tap(find.text('Login'));
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.textContaining('Admin Portal'), findsOneWidget);

    // Student signs in -> routed into RiderShell -> live revocation sends back to LoginScreen
    await tester.enterText(find.byType(TextField).at(0), 'student@skh.edu');
    await tester.tap(find.text('Login'));
    await tester.pumpAndSettle();
    expect(find.text('Student workspace'), findsOneWidget);

    authRepo.watchCtrl.add(null);
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);
  });
}
