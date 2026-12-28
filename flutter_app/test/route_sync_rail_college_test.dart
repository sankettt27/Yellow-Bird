import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yellowbird/core/models/domain_models.dart';
import 'package:yellowbird/core/services/nashik_landmark_search_service.dart';
import 'package:yellowbird/core/services/routing_geometry_service.dart';
import 'package:yellowbird/core/services/service_contracts.dart';
import 'package:yellowbird/core/theme/yb_theme.dart';
import 'package:yellowbird/core/widgets/yb_widgets.dart';
import 'package:yellowbird/features/coordinator/map_stop_picker_screen.dart';
import 'package:yellowbird/features/operator/operator_controller.dart';
import 'package:yellowbird/features/rider/rider_controller.dart';
import 'package:yellowbird/features/rider/view_trip_screen.dart';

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

class _TestOperatorRepo implements OperatorRepository {
  _TestOperatorRepo(this.workspace);

  OperatorWorkspace workspace;

  @override
  Future<OperatorWorkspace?> fetchOperatorWorkspace(AppUser user) async => workspace;

  @override
  Future<List<BusInfo>> fetchAuthorizedBuses(String userId) async => workspace.authorizedBuses;

  @override
  Future<List<RouteSummary>> fetchAuthorizedRoutes(String userId) async => workspace.authorizedRoutes;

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
      workspace.authorizedRoutes.first;
}

class _TestTripRepo implements TripRepository {
  final StreamController<List<ActiveTripSummary>> tripsCtrl =
      StreamController<List<ActiveTripSummary>>.broadcast();
  final Map<String, List<StopProgressItem>> timelines = {};
  ActiveTripSummary? activeTrip;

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
    activeTrip = ActiveTripSummary(
      tripId: 'trip-1',
      busId: busId,
      busNumber: busNumber,
      routeId: routeId,
      routeName: routeName,
      direction: direction,
      health: TelemetryHealth.live,
      routeVersion: routeVersion,
      schoolId: schoolId,
      startedAt: DateTime.now().toUtc(),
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
    timelines[tripId] = timeline;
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
  Stream<List<ActiveTripSummary>> watchSchoolActiveTrips(String schoolId) => tripsCtrl.stream;

  @override
  Stream<List<StopProgressItem>> watchTripStopTimeline(String tripId) =>
      Stream.value(timelines[tripId] ?? const []);

  Future<void> close() => tripsCtrl.close();
}

class _TestRiderRepo implements RiderRepository {
  _TestRiderRepo(this.profile, this.routes, this.buses);

  final RiderProfile profile;
  final Map<String, RouteSummary> routes;
  final List<CampusBusOverview> buses;

  @override
  Future<RiderProfile?> fetchRiderProfile(AppUser user) async => profile;

  @override
  Future<RouteSummary?> fetchRouteById(String routeId) async => routes[routeId];

  @override
  Future<List<CampusBusOverview>> fetchCampusOverview(String schoolId) async => buses;

  @override
  Future<List<RouteSummary>> fetchCampusRoutes(String schoolId) async =>
      routes.values.toList(growable: false);
}

class _TestTelemetryRepo implements TelemetryRepository {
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

void main() {
  const stopsV1 = [
    BusStopItem(
      stopId: 's-1',
      name: 'Ashok nagar stop',
      latitude: 19.9975,
      longitude: 73.7898,
      sequenceOrder: 1,
    ),
    BusStopItem(
      stopId: 's-2',
      name: 'Police chauki',
      latitude: 20.0020,
      longitude: 73.7940,
      sequenceOrder: 2,
    ),
    BusStopItem(
      stopId: 's-3',
      name: 'College Campus',
      latitude: 19.9355,
      longitude: 73.5750,
      sequenceOrder: 3,
    ),
  ];

  const stopsV2 = [
    BusStopItem(
      stopId: 's-1b',
      name: 'Ashok nagar stop',
      latitude: 19.9975,
      longitude: 73.7898,
      sequenceOrder: 1,
    ),
    BusStopItem(
      stopId: 's-new',
      name: 'Gangapur Naka',
      latitude: 20.0050,
      longitude: 73.7800,
      sequenceOrder: 2,
    ),
    BusStopItem(
      stopId: 's-2b',
      name: 'Police chauki',
      latitude: 20.0020,
      longitude: 73.7940,
      sequenceOrder: 3,
    ),
    BusStopItem(
      stopId: 's-3b',
      name: 'College Campus',
      latitude: 19.9355,
      longitude: 73.5750,
      sequenceOrder: 4,
    ),
  ];

  test('computeStopRailStates highlights lines and advances bus between stops and at stop', () {
    final movingTimeline = [
      StopProgressItem(stop: stopsV1[0], travelSequence: 1, status: StopStatus.covered),
      StopProgressItem(stop: stopsV1[1], travelSequence: 2, status: StopStatus.upcoming),
      StopProgressItem(stop: stopsV1[2], travelSequence: 3, status: StopStatus.destination),
    ];

    final inactiveStates = computeStopRailStates(movingTimeline, isLiveTrip: false);
    expect(inactiveStates.any((s) => s.busAtNode || s.busOnIncomingSegment), isFalse);
    expect(inactiveStates.any((s) => s.topLineActive || s.bottomLineActive), isFalse);

    final movingStates = computeStopRailStates(movingTimeline, isLiveTrip: true);
    expect(movingStates[0].bottomLineActive, isTrue);
    expect(movingStates[0].busAtNode, isFalse);
    expect(movingStates[1].topLineActive, isTrue);
    expect(movingStates[1].busOnIncomingSegment, isTrue);
    expect(movingStates[2].topLineActive, isFalse);

    final atStopTimeline = [
      StopProgressItem(stop: stopsV1[0], travelSequence: 1, status: StopStatus.covered),
      StopProgressItem(stop: stopsV1[1], travelSequence: 2, status: StopStatus.atStop),
      StopProgressItem(stop: stopsV1[2], travelSequence: 3, status: StopStatus.destination),
    ];
    final atStopStates = computeStopRailStates(atStopTimeline, isLiveTrip: true);
    expect(atStopStates[0].bottomLineActive, isTrue);
    expect(atStopStates[1].topLineActive, isTrue);
    expect(atStopStates[1].busAtNode, isTrue);
    expect(atStopStates[1].busOnIncomingSegment, isFalse);
  });

  test('OperatorController.applyUpdatedRoute reconciles active trip timeline and geometry immediately', () async {
    const coord = AppUser(
      id: 'coord-1',
      email: 'coord@skh.edu',
      fullName: 'Coordinator One',
      role: UserRole.busCoordinator,
      schoolId: 'school-1',
    );
    const bus = BusInfo(
      id: 'bus-1',
      busNumber: 'BUS 1',
      schoolId: 'school-1',
      assignedRouteId: 'route-1',
      routeName: 'Ashok Nagar Route',
    );
    const routeV1 = RouteSummary(
      id: 'route-1',
      name: 'Ashok Nagar Route',
      version: 1,
      stops: stopsV1,
    );
    final repo = _TestOperatorRepo(
      const OperatorWorkspace(
        profile: OperatorProfileInfo(id: 'drv-1', userId: 'coord-1', assignedBusId: 'bus-1'),
        assignedBus: bus,
        authorizedBuses: [bus],
        authorizedRoutes: [routeV1],
      ),
    );
    final tripRepo = _TestTripRepo()
      ..activeTrip = ActiveTripSummary(
        tripId: 'trip-1',
        busId: 'bus-1',
        busNumber: 'BUS 1',
        routeId: 'route-1',
        routeName: 'Ashok Nagar Route',
        direction: TripDirection.homeToCollege,
        health: TelemetryHealth.live,
        startedAt: DateTime.now().toUtc(),
      )
      ..timelines['trip-1'] = [
        StopProgressItem(stop: stopsV1[0], travelSequence: 1, status: StopStatus.covered),
        StopProgressItem(stop: stopsV1[1], travelSequence: 2, status: StopStatus.upcoming),
        StopProgressItem(stop: stopsV1[2], travelSequence: 3, status: StopStatus.destination),
      ];

    final geometryService = RoutingGeometryService(
      httpClient: MockClient((_) async => http.Response('{"code":"NoRoute"}', 404)),
    );
    final controller = OperatorController(
      user: coord,
      operatorRepository: repo,
      tripRepository: tripRepo,
      geometryService: geometryService,
    );

    await controller.loadWorkspace();
    await controller.processTelemetrySample(
      latitude: stopsV1[0].latitude,
      longitude: stopsV1[0].longitude,
      accuracyMeters: 10,
      sampleTime: DateTime.now().toUtc(),
    );

    const routeV2 = RouteSummary(
      id: 'route-1',
      name: 'Ashok Nagar Express',
      version: 2,
      stops: stopsV2,
    );
    repo.workspace = const OperatorWorkspace(
      profile: OperatorProfileInfo(id: 'drv-1', userId: 'coord-1', assignedBusId: 'bus-1'),
      assignedBus: bus,
      authorizedBuses: [bus],
      authorizedRoutes: [routeV2],
    );
    controller.applyUpdatedRoute(routeV2);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(controller.selectedRoute?.name, 'Ashok Nagar Express');
    expect(controller.selectedRoute?.version, 2);
    expect(
      controller.stopTimeline.map((e) => e.stop.name).toList(),
      ['Ashok nagar stop', 'Gangapur Naka', 'Police chauki', 'College Campus'],
    );
    expect(controller.activeGeometry?.routeVersion, 2);
    expect(controller.activeGeometry?.points.length, 4);

    await tripRepo.close();
    controller.dispose();
  });

  testWidgets('ViewTripView renders college logo marker on map and moving bus rail in Stops tab', (tester) async {
    const student = AppUser(
      id: 'stu-1',
      email: 'student@skh.edu',
      fullName: 'Student One',
      role: UserRole.student,
      schoolId: 'school-1',
    );
    const routeV1 = RouteSummary(
      id: 'route-1',
      name: 'Ashok Nagar Route',
      version: 1,
      stops: stopsV1,
    );
    const busOverview = CampusBusOverview(
      busId: 'bus-1',
      busNumber: 'BUS 1',
      schoolId: 'school-1',
      status: 'on_trip',
      assignedRouteId: 'route-1',
      assignedRouteName: 'Ashok Nagar Route',
      routeVersion: 1,
      stops: stopsV1,
    );
    final trip = ActiveTripSummary(
      tripId: 'trip-1',
      busId: 'bus-1',
      busNumber: 'BUS 1',
      routeId: 'route-1',
      routeName: 'Ashok Nagar Route',
      direction: TripDirection.homeToCollege,
      health: TelemetryHealth.live,
      routeVersion: 1,
      schoolId: 'school-1',
      startedAt: DateTime.now().toUtc(),
      upcomingStopName: 'Police chauki',
    );
    final riderRepo = _TestRiderRepo(
      const RiderProfile(
        userId: 'stu-1',
        role: UserRole.student,
        fullName: 'Student One',
        schoolId: 'school-1',
        assignedBusId: 'bus-1',
        assignedBusNumber: 'BUS 1',
        assignedRouteId: 'route-1',
        assignedRouteName: 'Ashok Nagar Route',
        schoolName: 'Sapkal Knowledge Hub',
        schoolLatitude: 19.9355,
        schoolLongitude: 73.5750,
      ),
      {'route-1': routeV1},
      [busOverview],
    );
    final tripRepo = _TestTripRepo()
      ..timelines['trip-1'] = [
        StopProgressItem(stop: stopsV1[0], travelSequence: 1, status: StopStatus.covered),
        StopProgressItem(stop: stopsV1[1], travelSequence: 2, status: StopStatus.upcoming),
        StopProgressItem(stop: stopsV1[2], travelSequence: 3, status: StopStatus.destination),
      ];
    final telRepo = _TestTelemetryRepo()
      ..initial = BusTelemetrySnapshot(
        busId: 'bus-1',
        latitude: 19.9362,
        longitude: 73.5758,
        speedKmh: 28,
        heading: 90,
        accuracyMeters: 8,
        health: TelemetryHealth.live,
        recordedAt: DateTime.now().toUtc(),
      );
    final geometryService = RoutingGeometryService(
      httpClient: MockClient((_) async => http.Response('{"code":"NoRoute"}', 404)),
    );
    final controller = RiderController(
      user: student,
      riderRepository: riderRepo,
      tripRepository: tripRepo,
      telemetryRepository: telRepo,
      geometryService: geometryService,
    );

    await tester.runAsync(() async {
      await controller.initialize();
      tripRepo.tripsCtrl.add([trip]);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await controller.selectTrip(trip);
      await Future<void>.delayed(const Duration(milliseconds: 30));
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: YbTheme.lightTheme,
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: ViewTripView(
              controller: controller,
              tileProvider: _OfflineTileProvider(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // College logo marker & live bus symbol appear on the Map tab.
    expect(find.byKey(const ValueKey<String>('college_logo_map_marker')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('live_bus_symbol_marker')), findsOneWidget);

    // Switch to Stops tab and verify the moving bus badge sits on the vertical rail.
    await tester.tap(find.text('Stops (3)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byKey(const ValueKey<String>('yb-rail-bus-moving')), findsOneWidget);
    expect(find.byType(YbStopTimelineRailRow), findsNWidgets(3));

    controller.dispose();
    await tester.runAsync(() async {
      await tripRepo.close();
      await telRepo.close();
    });
  });

  testWidgets('MapStopPickerScreen displays the college logo marker at Sapkal campus', (tester) async {
    final opRepo = _TestOperatorRepo(
      const OperatorWorkspace(
        profile: OperatorProfileInfo(id: 'c-1', userId: 'coord-1', assignedBusId: 'bus-1'),
      ),
    );
    final searchService = NashikLandmarkSearchService(
      httpClient: MockClient((_) async => http.Response('[]', 200)),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: YbTheme.lightTheme,
        home: MapStopPickerScreen(
          existingStops: const [
            RouteDraftStop(
              localId: 'd-1',
              name: 'Ashok Nagar',
              latitude: 19.9975,
              longitude: 73.7898,
            ),
          ],
          operatorRepository: opRepo,
          searchService: searchService,
          initialCenter: const LatLng(19.9355, 73.5750),
          tileProvider: _OfflineTileProvider(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(
      find.byKey(const ValueKey<String>('coordinator_college_logo_marker')),
      findsOneWidget,
    );
  });

  test('RiderController updates stops and route polyline when coordinator updates route mid-trip', () async {
    const student = AppUser(
      id: 'stu-2',
      email: 'stu2@skh.edu',
      fullName: 'Student Two',
      role: UserRole.student,
      schoolId: 'school-1',
    );
    const routeV1 = RouteSummary(
      id: 'route-1',
      name: 'Ashok Nagar Route',
      version: 1,
      stops: stopsV1,
    );
    const busOverview = CampusBusOverview(
      busId: 'bus-1',
      busNumber: 'BUS 1',
      schoolId: 'school-1',
      status: 'on_trip',
      assignedRouteId: 'route-1',
      assignedRouteName: 'Ashok Nagar Route',
      routeVersion: 1,
      stops: stopsV1,
    );
    final trip = ActiveTripSummary(
      tripId: 'trip-2',
      busId: 'bus-1',
      busNumber: 'BUS 1',
      routeId: 'route-1',
      routeName: 'Ashok Nagar Route',
      direction: TripDirection.homeToCollege,
      health: TelemetryHealth.live,
      routeVersion: 1,
      schoolId: 'school-1',
      startedAt: DateTime.now().toUtc(),
    );
    final riderRepo = _TestRiderRepo(
      const RiderProfile(
        userId: 'stu-2',
        role: UserRole.student,
        fullName: 'Student Two',
        schoolId: 'school-1',
        assignedBusId: 'bus-1',
        assignedRouteId: 'route-1',
      ),
      {'route-1': routeV1},
      [busOverview],
    );
    final tripRepo = _TestTripRepo()
      ..timelines['trip-2'] = [
        StopProgressItem(stop: stopsV1[0], travelSequence: 1, status: StopStatus.covered),
        StopProgressItem(stop: stopsV1[1], travelSequence: 2, status: StopStatus.upcoming),
        StopProgressItem(stop: stopsV1[2], travelSequence: 3, status: StopStatus.destination),
      ];
    final telRepo = _TestTelemetryRepo();
    final geometryService = RoutingGeometryService(
      httpClient: MockClient((_) async => http.Response('{"code":"NoRoute"}', 404)),
    );
    final controller = RiderController(
      user: student,
      riderRepository: riderRepo,
      tripRepository: tripRepo,
      telemetryRepository: telRepo,
      geometryService: geometryService,
    );

    await controller.initialize();
    await controller.selectTrip(trip);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(controller.timeline.length, 3);
    expect(controller.routePolyline.length, 3);

    const routeV2 = RouteSummary(
      id: 'route-1',
      name: 'Ashok Nagar Express',
      version: 2,
      stops: stopsV2,
    );
    riderRepo.routes['route-1'] = routeV2;
    riderRepo.buses[0] = const CampusBusOverview(
      busId: 'bus-1',
      busNumber: 'BUS 1',
      schoolId: 'school-1',
      status: 'on_trip',
      assignedRouteId: 'route-1',
      assignedRouteName: 'Ashok Nagar Express',
      routeVersion: 2,
      stops: stopsV2,
    );
    await controller.initialize();
    await Future<void>.delayed(const Duration(milliseconds: 30));

    expect(
      controller.timeline.map((s) => s.stop.name).toList(),
      ['Ashok nagar stop', 'Gangapur Naka', 'Police chauki', 'College Campus'],
    );
    expect(controller.timeline.first.status, StopStatus.covered);
    expect(controller.routePolyline.length, 4);

    controller.dispose();
    await tripRepo.close();
    await telRepo.close();
  });
}
