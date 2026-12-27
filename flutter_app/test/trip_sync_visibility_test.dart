import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yellowbird/core/models/domain_models.dart';
import 'package:yellowbird/core/services/firebase_trip_repository.dart';
import 'package:yellowbird/core/services/service_contracts.dart';
import 'package:yellowbird/features/auth/auth_controller.dart';
import 'package:yellowbird/features/auth/login_screen.dart';
import 'package:yellowbird/features/rider/rider_controller.dart';
import 'package:yellowbird/features/rider/rider_home_tab.dart';

class _MockAuthRepo implements AuthRepository {
  @override
  Stream<AppUser?> get sessionStream => const Stream.empty();
  @override
  Stream<AppUser?> watchUserSession(String uid) => const Stream.empty();
  @override
  Future<AppUser> signIn({required String email, required String password}) =>
      throw UnimplementedError();
  @override
  Future<void> sendPasswordReset(String email) async {}
  @override
  Future<AppUser?> verifyActiveSession() async => null;
  @override
  Future<void> signOut() async {}
}

class _StubRiderRepo implements RiderRepository {
  _StubRiderRepo(this.profile, this.routes);
  final RiderProfile profile;
  final List<RouteSummary> routes;

  @override
  Future<RiderProfile?> fetchRiderProfile(AppUser user) async => profile;
  @override
  Future<RouteSummary?> fetchRouteById(String routeId) async =>
      routes.where((r) => r.id == routeId).firstOrNull;
  @override
  Future<List<CampusBusOverview>> fetchCampusOverview(String schoolId) async => const [];
  @override
  Future<List<RouteSummary>> fetchCampusRoutes(String schoolId) async => routes;
}

class _StubTripRepo implements TripRepository {
  final StreamController<List<ActiveTripSummary>> tripsCtrl =
      StreamController<List<ActiveTripSummary>>.broadcast();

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
  }) =>
      throw UnimplementedError();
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
  Stream<List<StopProgressItem>> watchTripStopTimeline(String tripId) => const Stream.empty();
}

void main() {
  testWidgets('LoginScreen removes SKH Transit header and places Powered by YellowBird at bottom',
      (tester) async {
    final auth = AuthController(repository: _MockAuthRepo());
    addTearDown(auth.dispose);

    await tester.pumpWidget(MaterialApp(home: LoginScreen(authController: auth)));
    await tester.pump();

    expect(find.bySemanticsLabel('Sapkal Knowledge Hub'), findsOneWidget);
    expect(find.textContaining('SKH'), findsNothing);
    expect(find.textContaining('Transit'), findsNothing);
    expect(find.text('Powered by YellowBird'), findsOneWidget);

    final loginY = tester.getCenter(find.text('Login')).dy;
    final footerY = tester.getCenter(find.text('Powered by YellowBird')).dy;
    expect(footerY, greaterThan(loginY));
  });

  test('liveBusDocToActiveTrip converts active live_buses packet and rejects ended packet', () {
    final nowUtc = DateTime.now().toUtc();
    final active = FirebaseTripRepository.liveBusDocToActiveTrip(
      'bus-4',
      {
        'bus_id': 'bus-4',
        'bus_number': 'Bus 4',
        'trip_id': 'trip-live-4',
        'route_id': 'route-ashok',
        'route_name': 'Ashok Nagar Route',
        'direction': 'HOME_TO_COLLEGE',
        'school_id': 'school-1',
        'status': 'in_progress',
        'service_state': 'active',
        'latitude': 19.95,
        'longitude': 73.60,
        'updated_at_ms': nowUtc.millisecondsSinceEpoch,
      },
      nowUtc: nowUtc,
    );
    expect(active, isNotNull);
    expect(active!.tripId, 'trip-live-4');
    expect(active.busNumber, 'Bus 4');
    expect(active.routeId, 'route-ashok');

    final ended = FirebaseTripRepository.liveBusDocToActiveTrip(
      'bus-4',
      {
        'bus_id': 'bus-4',
        'status': 'completed',
        'event_type': 'TRIP_ENDED',
        'service_state': 'stopped',
        'updated_at_ms': nowUtc.millisecondsSinceEpoch,
      },
      nowUtc: nowUtc,
    );
    expect(ended, isNull);
  });

  testWidgets('Student portal shows live trip hero and Track bus button when driver starts on assigned route',
      (tester) async {
    const user = AppUser(
      id: 'stu-user-1',
      email: 'student@skh.edu',
      fullName: 'Student One',
      role: UserRole.student,
      schoolId: 'school-1',
    );
    const route = RouteSummary(
      id: 'route-ashok',
      name: 'Ashok Nagar Route',
      version: 1,
      stops: [
        BusStopItem(
          stopId: 'stop-1',
          name: 'Ashok Nagar',
          latitude: 19.99,
          longitude: 73.78,
          sequenceOrder: 0,
        ),
      ],
    );
    const profile = RiderProfile(
      userId: 'stu-user-1',
      role: UserRole.student,
      fullName: 'Student One',
      schoolId: 'school-1',
      assignedRouteId: 'route-ashok',
      assignedRouteName: 'Ashok Nagar Route',
    );
    final tripRepo = _StubTripRepo();
    final controller = RiderController(
      user: user,
      riderRepository: _StubRiderRepo(profile, [route]),
      tripRepository: tripRepo,
    );
    addTearDown(() async {
      controller.dispose();
      await tripRepo.tripsCtrl.close();
    });

    await controller.initialize();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: controller,
            builder: (context, _) => RiderHomeTab(
              controller: controller,
              onSelectTrip: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Live (0)'), findsOneWidget);

    tripRepo.tripsCtrl.add([
      ActiveTripSummary(
        tripId: 'trip-1',
        busId: 'bus-4',
        busNumber: 'Bus 4',
        routeId: 'route-ashok',
        routeName: 'Ashok Nagar Route',
        direction: TripDirection.homeToCollege,
        health: TelemetryHealth.live,
        schoolId: 'school-1',
        startedAt: DateTime.now().toUtc(),
      ),
    ]);
    await tester.pump();
    await tester.pump();

    expect(find.text('Live (1)'), findsOneWidget);
    expect(find.text('Track bus'), findsOneWidget);
  });
}
