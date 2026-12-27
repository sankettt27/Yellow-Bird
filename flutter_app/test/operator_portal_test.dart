import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yellowbird/core/models/domain_models.dart';
import 'package:yellowbird/core/services/firebase_operator_repository.dart';
import 'package:yellowbird/core/services/service_contracts.dart';
import 'package:yellowbird/core/theme/yb_theme.dart';
import 'package:yellowbird/features/auth/auth_controller.dart';
import 'package:yellowbird/features/operator/operator_controller.dart';
import 'package:yellowbird/features/operator/operator_shell.dart';

class _StubAuthRepository implements AuthRepository {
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

class _FakeOperatorRepository implements OperatorRepository {
  _FakeOperatorRepository(this.workspace);

  OperatorWorkspace? workspace;
  final List<({String? busId, String? routeId})> assignmentCalls = [];

  @override
  Future<OperatorWorkspace?> fetchOperatorWorkspace(AppUser user) async => workspace;

  @override
  Future<List<BusInfo>> fetchAuthorizedBuses(String userId) async =>
      workspace?.authorizedBuses ?? const [];

  @override
  Future<List<RouteSummary>> fetchAuthorizedRoutes(String userId) async =>
      workspace?.authorizedRoutes ?? const [];

  @override
  Future<OperatorWorkspace?> selectDriverAssignment({
    required String userId,
    String? busId,
    String? routeId,
  }) async {
    assignmentCalls.add((busId: busId, routeId: routeId));
    final current = workspace;
    if (current == null) return null;
    var selectedBus = current.assignedBus;
    if (busId != null) {
      for (final b in current.authorizedBuses) {
        if (b.id == busId) {
          selectedBus = b;
          break;
        }
      }
    }
    if (selectedBus != null && routeId != null) {
      selectedBus = BusInfo(
        id: selectedBus.id,
        busNumber: selectedBus.busNumber,
        schoolId: selectedBus.schoolId,
        registrationNumber: selectedBus.registrationNumber,
        model: selectedBus.model,
        assignedRouteId: routeId,
        routeName: selectedBus.routeName,
        capacity: selectedBus.capacity,
        status: selectedBus.status,
      );
    }
    final next = OperatorWorkspace(
      profile: OperatorProfileInfo(
        id: current.profile.id,
        userId: current.profile.userId,
        assignedBusId: selectedBus?.id,
        licenseNumber: current.profile.licenseNumber,
      ),
      assignedBus: selectedBus,
      authorizedBuses: current.authorizedBuses,
      authorizedRoutes: current.authorizedRoutes,
      passengers: current.passengers,
      parentUserIds: current.parentUserIds,
    );
    workspace = next;
    return next;
  }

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

class _FakeTripRepository implements TripRepository {
  _FakeTripRepository({Stream<List<ActiveTripSummary>>? schoolTripsStream})
      : _schoolTripsStream = schoolTripsStream ?? const Stream.empty();

  final Stream<List<ActiveTripSummary>> _schoolTripsStream;
  ActiveTripSummary? activeTrip;
  int startCalls = 0;
  int endCalls = 0;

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
    startCalls++;
    final created = ActiveTripSummary(
      tripId: 'trip-$startCalls',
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
    );
    activeTrip = created;
    return created;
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
  Future<void> endTrip(String tripId, {String? busIdHint}) async {
    endCalls++;
    activeTrip = null;
  }

  @override
  Stream<List<ActiveTripSummary>> watchSchoolActiveTrips(String schoolId) => _schoolTripsStream;

  @override
  Stream<List<StopProgressItem>> watchTripStopTimeline(String tripId) => const Stream.empty();
}

OperatorWorkspace _buildSampleWorkspace({bool activeRoute = true}) {
  const bus1 = BusInfo(
    id: 'bus-1',
    busNumber: 'MH-15-YB-101',
    schoolId: 'school-1',
    registrationNumber: 'MH-15-AB-1010',
    model: 'Tata Starbus',
    capacity: 42,
    assignedRouteId: 'route-1',
    routeName: 'Bardan Phata Express',
    status: 'active',
  );
  const bus2 = BusInfo(
    id: 'bus-2',
    busNumber: 'MH-15-YB-202',
    schoolId: 'school-1',
    assignedRouteId: 'route-2',
    routeName: 'Nashik Road Express',
    status: 'active',
  );
  final route1 = RouteSummary(
    id: 'route-1',
    name: 'Bardan Phata Express',
    version: 2,
    isActive: activeRoute,
    stops: const [
      BusStopItem(stopId: 's1', name: 'Bardan Phata', latitude: 19.99, longitude: 73.78, sequenceOrder: 1),
      BusStopItem(stopId: 's2', name: 'Ashok Nagar', latitude: 20.00, longitude: 73.79, sequenceOrder: 2),
      BusStopItem(stopId: 's3', name: 'College', latitude: 20.01, longitude: 73.81, sequenceOrder: 3),
    ],
  );
  const route2 = RouteSummary(
    id: 'route-2',
    name: 'Nashik Road Express',
    version: 1,
    isActive: true,
    stops: [
      BusStopItem(stopId: 's4', name: 'Nashik Road', latitude: 19.95, longitude: 73.83, sequenceOrder: 1),
      BusStopItem(stopId: 's5', name: 'College', latitude: 20.01, longitude: 73.81, sequenceOrder: 2),
    ],
  );

  return OperatorWorkspace(
    profile: const OperatorProfileInfo(
      id: 'drv-profile-1',
      userId: 'user-1',
      assignedBusId: 'bus-1',
      licenseNumber: 'MH15-2024001',
    ),
    assignedBus: bus1,
    authorizedBuses: const [bus1, bus2],
    authorizedRoutes: [route1, route2],
    passengers: const [
      PassengerManifestItem(
        studentId: 'stu-1',
        studentName: 'Aarav Kulkarni',
        className: 'SE',
        section: 'A',
        pickupStopName: 'Bardan Phata',
        dropStopName: 'Ashok Nagar',
        parentName: 'Meera Kulkarni',
        parentPhone: '+91 9876543210',
      ),
    ],
    parentUserIds: const ['parent-u-1'],
  );
}

void main() {
  test('FirebaseOperatorRepository.parseOperatorView maps driver_views JSON faithfully', () {
    final parsed = FirebaseOperatorRepository.parseOperatorView('coord-1', {
      'driver': {'id': 'd-9', 'user_id': 'coord-1', 'assigned_bus_id': 'b-9'},
      'bus': {
        'id': 'b-9',
        'school_id': 'sch-1',
        'bus_number': 'MH-15-99',
        'registration_number': 'MH15XY99',
        'capacity': 40,
        'assigned_route_id': 'r-9',
        'status': 'active',
      },
      'route': {
        'id': 'r-9',
        'name': 'Makhmalabad Loop',
        'stops': [
          {'stop_id': 'st-2', 'name': 'College', 'latitude': 20.01, 'longitude': 73.81, 'sequence_order': 2},
          {'stop_id': 'st-1', 'name': 'Makhmalabad Naka', 'latitude': 20.02, 'longitude': 73.79, 'sequence_order': 1},
        ],
      },
      'connections': {
        'students': [
          {
            'student_id': 'st-100',
            'student_name': 'Sneha Joshi',
            'class_name': 'TE',
            'pickup_stop_name': 'Makhmalabad Naka',
            'parent_name': 'Rajesh Joshi',
            'parent_phone': '9988776655',
          },
        ],
      },
      'parent_user_ids': ['pu-1'],
    });

    expect(parsed.assignedBus?.busNumber, 'MH-15-99');
    expect(parsed.authorizedRoutes.single.orderedStopsFor(TripDirection.homeToCollege).first.name,
        'Makhmalabad Naka');
    expect(parsed.authorizedRoutes.single.orderedStopsFor(TripDirection.collegeToHome).first.name,
        'College');
    expect(parsed.passengers.single.studentName, 'Sneha Joshi');
    expect(parsed.parentUserIds, ['pu-1']);
  });

  testWidgets('BUS_COORDINATOR shares Bus & Passengers portal with Coordinator Tools and cannot start Driver trip',
      (tester) async {
    final opRepo = _FakeOperatorRepository(_buildSampleWorkspace());
    final tripRepo = _FakeTripRepository();
    final authController = AuthController(repository: _StubAuthRepository());
    addTearDown(authController.dispose);

    const coordinator = AppUser(
      id: 'coord-1',
      email: 'coord@sapkal.edu.in',
      fullName: 'Vikram Shinde',
      role: UserRole.busCoordinator,
      schoolId: 'school-1',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: YbTheme.lightTheme,
        home: OperatorShell(
          user: coordinator,
          authController: authController,
          operatorRepository: opRepo,
          tripRepository: tripRepo,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('COORDINATOR'), findsOneWidget);
    expect(find.text('Route workspace'), findsOneWidget);
    expect(find.text('Open Live Route Builder'), findsOneWidget);
    expect(find.text('MH-15-YB-101'), findsOneWidget);
    expect(find.text('Vehicle & route'), findsOneWidget);
    expect(find.text('Set up trip'), findsNothing);
    expect(find.text('Start trip'), findsNothing);

    await tester.tap(find.text('Passengers'));
    await tester.pumpAndSettle();

    expect(find.text('Aarav Kulkarni'), findsOneWidget);
    expect(find.text('1 riders'), findsOneWidget);
    expect(find.text('Bardan Phata'), findsOneWidget);
  });

  testWidgets('DRIVER selects direction, starts trip after confirmation, and ends active trip',
      (tester) async {
    final opRepo = _FakeOperatorRepository(_buildSampleWorkspace());
    final tripRepo = _FakeTripRepository();
    final authController = AuthController(repository: _StubAuthRepository());
    addTearDown(authController.dispose);

    const driver = AppUser(
      id: 'drv-1',
      email: 'driver@sapkal.edu.in',
      fullName: 'Ramesh Pawar',
      role: UserRole.driver,
      schoolId: 'school-1',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: YbTheme.lightTheme,
        home: OperatorShell(
          user: driver,
          authController: authController,
          operatorRepository: opRepo,
          tripRepository: tripRepo,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('OFF DUTY'), findsOneWidget);
    expect(find.text('Coordinator Tools'), findsNothing);
    await tester.tap(find.text('Set up trip'));
    await tester.pumpAndSettle();

    final verticalScroll =
        find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).last;
    await tester.scrollUntilVisible(find.text('Bardan Phata -> College'), 200, scrollable: verticalScroll);
    await tester.ensureVisible(find.text('Bardan Phata -> College'));
    await tester.pumpAndSettle();
    expect(find.text('Bardan Phata -> College'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('College to Home'), 200, scrollable: verticalScroll);
    await tester.ensureVisible(find.text('College to Home'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('College to Home'));
    await tester.pumpAndSettle();
    expect(find.text('College -> Bardan Phata'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('Start trip'), 200, scrollable: verticalScroll);
    await tester.ensureVisible(find.text('Start trip'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start trip'));
    await tester.pumpAndSettle();

    // Verify cancelling confirmation sheet leaves direction editable and starts 0 trips
    expect(find.text('Ready to start your trip?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tripRepo.startCalls, 0);

    // Repeat and confirm to enter active mode
    await tester.tap(find.text('Start trip'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm & Start'));
    await tester.pumpAndSettle();

    expect(tripRepo.startCalls, 1);
    expect(find.text('ON TRIP'), findsOneWidget);
    expect(find.text('Bus MH-15-YB-101'), findsWidgets);

    await tester.scrollUntilVisible(find.text('End Trip'), 200, scrollable: verticalScroll);
    await tester.ensureVisible(find.text('End Trip'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('End Trip'));
    await tester.pumpAndSettle();
    expect(find.text('End Current Trip?'), findsOneWidget);
    await tester.tap(find.text('Yes, End Trip'));
    await tester.pumpAndSettle();

    expect(tripRepo.endCalls, 1);
    expect(find.text('OFF DUTY'), findsOneWidget);
  });

  testWidgets('DRIVER resumes existing in-progress trip to prevent duplicate active trips',
      (tester) async {
    final opRepo = _FakeOperatorRepository(_buildSampleWorkspace());
    final tripRepo = _FakeTripRepository()
      ..activeTrip = ActiveTripSummary(
        tripId: 'existing-trip-99',
        busId: 'bus-1',
        busNumber: 'MH-15-YB-101',
        routeId: 'route-1',
        routeName: 'Bardan Phata Express',
        direction: TripDirection.collegeToHome,
        health: TelemetryHealth.live,
        startedAt: DateTime.now().toUtc().subtract(const Duration(minutes: 4)),
      );
    final authController = AuthController(repository: _StubAuthRepository());
    addTearDown(authController.dispose);

    const driver = AppUser(
      id: 'drv-1',
      email: 'driver@sapkal.edu.in',
      fullName: 'Ramesh Pawar',
      role: UserRole.driver,
      schoolId: 'school-1',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: YbTheme.lightTheme,
        home: OperatorShell(
          user: driver,
          authController: authController,
          operatorRepository: opRepo,
          tripRepository: tripRepo,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('ON TRIP'), findsOneWidget);
    expect(find.text('Start Trip'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('End Trip'),
      200,
      scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).last,
    );
    expect(find.text('End Trip'), findsOneWidget);
  });

  testWidgets('DRIVER without an approved active route cannot start trip', (tester) async {
    final base = _buildSampleWorkspace(activeRoute: false);
    final opRepo = _FakeOperatorRepository(
      OperatorWorkspace(
        profile: base.profile,
        assignedBus: base.assignedBus,
        authorizedBuses: const [],
        authorizedRoutes: [base.authorizedRoutes.first], // activeRoute is false
        passengers: base.passengers,
      ),
    );
    final workspaceWithBus = OperatorWorkspace(
      profile: base.profile,
      assignedBus: base.assignedBus,
      authorizedBuses: [base.authorizedBuses.first],
      authorizedRoutes: [base.authorizedRoutes.first],
      passengers: base.passengers,
    );
    opRepo.workspace = workspaceWithBus;

    final tripRepo = _FakeTripRepository();
    final authController = AuthController(repository: _StubAuthRepository());
    addTearDown(authController.dispose);

    const driver = AppUser(
      id: 'drv-1',
      email: 'driver@sapkal.edu.in',
      fullName: 'Ramesh Pawar',
      role: UserRole.driver,
      schoolId: 'school-1',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: YbTheme.lightTheme,
        home: OperatorShell(
          user: driver,
          authController: authController,
          operatorRepository: opRepo,
          tripRepository: tripRepo,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Set up trip'));
    await tester.pumpAndSettle();

    expect(find.text('No approved route selected'), findsOneWidget);
    expect(find.text('No approved active route is configured for this bus.'), findsOneWidget);
  });

  test('FirebaseOperatorRepository loads BUS_COORDINATOR workspace from /coordinators/me without failing on Firestore coordinator_views',
      () async {
    SharedPreferences.setMockInitialValues({'yb_access_token': 'backend-jwt-token'});
    final repo = FirebaseOperatorRepository(
      httpClient: MockClient((req) async {
        expect(req.url.path, '/api/v1/coordinators/me');
        expect(req.headers['Authorization'], 'Bearer backend-jwt-token');
        return http.Response(
          jsonEncode({
            'driver': {'id': 'c-1', 'user_id': 'c-1', 'assigned_bus_id': 'b-1'},
            'bus': {
              'id': 'b-1',
              'school_id': 'sch-1',
              'bus_number': 'MH-15-YB-77',
              'assigned_route_id': 'r-1',
              'status': 'active',
            },
            'route': {
              'id': 'r-1',
              'name': 'Bardan Phata',
              'stops': [
                {'stop_id': 's1', 'name': 'Bardan Phata', 'latitude': 19.99, 'longitude': 73.78, 'sequence_order': 1},
              ],
            },
            'connections': {'driver_name': 'teja', 'bus_number': 'MH-15-YB-77'},
          }),
          200,
        );
      }),
    );

    const coordinator = AppUser(
      id: 'c-1',
      email: 'teja@skh.edu',
      fullName: 'teja',
      role: UserRole.busCoordinator,
      schoolId: 'sch-1',
    );
    final workspace = await repo.fetchOperatorWorkspace(coordinator);
    expect(workspace?.assignedBus?.busNumber, 'MH-15-YB-77');
    expect(workspace?.authorizedRoutes.single.name, 'Bardan Phata');
  });

  testWidgets('Driver searches & selects active-only bus and Select Route, syncing Admin simultaneously',
      (tester) async {
    final base = _buildSampleWorkspace();
    const inactiveBus = BusInfo(
      id: 'bus-inactive',
      busNumber: 'MH-15-OFF-999',
      schoolId: 'school-1',
      status: 'inactive',
    );
    final opRepo = _FakeOperatorRepository(
      OperatorWorkspace(
        profile: base.profile,
        assignedBus: base.assignedBus,
        authorizedBuses: [...base.authorizedBuses, inactiveBus],
        authorizedRoutes: base.authorizedRoutes,
        passengers: base.passengers,
        parentUserIds: base.parentUserIds,
      ),
    );
    final tripRepo = _FakeTripRepository();
    final authController = AuthController(repository: _StubAuthRepository());
    addTearDown(authController.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: YbTheme.lightTheme,
        home: OperatorShell(
          user: const AppUser(
            id: 'drv-1',
            email: 'driver@sapkal.edu.in',
            fullName: 'Ramesh Patil',
            role: UserRole.driver,
            schoolId: 'school-1',
          ),
          authController: authController,
          operatorRepository: opRepo,
          tripRepository: tripRepo,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Set up trip'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Bus MH-15-YB-101'));
    await tester.pumpAndSettle();

    expect(find.text('Select Active Bus'), findsOneWidget);
    // Inactive bus must never appear in selectable active buses
    expect(find.text('MH-15-OFF-999'), findsNothing);

    await tester.enterText(find.byKey(const ValueKey<String>('driver_bus_search_input')), '202');
    await tester.pumpAndSettle();
    expect(find.text('Bus MH-15-YB-202'), findsOneWidget);
    expect(find.text('Bus MH-15-YB-101'), findsNothing);

    await tester.tap(find.text('Bus MH-15-YB-202'));
    await tester.pumpAndSettle();
    expect(opRepo.assignmentCalls.any((c) => c.busId == 'bus-2'), isTrue);

    await tester.tap(find.text('Nashik Road Express'));
    await tester.pumpAndSettle();
    expect(find.text('Select Route'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey<String>('driver_route_search_input')), 'Bardan');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bardan Phata Express'));
    await tester.pumpAndSettle();
    expect(
      opRepo.assignmentCalls.any((c) => c.busId == 'bus-2' && c.routeId == 'route-1'),
      isTrue,
    );
  });

  test('Driver startTrip transitions immediately without blocking on slow native startService', () async {
    final opRepo = _FakeOperatorRepository(_buildSampleWorkspace());
    final tripRepo = _FakeTripRepository();
    final slowBridge = _SlowNativeStartBridge();
    final controller = OperatorController(
      user: const AppUser(
        id: 'drv-1',
        email: 'driver@sapkal.edu.in',
        fullName: 'Ramesh Pawar',
        role: UserRole.driver,
        schoolId: 'school-1',
      ),
      operatorRepository: opRepo,
      tripRepository: tripRepo,
      backgroundGpsBridge: slowBridge,
    );
    addTearDown(controller.dispose);

    await controller.loadWorkspace();
    final started = await controller.startTrip().timeout(const Duration(seconds: 2));
    expect(started, isTrue);
    expect(controller.isOnTrip, isTrue);
    expect(controller.isMutatingTrip, isFalse);

    final ended = await controller.endTrip().timeout(const Duration(seconds: 2));
    expect(ended, isTrue);
    expect(controller.isOnTrip, isFalse);
    expect(controller.isMutatingTrip, isFalse);
  });

  test('DRIVER cannot select or start a route while another driver has an active trip on it, and unlocks after trip ends',
      () async {
    final opRepo = _FakeOperatorRepository(_buildSampleWorkspace());
    final activeTripsStream = StreamController<List<ActiveTripSummary>>.broadcast();
    addTearDown(activeTripsStream.close);
    final tripRepo = _FakeTripRepository(schoolTripsStream: activeTripsStream.stream);

    const driver2 = AppUser(
      id: 'drv-2',
      email: 'driver2@sapkal.edu.in',
      fullName: 'Suresh Jadhav',
      role: UserRole.driver,
      schoolId: 'school-1',
    );

    final controller = OperatorController(
      user: driver2,
      operatorRepository: opRepo,
      tripRepository: tripRepo,
    );
    addTearDown(controller.dispose);

    await controller.loadWorkspace();
    // Idle route can be selected by any driver before any trip starts.
    await controller.selectRoute('route-2');
    expect(controller.selectedRoute?.id, 'route-2');
    await controller.selectRoute('route-1');
    expect(controller.selectedRoute?.id, 'route-1');
    expect(controller.canStartTrip, isTrue);

    // Another driver (drv-1) starts an active trip on route-1.
    activeTripsStream.add([
      ActiveTripSummary(
        tripId: 'other-trip-1',
        busId: 'bus-1',
        busNumber: 'MH-15-YB-101',
        routeId: 'route-1',
        routeName: 'Bardan Phata Express',
        direction: TripDirection.homeToCollege,
        health: TelemetryHealth.live,
        schoolId: 'school-1',
        driverId: 'other-drv-profile',
        driverUserId: 'drv-1',
        startedAt: DateTime.now().toUtc(),
      ),
    ]);
    await Future<void>.delayed(Duration.zero);

    // Route-1 is now locked and pre-trip validation blocks starting on it.
    expect(controller.isRouteLockedByAnotherDriver('route-1'), isTrue);
    expect(controller.canStartTrip, isFalse);
    expect(controller.preTripValidationError, contains('active trip'));

    // Switching back to route-2 works, then trying to select locked route-1 fails.
    await controller.selectRoute('route-2');
    expect(controller.selectedRoute?.id, 'route-2');
    expect(controller.canStartTrip, isTrue);

    await controller.selectRoute('route-1');
    expect(controller.selectedRoute?.id, 'route-2');
    expect(controller.actionError, contains('active trip'));

    // Once drv-1 ends the trip on route-1, route-1 becomes selectable again.
    activeTripsStream.add(const []);
    await Future<void>.delayed(Duration.zero);

    expect(controller.isRouteLockedByAnotherDriver('route-1'), isFalse);
    await controller.selectRoute('route-1');
    expect(controller.selectedRoute?.id, 'route-1');
    expect(controller.canStartTrip, isTrue);
  });

  testWidgets('Select Route picker shows active-trip lock badge and disables route in trip',
      (tester) async {
    final opRepo = _FakeOperatorRepository(_buildSampleWorkspace());
    final activeTripsStream = StreamController<List<ActiveTripSummary>>.broadcast();
    addTearDown(activeTripsStream.close);
    final tripRepo = _FakeTripRepository(schoolTripsStream: activeTripsStream.stream);
    final authController = AuthController(repository: _StubAuthRepository());
    addTearDown(authController.dispose);

    const driver2 = AppUser(
      id: 'drv-2',
      email: 'driver2@sapkal.edu.in',
      fullName: 'Suresh Jadhav',
      role: UserRole.driver,
      schoolId: 'school-1',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: YbTheme.lightTheme,
        home: OperatorShell(
          user: driver2,
          authController: authController,
          operatorRepository: opRepo,
          tripRepository: tripRepo,
        ),
      ),
    );
    await tester.pumpAndSettle();

    activeTripsStream.add([
      ActiveTripSummary(
        tripId: 'other-trip-2',
        busId: 'bus-1',
        busNumber: 'MH-15-YB-101',
        routeId: 'route-1',
        routeName: 'Bardan Phata Express',
        direction: TripDirection.homeToCollege,
        health: TelemetryHealth.live,
        schoolId: 'school-1',
        driverId: 'other-drv-profile',
        driverUserId: 'drv-1',
        startedAt: DateTime.now().toUtc(),
      ),
    ]);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Set up trip'));
    await tester.pumpAndSettle();

    // Open Select Route picker
    await tester.tap(find.text('Bardan Phata Express'));
    await tester.pumpAndSettle();

    expect(find.text('In trip'), findsOneWidget);
    expect(find.text('Active trip • Bus MH-15-YB-101'), findsOneWidget);

    // Tapping locked route-1 stays on picker; tapping idle route-2 selects and returns to summary.
    await tester.tap(find.text('Bardan Phata Express'));
    await tester.pumpAndSettle();
    expect(find.text('Select Route'), findsOneWidget);

    await tester.tap(find.text('Nashik Road Express'));
    await tester.pumpAndSettle();
    expect(find.text('Trip setup'), findsOneWidget);
    expect(find.text('Nashik Road Express'), findsOneWidget);
  });
}

class _SlowNativeStartBridge implements BackgroundGpsBridge {
  @override
  Future<TrackingPermissionsStatus> checkPermissionsStatus() async =>
      const TrackingPermissionsStatus(
        fineLocation: true,
        coarseLocation: true,
        backgroundLocation: true,
        notifications: true,
        batteryOptimizationIgnored: true,
        locationServicesEnabled: true,
        gpsProviderEnabled: true,
      );

  @override
  Future<TrackingPermissionsStatus> requestStartupPermissions() => checkPermissionsStatus();

  @override
  Future<TrackingPermissionsStatus> requestForegroundPermissions() => checkPermissionsStatus();

  @override
  Future<TrackingPermissionsStatus> requestBackgroundPermission() => checkPermissionsStatus();

  @override
  Future<TrackingPermissionsStatus> ensureDeviceLocationEnabled() => checkPermissionsStatus();

  @override
  Future<PreTripLocationFix?> acquireInitialGpsFix() async => PreTripLocationFix(
        latitude: 20.0085,
        longitude: 73.7530,
        accuracyMeters: 10.0,
        capturedAt: DateTime.utc(2026, 12, 24, 10, 0),
      );

  @override
  Future<void> openLocationSettings() async {}

  @override
  Future<void> openDeviceLocationSettings() async {}

  @override
  Future<void> openBatteryOptimizationSettings() async {}

  @override
  Future<NativeTrackingServiceStatus> startService({
    required String busId,
    required String tripId,
    required String driverId,
    required String driverUserId,
  }) =>
      Completer<NativeTrackingServiceStatus>().future;

  @override
  Future<NativeTrackingServiceStatus> stopService() async => const NativeTrackingServiceStatus();

  @override
  Future<void> updateAuthTokens() async {}

  @override
  Future<NativeTrackingServiceStatus> getServiceStatus() async =>
      const NativeTrackingServiceStatus();

  @override
  Stream<NativeTrackingServiceStatus> get statusStream => const Stream.empty();
}
