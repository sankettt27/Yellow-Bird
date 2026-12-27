import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yellowbird/core/models/domain_models.dart';
import 'package:yellowbird/core/services/firebase_rider_repository.dart';
import 'package:yellowbird/core/services/firebase_telemetry_repository.dart';
import 'package:yellowbird/core/services/firebase_trip_repository.dart';
import 'package:yellowbird/core/services/routing_geometry_service.dart';
import 'package:yellowbird/core/services/service_contracts.dart';
import 'package:yellowbird/core/theme/yb_theme.dart';
import 'package:yellowbird/features/auth/auth_controller.dart';
import 'package:yellowbird/features/rider/rider_controller.dart';
import 'package:yellowbird/features/rider/rider_shell.dart';

final Uint8List _kTransparentPng = Uint8List.fromList([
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

class _OfflineTileProvider extends TileProvider {
  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    return MemoryImage(_kTransparentPng);
  }
}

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

class _FakeRiderRepo implements RiderRepository {
  _FakeRiderRepo(
    this.profile,
    this.routes, {
    this.campusBuses = const [],
    List<RouteSummary>? campusRoutes,
  }) : campusRoutes = campusRoutes ?? routes.values.toList(growable: false);

  final RiderProfile? profile;
  final Map<String, RouteSummary> routes;
  final List<CampusBusOverview> campusBuses;
  final List<RouteSummary> campusRoutes;

  @override
  Future<RiderProfile?> fetchRiderProfile(AppUser user) async => profile;

  @override
  Future<RouteSummary?> fetchRouteById(String routeId) async => routes[routeId];

  @override
  Future<List<CampusBusOverview>> fetchCampusOverview(String schoolId) async => campusBuses;

  @override
  Future<List<RouteSummary>> fetchCampusRoutes(String schoolId) async => campusRoutes;
}

class _FakeRiderTripRepo implements TripRepository {
  final StreamController<List<ActiveTripSummary>> tripsCtrl =
      StreamController<List<ActiveTripSummary>>.broadcast();
  final Map<String, List<StopProgressItem>> timelines = {};

  @override
  Future<ActiveTripSummary?> fetchMyActiveTrip(String driverUserId) async => null;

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
  }) {
    throw UnimplementedError();
  }

  @override
  Future<void> syncStopProgressSnapshot({
    required String tripId,
    required String busId,
    required TripDirection direction,
    required List<StopProgressItem> timeline,
  }) async {}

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
  Future<void> endTrip(String tripId, {String? busIdHint}) async {}

  @override
  Stream<List<ActiveTripSummary>> watchSchoolActiveTrips(String schoolId) => tripsCtrl.stream;

  @override
  Stream<List<StopProgressItem>> watchTripStopTimeline(String tripId) {
    return Stream.value(timelines[tripId] ?? const []);
  }

  Future<void> close() => tripsCtrl.close();
}

class _FakeTelemetryRepo implements TelemetryRepository {
  final StreamController<BusTelemetrySnapshot?> ctrl =
      StreamController<BusTelemetrySnapshot?>.broadcast();
  BusTelemetrySnapshot? initial;

  @override
  Stream<BusTelemetrySnapshot?> watchBusTelemetry(String busId) async* {
    if (initial != null) yield initial;
    yield* ctrl.stream;
  }

  Future<void> close() => ctrl.close();
}

const _routeBpStops = [
  BusStopItem(stopId: 'stop-1', name: 'Bardan Phata', latitude: 19.9975, longitude: 73.7898, sequenceOrder: 1),
  BusStopItem(stopId: 'stop-2', name: 'Sadhna Misal', latitude: 20.0020, longitude: 73.7940, sequenceOrder: 2),
  BusStopItem(stopId: 'stop-3', name: 'College', latitude: 20.0150, longitude: 73.8150, sequenceOrder: 3),
];

const _routeNrStops = [
  BusStopItem(stopId: 'nr-1', name: 'Nashik Road', latitude: 19.9550, longitude: 73.8350, sequenceOrder: 1),
  BusStopItem(stopId: 'nr-2', name: 'College', latitude: 20.0150, longitude: 73.8150, sequenceOrder: 2),
];

void main() {
  test('FirebaseRiderRepository.parseParentTransitionView and FirebaseTelemetryRepository.parseSnapshot preserve safety contracts', () {
    const studentUser = AppUser(
      id: 'stu-u-1',
      email: 'student@sapkal.edu.in',
      fullName: 'Riya Patil',
      role: UserRole.student,
      schoolId: 'school-1',
    );
    final profile = FirebaseRiderRepository.parseParentTransitionView(studentUser, {
      'children': [
        {
          'student_name': 'Riya Patil',
          'class_name': 'TE',
          'section': 'B',
          'bus_id': 'bus-1',
          'bus_number': 'MH-15-YB-01',
          'route_id': 'route-bp',
          'pickup_stop_id': 'stop-2',
          'pickup_stop_name': 'Sadhna Misal',
        },
      ],
    });
    expect(profile.role, UserRole.student);
    expect(profile.assignedBusNumber, 'MH-15-YB-01');
    expect(profile.stopIdForDirection(TripDirection.homeToCollege), 'stop-2');

    final now = DateTime.utc(2026, 12, 19, 18, 0, 0);
    final staleSnap = FirebaseTelemetryRepository.parseSnapshot(
      'bus-1',
      {
        'latitude': 20.0020,
        'longitude': 73.7940,
        'speed': 28.4,
        'status': 'in_progress',
        'updated_at_ms': now.subtract(const Duration(minutes: 3)).millisecondsSinceEpoch,
      },
      nowUtc: now,
    );
    expect(staleSnap.health, TelemetryHealth.interrupted);
    expect(staleSnap.isStaleAt(now), isTrue);
  });

  testWidgets('STUDENT views all active campus buses, searches by bus/route, highlights assigned stop, and resets manual selection across trips',
      (tester) async {
    const studentUser = AppUser(
      id: 'stu-1',
      email: 'stu1@sapkal.edu.in',
      fullName: 'Riya Patil',
      role: UserRole.student,
      schoolId: 'school-1',
    );
    const riderProfile = RiderProfile(
      userId: 'stu-1',
      role: UserRole.student,
      fullName: 'Riya Patil',
      schoolId: 'school-1',
      assignedBusId: 'bus-1',
      assignedBusNumber: 'MH-15-YB-01',
      assignedRouteId: 'route-bp',
      pickupStopId: 'stop-2',
      pickupStopName: 'Sadhna Misal',
      dropStopId: 'stop-2',
      dropStopName: 'Sadhna Misal',
      departmentOrClass: 'TE-B',
    );

    final riderRepo = _FakeRiderRepo(riderProfile, {
      'route-bp': const RouteSummary(id: 'route-bp', name: 'Bardan Phata', version: 1, stops: _routeBpStops),
      'route-nr': const RouteSummary(id: 'route-nr', name: 'Nashik Road', version: 1, stops: _routeNrStops),
    });
    final tripRepo = _FakeRiderTripRepo();
    final telemetryRepo = _FakeTelemetryRepo()
      ..initial = BusTelemetrySnapshot(
        busId: 'bus-1',
        latitude: 20.0020,
        longitude: 73.7940,
        speedKmh: 34.0,
        heading: 45.0,
        accuracyMeters: 9.0,
        health: TelemetryHealth.live,
        recordedAt: DateTime.now().toUtc(),
      );
    final authCtrl = AuthController(repository: _StubAuthRepo());

    addTearDown(() async {
      authCtrl.dispose();
      await tripRepo.close();
      await telemetryRepo.close();
    });

    final bpPoly = RoutingGeometryService.encodePolyline(
      _routeBpStops.map((s) => GeoPointCoord(latitude: s.latitude, longitude: s.longitude)).toList(),
    );
    final nrPoly = RoutingGeometryService.encodePolyline(
      _routeNrStops.map((s) => GeoPointCoord(latitude: s.latitude, longitude: s.longitude)).toList(),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: YbTheme.lightTheme,
        home: RiderShell(
          user: studentUser,
          authController: authCtrl,
          riderRepository: riderRepo,
          tripRepository: tripRepo,
          telemetryRepository: telemetryRepo,
          mapTileProvider: _OfflineTileProvider(),
        ),
      ),
    );
    await tester.pump();

    tripRepo.timelines['trip-1'] = [
      StopProgressItem(stop: _routeBpStops[0], travelSequence: 1, status: StopStatus.covered),
      StopProgressItem(stop: _routeBpStops[1], travelSequence: 2, status: StopStatus.arriving),
      StopProgressItem(stop: _routeBpStops[2], travelSequence: 3, status: StopStatus.destination),
    ];
    tripRepo.timelines['trip-2'] = [
      StopProgressItem(stop: _routeNrStops[0], travelSequence: 1, status: StopStatus.atStop),
      StopProgressItem(stop: _routeNrStops[1], travelSequence: 2, status: StopStatus.destination),
    ];

    tripRepo.tripsCtrl.add([
      ActiveTripSummary(
        tripId: 'trip-1',
        busId: 'bus-1',
        busNumber: 'MH-15-YB-01',
        routeId: 'route-bp',
        routeName: 'Bardan Phata',
        direction: TripDirection.homeToCollege,
        health: TelemetryHealth.live,
        currentStopName: 'Bardan Phata',
        upcomingStopName: 'Sadhna Misal',
        encodedPolyline: bpPoly,
        lastFixAt: DateTime.now().toUtc(),
      ),
      ActiveTripSummary(
        tripId: 'trip-2',
        busId: 'bus-2',
        busNumber: 'MH-15-YB-02',
        routeId: 'route-nr',
        routeName: 'Nashik Road',
        direction: TripDirection.homeToCollege,
        health: TelemetryHealth.live,
        currentStopName: 'Nashik Road',
        upcomingStopName: 'College',
        encodedPolyline: nrPoly,
        lastFixAt: DateTime.now().toUtc(),
      ),
    ]);
    await tester.pumpAndSettle();

    // Default `All` tab shows summary rows; switch to `Live (2)` to inspect all live trips.
    await tester.tap(find.text('Live (2)'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('MH-15-YB-01'),
      150,
      scrollable: find.byType(Scrollable).first,
    );

    // Student sees BOTH buses, not restricted only to bus-1
    expect(find.text('MH-15-YB-01'), findsOneWidget);
    expect(find.text('MH-15-YB-02'), findsOneWidget);
    expect(find.text('2 live'), findsOneWidget);

    // Search filters cleanly by route name
    await tester.enterText(find.byType(TextField), 'Nashik');
    await tester.pumpAndSettle();
    expect(find.text('MH-15-YB-02'), findsOneWidget);
    expect(find.text('MH-15-YB-01'), findsNothing);

    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('MH-15-YB-01'),
      150,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('MH-15-YB-01'), findsOneWidget);

    // Open assigned bus trip -> live bus marker speed on Map, then switch to Stops tab
    await tester.tap(find.text('MH-15-YB-01'));
    await tester.pumpAndSettle();

    expect(find.text('34 km/h • Live'), findsOneWidget);

    await tester.tap(find.text('Stops (3)'));
    await tester.pumpAndSettle();
    expect(find.text('Assigned Stop: Sadhna Misal'), findsWidgets);
    expect(find.text('Your Stop'), findsOneWidget);

    // Manual stop selection does NOT mutate permanent pickup assignment
    await tester.ensureVisible(find.text('Bardan Phata').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bardan Phata').last);
    await tester.pumpAndSettle();

    expect(find.text('Selected Stop (View Only): Bardan Phata'), findsOneWidget);
    expect(riderProfile.pickupStopId, 'stop-2');

    // Switch to another trip -> manual stop selection resets cleanly
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Live (2)'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('MH-15-YB-02'),
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('MH-15-YB-02'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('MH-15-YB-02'));
    await tester.pumpAndSettle();

    expect(find.text('Bus MH-15-YB-02'), findsOneWidget);
    expect(find.text('Selected Stop (View Only): Bardan Phata'), findsNothing);
    expect(find.text('Assigned Stop: Sadhna Misal'), findsNothing);
  });

  test('STAFF RiderController previews configured route before trip starts without fabricating live bus location', () async {
    const staffUser = AppUser(
      id: 'staff-1',
      email: 'staff@sapkal.edu.in',
      fullName: 'Prof. Deshpande',
      role: UserRole.staff,
      schoolId: 'school-1',
    );
    final riderRepo = _FakeRiderRepo(
      const RiderProfile(
        userId: 'staff-1',
        role: UserRole.staff,
        fullName: 'Prof. Deshpande',
        schoolId: 'school-1',
        assignedBusId: 'bus-2',
        assignedRouteId: 'route-nr',
        pickupStopId: 'nr-1',
        pickupStopName: 'Nashik Road',
      ),
      {
        'route-nr': const RouteSummary(id: 'route-nr', name: 'Nashik Road', version: 1, stops: _routeNrStops),
      },
    );
    final tripRepo = _FakeRiderTripRepo();
    final telemetryRepo = _FakeTelemetryRepo();
    final ctrl = RiderController(
      user: staffUser,
      riderRepository: riderRepo,
      tripRepository: tripRepo,
      telemetryRepository: telemetryRepo,
    );
    addTearDown(() async {
      ctrl.dispose();
      await tripRepo.close();
      await telemetryRepo.close();
    });

    await ctrl.initialize();
    await ctrl.previewAssignedRouteBeforeTrip();

    expect(ctrl.selectedTrip, isNull);
    expect(ctrl.timeline.length, 2);
    expect(ctrl.timeline.first.isAssignedStop, isTrue);
    expect(ctrl.hasVisibleLiveBusPosition, isFalse);
  });

  testWidgets('STUDENT & STAFF portal lists Admin-approved Bus027 Ashok nagar road stops before trip starts',
      (tester) async {
    const studentUser = AppUser(
      id: 'stu-027',
      email: 'student027@sapkal.edu.in',
      fullName: 'Aarav Kulkarni',
      role: UserRole.student,
      schoolId: 'school-1',
    );
    final riderRepo = _FakeRiderRepo(
      const RiderProfile(
        userId: 'stu-027',
        role: UserRole.student,
        fullName: 'Aarav Kulkarni',
        schoolId: 'school-1',
      ),
      const {},
      campusBuses: const [
        CampusBusOverview(
          busId: 'bus-027',
          busNumber: 'Bus027',
          schoolId: 'school-1',
          assignedRouteId: 'route-ashok',
          assignedRouteName: 'Ashok nagar road',
          driverName: 'Sanket',
          stops: [
            BusStopItem(
              stopId: 'st-1',
              name: 'Bardan Phata',
              latitude: 20.02425,
              longitude: 73.72165,
              sequenceOrder: 1,
            ),
            BusStopItem(
              stopId: 'st-2',
              name: 'Ashok Nagar',
              latitude: 20.0155,
              longitude: 73.7450,
              sequenceOrder: 2,
            ),
          ],
        ),
      ],
    );
    final tripRepo = _FakeRiderTripRepo();
    final telemetryRepo = _FakeTelemetryRepo();
    final authCtrl = AuthController(repository: _StubAuthRepo());
    addTearDown(() async {
      authCtrl.dispose();
      await tripRepo.close();
      await telemetryRepo.close();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: YbTheme.lightTheme,
        home: RiderShell(
          user: studentUser,
          authController: authCtrl,
          riderRepository: riderRepo,
          tripRepository: tripRepo,
          telemetryRepository: telemetryRepo,
          mapTileProvider: _OfflineTileProvider(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Routes (1)'));
    await tester.pumpAndSettle();

    expect(find.text('Campus Buses & Routes'), findsOneWidget);
    expect(find.text('Bus027'), findsOneWidget);
    expect(find.text('Ashok nagar road'), findsNWidgets(2));

    await tester.tap(find.text('Ashok nagar road').first);
    await tester.pumpAndSettle();

    expect(find.text('Bus Bus027'), findsOneWidget);
    expect(find.text('Ashok nagar road'), findsOneWidget);
    expect(find.text('Route preview'), findsOneWidget);

    await tester.tap(find.text('Stops (2)'));
    await tester.pumpAndSettle();
    expect(find.text('Bardan Phata'), findsOneWidget);
    expect(find.text('Ashok Nagar'), findsOneWidget);
  });

  testWidgets('View Trip renders live YellowBird bus symbol marker and switches quickly to Ended/Inactive when driver ends trip',
      (tester) async {
    const studentUser = AppUser(
      id: 'stu-end-1',
      email: 'student.end@sapkal.edu.in',
      fullName: 'Sanket Student',
      role: UserRole.student,
      schoolId: 'school-1',
    );
    const riderProfile = RiderProfile(
      userId: 'stu-end-1',
      role: UserRole.student,
      fullName: 'Sanket Student',
      schoolId: 'school-1',
      assignedBusId: 'bus-1',
      assignedBusNumber: 'BUS 1',
      assignedRouteId: 'route-bp',
      pickupStopId: 'stop-2',
      pickupStopName: 'Sadhna Misal',
    );
    final riderRepo = _FakeRiderRepo(
      riderProfile,
      {
        'route-bp': const RouteSummary(id: 'route-bp', name: 'Ashok nagar route', version: 1, stops: _routeBpStops),
      },
      campusBuses: const [
        CampusBusOverview(
          busId: 'bus-1',
          busNumber: 'BUS 1',
          schoolId: 'school-1',
          assignedRouteId: 'route-bp',
          assignedRouteName: 'Ashok nagar route',
          stops: _routeBpStops,
        ),
      ],
    );
    final tripRepo = _FakeRiderTripRepo();
    final telemetryRepo = _FakeTelemetryRepo()
      ..initial = BusTelemetrySnapshot(
        busId: 'bus-1',
        latitude: 20.0020,
        longitude: 73.7940,
        speedKmh: 28.0,
        heading: 90.0,
        accuracyMeters: 8.0,
        health: TelemetryHealth.live,
        recordedAt: DateTime.now().toUtc(),
      );
    final authCtrl = AuthController(repository: _StubAuthRepo());

    addTearDown(() async {
      authCtrl.dispose();
      await tripRepo.close();
      await telemetryRepo.close();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: YbTheme.lightTheme,
        home: RiderShell(
          user: studentUser,
          authController: authCtrl,
          riderRepository: riderRepo,
          tripRepository: tripRepo,
          telemetryRepository: telemetryRepo,
          mapTileProvider: _OfflineTileProvider(),
        ),
      ),
    );
    await tester.pump();

    tripRepo.tripsCtrl.add([
      ActiveTripSummary(
        tripId: 'trip-live-1',
        busId: 'bus-1',
        busNumber: 'BUS 1',
        routeId: 'route-bp',
        routeName: 'Ashok nagar route',
        direction: TripDirection.collegeToHome,
        health: TelemetryHealth.live,
        upcomingStopName: 'Near AMBIKA SWEETS',
        lastFixAt: DateTime.now().toUtc(),
      ),
    ]);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Track bus'));
    await tester.pumpAndSettle();

    // Active bus location displays with the YellowBird bus symbol marker and bus number pill
    expect(find.byKey(const ValueKey<String>('live_bus_symbol_marker')), findsOneWidget);
    expect(find.text('BUS 1'), findsOneWidget);
    expect(find.text('Bus'), findsOneWidget);
    expect(find.text('Near AMBIKA SWEETS'), findsOneWidget);
    // Duplicate 'View stop timeline' row was removed because Stops tab is next to Map
    expect(find.text('View stop timeline'), findsNothing);

    // Driver ends trip -> school active trips stream removes trip immediately
    tripRepo.tripsCtrl.add(const []);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey<String>('live_bus_symbol_marker')), findsNothing);
    expect(find.text('Ended'), findsOneWidget);
    expect(find.text('Near AMBIKA SWEETS'), findsNothing);
    await tester.drag(find.text('Next'), const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(find.text('Ended • Bus is inactive'), findsOneWidget);

    // Home Live and Routes update immediately to reflect Ended
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    expect(find.text('Live (0)'), findsOneWidget);

    await tester.tap(find.text('Live (0)'));
    await tester.pumpAndSettle();
    expect(find.text('Ended'), findsWidgets);

    await tester.tap(find.text('Routes (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Ended'), findsWidgets);
  });

  test('Live/Ended detection rejects ghost trips and recovers cleanly when a new trip starts after Ended',
      () async {
    final nowUtc = DateTime.now().toUtc();
    // Ghost in_progress trip from 14h ago is ignored
    expect(
      FirebaseTripRepository.docToActiveTrip(
        'ghost-old',
        {
          'id': 'ghost-old',
          'bus_id': 'bus-1',
          'status': 'in_progress',
          'started_at': nowUtc.subtract(const Duration(hours: 14)).toIso8601String(),
        },
        nowUtc: nowUtc,
      ),
      isNull,
    );
    // Trip with ended_at set is ignored even if status lagged
    expect(
      FirebaseTripRepository.docToActiveTrip(
        'lag-ended',
        {
          'id': 'lag-ended',
          'bus_id': 'bus-1',
          'status': 'in_progress',
          'started_at': nowUtc.toIso8601String(),
          'ended_at': nowUtc.toIso8601String(),
        },
        nowUtc: nowUtc,
      ),
      isNull,
    );

    final tripRepo = _FakeRiderTripRepo();
    final telemetryRepo = _FakeTelemetryRepo();
    final controller = RiderController(
      user: const AppUser(
        id: 'stu-rec',
        email: 'rec@sapkal.edu.in',
        fullName: 'Recover Student',
        role: UserRole.student,
        schoolId: 'school-1',
      ),
      riderRepository: _FakeRiderRepo(
        const RiderProfile(
          userId: 'stu-rec',
          role: UserRole.student,
          fullName: 'Recover Student',
          schoolId: 'school-1',
          assignedBusId: 'bus-1',
        ),
        const {},
      ),
      tripRepository: tripRepo,
      telemetryRepository: telemetryRepo,
    );
    addTearDown(() async {
      controller.dispose();
      await tripRepo.close();
      await telemetryRepo.close();
    });

    await controller.initialize();
    final trip1 = ActiveTripSummary(
      tripId: 'trip-1',
      busId: 'bus-1',
      busNumber: 'BUS 1',
      routeId: 'route-1',
      routeName: 'Ashok Nagar',
      direction: TripDirection.homeToCollege,
      health: TelemetryHealth.live,
      lastFixAt: nowUtc,
    );
    tripRepo.tripsCtrl.add([trip1]);
    await Future<void>.delayed(Duration.zero);
    await controller.selectTrip(trip1);
    expect(controller.selectedTrip?.health, TelemetryHealth.live);

    // End trip-1 -> selectedTrip transitions to Ended
    tripRepo.tripsCtrl.add(const []);
    await Future<void>.delayed(Duration.zero);
    expect(controller.selectedTrip?.health, TelemetryHealth.ended);

    // Driver starts fresh trip-2 for the same bus -> selectedTrip promotes back to Live
    final trip2 = ActiveTripSummary(
      tripId: 'trip-2',
      busId: 'bus-1',
      busNumber: 'BUS 1',
      routeId: 'route-1',
      routeName: 'Ashok Nagar',
      direction: TripDirection.collegeToHome,
      health: TelemetryHealth.live,
      lastFixAt: DateTime.now().toUtc(),
    );
    tripRepo.tripsCtrl.add([trip2]);
    await Future<void>.delayed(Duration.zero);
    expect(controller.selectedTrip?.tripId, 'trip-2');
    expect(controller.selectedTrip?.health, TelemetryHealth.live);
  });

  testWidgets(
      'STUDENT and STAFF portals display ALL 13 school routes alongside assigned routes & buses',
      (tester) async {
    const staffUser = AppUser(
      id: 'stf-1',
      email: 'staff@sapkal.edu.in',
      fullName: 'Meera Staff',
      role: UserRole.staff,
      schoolId: 'school-1',
    );
    final all13Routes = [
      for (var i = 1; i <= 13; i++)
        RouteSummary(
          id: 'route-$i',
          name: 'Campus Corridor $i',
          version: 1,
          stops: [
            BusStopItem(
              stopId: 'stop-$i-1',
              name: 'Stop $i A',
              latitude: 20.0 + i * 0.001,
              longitude: 73.75,
              sequenceOrder: 1,
            ),
            BusStopItem(
              stopId: 'stop-$i-2',
              name: 'Sapkal College',
              latitude: 20.02,
              longitude: 73.79,
              sequenceOrder: 2,
            ),
          ],
        ),
    ];
    final only3Buses = [
      for (var i = 1; i <= 3; i++)
        CampusBusOverview(
          busId: 'bus-$i',
          busNumber: 'BUS $i',
          schoolId: 'school-1',
          status: 'active',
          assignedRouteId: 'route-$i',
          assignedRouteName: 'Campus Corridor $i',
          stops: all13Routes[i - 1].stops,
        ),
    ];
    final riderRepo = _FakeRiderRepo(
      const RiderProfile(
        userId: 'stf-1',
        role: UserRole.staff,
        fullName: 'Meera Staff',
        schoolId: 'school-1',
        assignedBusId: 'bus-1',
        assignedBusNumber: 'BUS 1',
        assignedRouteId: 'route-1',
        assignedRouteName: 'Campus Corridor 1',
      ),
      {for (final r in all13Routes) r.id: r},
      campusBuses: only3Buses,
      campusRoutes: all13Routes,
    );
    final tripRepo = _FakeRiderTripRepo();
    final telemetryRepo = _FakeTelemetryRepo();
    final authCtrl = AuthController(repository: _StubAuthRepo());
    addTearDown(() async {
      authCtrl.dispose();
      await tripRepo.close();
      await telemetryRepo.close();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: YbTheme.lightTheme,
        home: RiderShell(
          user: staffUser,
          authController: authCtrl,
          riderRepository: riderRepo,
          tripRepository: tripRepo,
          telemetryRepository: telemetryRepo,
          mapTileProvider: _OfflineTileProvider(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Routes (13)'), findsOneWidget);
    expect(find.text('13 routes · 3 buses'), findsOneWidget);

    await tester.tap(find.text('Routes (13)'));
    await tester.pumpAndSettle();

    expect(find.text('All Campus Routes'), findsOneWidget);
    expect(find.text('13 routes'), findsOneWidget);

    // Search detects unassigned route #13 cleanly
    await tester.enterText(find.byType(TextField), 'Corridor 13');
    await tester.pumpAndSettle();
    expect(find.text('Campus Corridor 13'), findsOneWidget);

    // Tapping an unassigned route opens its map & stops preview
    await tester.ensureVisible(find.text('Campus Corridor 13'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Campus Corridor 13'));
    await tester.pumpAndSettle();
    expect(find.text('Stops (2)'), findsOneWidget);
  });

  test('RiderController initializes in parallel, reuses cached route from campus buses, and opens View Trip without waiting on slow OSRM',
      () async {
    const stops = [
      BusStopItem(
        stopId: 'stop-1',
        name: 'Bardan Phata',
        latitude: 20.02,
        longitude: 73.72,
        sequenceOrder: 1,
      ),
      BusStopItem(
        stopId: 'stop-2',
        name: 'Sapkal College',
        latitude: 20.03,
        longitude: 73.75,
        sequenceOrder: 2,
      ),
    ];

    var routeFetchCount = 0;
    final repo = _CountingRiderRepo(
      profile: const RiderProfile(
        userId: 'stu-fast',
        role: UserRole.student,
        fullName: 'Fast Student',
        schoolId: 'school-1',
        assignedBusId: 'bus-1',
        assignedRouteId: 'route-1',
        pickupStopId: 'stop-1',
      ),
      campusBuses: const [
        CampusBusOverview(
          busId: 'bus-1',
          busNumber: 'BUS 1',
          schoolId: 'school-1',
          status: 'active',
          assignedRouteId: 'route-1',
          assignedRouteName: 'Ashok Nagar',
          stops: stops,
        ),
      ],
      onFetchRoute: () => routeFetchCount++,
    );
    final tripRepo = _FakeRiderTripRepo();
    final telemetryRepo = _FakeTelemetryRepo();
    final hangingOsrm = _SlowHangingRoutingService();

    final controller = RiderController(
      user: const AppUser(
        id: 'stu-fast',
        email: 'fast@sapkal.edu.in',
        fullName: 'Fast Student',
        role: UserRole.student,
        schoolId: 'school-1',
      ),
      riderRepository: repo,
      tripRepository: tripRepo,
      telemetryRepository: telemetryRepo,
      geometryService: hangingOsrm,
    );
    addTearDown(() async {
      controller.dispose();
      await tripRepo.close();
      await telemetryRepo.close();
    });

    await controller.initialize();
    expect(controller.isLoading, isFalse);
    expect(controller.assignedRoute?.id, 'route-1');
    expect(routeFetchCount, 0);

    await controller.selectTrip(
      const ActiveTripSummary(
        tripId: 'trip-fast-1',
        busId: 'bus-1',
        busNumber: 'BUS 1',
        routeId: 'route-1',
        routeName: 'Ashok Nagar',
        direction: TripDirection.homeToCollege,
        health: TelemetryHealth.live,
      ),
    );
    expect(controller.routePolyline.length, 2);
    expect(controller.timeline.length, 2);
  });
}

class _CountingRiderRepo implements RiderRepository {
  _CountingRiderRepo({
    required this.profile,
    required this.campusBuses,
    required this.onFetchRoute,
  });

  final RiderProfile profile;
  final List<CampusBusOverview> campusBuses;
  final VoidCallback onFetchRoute;

  @override
  Future<RiderProfile?> fetchRiderProfile(AppUser user) async => profile;

  @override
  Future<List<CampusBusOverview>> fetchCampusOverview(String schoolId) async => campusBuses;

  @override
  Future<List<RouteSummary>> fetchCampusRoutes(String schoolId) async => const [];

  @override
  Future<RouteSummary?> fetchRouteById(String routeId) async {
    onFetchRoute();
    return null;
  }
}

class _SlowHangingRoutingService extends RoutingGeometryService {
  @override
  Future<DirectionRouteGeometry> fetchDirectionalGeometry({
    required RouteSummary route,
    required TripDirection direction,
    bool forceRefresh = false,
  }) {
    return Completer<DirectionRouteGeometry>().future;
  }
}
