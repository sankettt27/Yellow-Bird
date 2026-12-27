import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:yellowbird/core/models/domain_models.dart';
import 'package:yellowbird/core/services/firebase_trip_repository.dart';
import 'package:yellowbird/core/services/routing_geometry_service.dart';
import 'package:yellowbird/core/services/service_contracts.dart';
import 'package:yellowbird/features/operator/operator_controller.dart';
import 'package:yellowbird/features/trips/bidirectional_trip_engine.dart';

const _bardanPhataStops = [
  BusStopItem(
    stopId: 'stop-1',
    name: 'Bardan Phata',
    latitude: 19.9975,
    longitude: 73.7898,
    sequenceOrder: 1,
  ),
  BusStopItem(
    stopId: 'stop-2',
    name: 'Ashok Nagar',
    latitude: 20.0050,
    longitude: 73.8000,
    sequenceOrder: 2,
  ),
  BusStopItem(
    stopId: 'stop-3',
    name: 'College',
    latitude: 20.0150,
    longitude: 73.8150,
    sequenceOrder: 3,
  ),
];

class _RecordingOperatorRepo implements OperatorRepository {
  _RecordingOperatorRepo(this.workspace);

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

class _RecordingTripRepo implements TripRepository {
  final List<List<StopProgressItem>> syncedSnapshots = [];
  String? startedDirectionWire;
  int? startedVersion;
  List<BusStopItem>? startedCanonicalStops;
  String? startedPolyline;
  ActiveTripSummary? active;

  @override
  Future<ActiveTripSummary?> fetchMyActiveTrip(String driverUserId) async => active;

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
    startedDirectionWire = direction.wireValue;
    startedVersion = routeVersion;
    startedCanonicalStops = canonicalStops;
    startedPolyline = encodedPolyline;
    active = ActiveTripSummary(
      tripId: 'trip-bidir-1',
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
    return active!;
  }

  @override
  Future<void> syncStopProgressSnapshot({
    required String tripId,
    required String busId,
    required TripDirection direction,
    required List<StopProgressItem> timeline,
  }) async {
    syncedSnapshots.add(timeline);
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
    active = null;
  }

  @override
  Stream<List<ActiveTripSummary>> watchSchoolActiveTrips(String schoolId) => const Stream.empty();

  @override
  Stream<List<StopProgressItem>> watchTripStopTimeline(String tripId) => const Stream.empty();
}

void main() {
  test('Single canonical route produces ascending HOME_TO_COLLEGE and reversed COLLEGE_TO_HOME timelines without mutating source', () {
    final canonicalCopy = [..._bardanPhataStops];

    final outbound = BidirectionalTripEngine.buildInitialTimeline(
      canonicalStops: canonicalCopy,
      direction: TripDirection.homeToCollege,
    );
    final inbound = BidirectionalTripEngine.buildInitialTimeline(
      canonicalStops: canonicalCopy,
      direction: TripDirection.collegeToHome,
    );

    expect(outbound.map((s) => s.stop.name).toList(), ['Bardan Phata', 'Ashok Nagar', 'College']);
    expect(outbound.map((s) => s.travelSequence).toList(), [1, 2, 3]);
    expect(outbound.last.status, StopStatus.destination);
    expect(outbound.first.status, StopStatus.upcoming);

    expect(inbound.map((s) => s.stop.name).toList(), ['College', 'Ashok Nagar', 'Bardan Phata']);
    expect(inbound.map((s) => s.travelSequence).toList(), [1, 2, 3]);
    expect(inbound.last.status, StopStatus.destination);
    expect(inbound.first.status, StopStatus.upcoming);

    // Canonical source list remains untouched in sequence 1..3
    expect(canonicalCopy.map((s) => s.sequenceOrder).toList(), [1, 2, 3]);
  });

  test('OSRM RoutingGeometryService resolves distinct forward & reverse road polylines and caches per version/direction', () async {
    const sampleRoute = RouteSummary(
      id: 'route-bp',
      name: 'Bardan Phata',
      version: 3,
      stops: _bardanPhataStops,
    );

    final forwardPoly = RoutingGeometryService.encodePolyline(const [
      GeoPointCoord(latitude: 19.9975, longitude: 73.7898),
      GeoPointCoord(latitude: 20.0060, longitude: 73.8020),
      GeoPointCoord(latitude: 20.0150, longitude: 73.8150),
    ]);
    final reversePoly = RoutingGeometryService.encodePolyline(const [
      GeoPointCoord(latitude: 20.0150, longitude: 73.8150),
      GeoPointCoord(latitude: 20.0040, longitude: 73.7980),
      GeoPointCoord(latitude: 19.9975, longitude: 73.7898),
    ]);

    final requestedPaths = <String>[];
    final mockHttp = MockClient((req) async {
      requestedPaths.add(req.url.path);
      final isForward = req.url.path.contains('73.7898,19.9975;');
      return http.Response(
        jsonEncode({
          'code': 'Ok',
          'routes': [
            {
              'geometry': isForward ? forwardPoly : reversePoly,
              'distance': isForward ? 4200.0 : 4650.0,
              'duration': isForward ? 600.0 : 720.0,
            },
          ],
        }),
        200,
      );
    });

    final service = RoutingGeometryService(httpClient: mockHttp);

    final outGeo = await service.fetchDirectionalGeometry(
      route: sampleRoute,
      direction: TripDirection.homeToCollege,
    );
    final revGeo = await service.fetchDirectionalGeometry(
      route: sampleRoute,
      direction: TripDirection.collegeToHome,
    );
    // Cached repeat call should not trigger another HTTP call
    await service.fetchDirectionalGeometry(
      route: sampleRoute,
      direction: TripDirection.collegeToHome,
    );

    expect(requestedPaths.length, 2);
    expect(outGeo.isRoadGeometry, isTrue);
    expect(revGeo.isRoadGeometry, isTrue);
    expect(outGeo.totalDistanceKm, 4.2);
    expect(revGeo.totalDistanceKm, 4.65);
    expect(outGeo.points[1].latitude, closeTo(20.0060, 0.0001));
    expect(revGeo.points[1].latitude, closeTo(20.0040, 0.0001));
  });

  test('BidirectionalTripEngine tracks ARRIVING -> AT_STOP -> COVERED -> MISSED -> DESTINATION and rejects stale/coarse GPS', () {
    var state = BidirectionalTripEngine.initialState(
      canonicalStops: _bardanPhataStops,
      direction: TripDirection.collegeToHome,
    );

    final t0 = DateTime.utc(2026, 12, 19, 17, 0, 0);

    // 1. Coarse fix (>70m) must be ignored
    state = BidirectionalTripEngine.evaluateSample(
      state: state,
      latitude: 20.0150,
      longitude: 73.8150,
      accuracyMeters: 95.0,
      sampleTime: t0,
    );
    expect(state.changed, isFalse);
    expect(state.timeline.first.status, StopStatus.upcoming);

    // 2. Bus within ~220m of College (first stop in COLLEGE_TO_HOME) -> ARRIVING
    final t1 = t0.add(const Duration(seconds: 5));
    state = BidirectionalTripEngine.evaluateSample(
      state: state,
      latitude: 20.0170,
      longitude: 73.8150,
      accuracyMeters: 10.0,
      sampleTime: t1,
    );
    expect(state.timeline[0].status, StopStatus.arriving);
    expect(state.timeline[0].actualArrivalAt, isNull);

    // 3. Bus enters College (within 100m) -> AT_STOP with real arrival time
    final t2 = t1.add(const Duration(seconds: 20));
    state = BidirectionalTripEngine.evaluateSample(
      state: state,
      latitude: 20.0150,
      longitude: 73.8150,
      accuracyMeters: 8.0,
      sampleTime: t2,
    );
    expect(state.timeline[0].status, StopStatus.atStop);
    expect(state.timeline[0].actualArrivalAt, t2);
    expect(state.timeline[0].actualDepartureAt, isNull);
    expect(state.currentStopName, 'College');

    // 4. Stale / older buffered fix must never revert state or change timestamps
    state = BidirectionalTripEngine.evaluateSample(
      state: state,
      latitude: 19.9975,
      longitude: 73.7898,
      accuracyMeters: 8.0,
      sampleTime: t1,
    );
    expect(state.changed, isFalse);
    expect(state.timeline[0].status, StopStatus.atStop);

    // 5. Bus departs >135m past College -> COVERED with real departure time
    final t3 = t2.add(const Duration(seconds: 30));
    state = BidirectionalTripEngine.evaluateSample(
      state: state,
      latitude: 20.0130,
      longitude: 73.8130,
      accuracyMeters: 9.0,
      sampleTime: t3,
    );
    expect(state.timeline[0].status, StopStatus.covered);
    expect(state.timeline[0].actualArrivalAt, t2);
    expect(state.timeline[0].actualDepartureAt, t3);
    expect(state.upcomingStopName, 'Ashok Nagar');

    // 6. Bus arrives directly at final stop Bardan Phata -> marks skipped Ashok Nagar MISSED & Bardan Phata AT_STOP
    final t4 = t3.add(const Duration(minutes: 4));
    state = BidirectionalTripEngine.evaluateSample(
      state: state,
      latitude: 19.9975,
      longitude: 73.7898,
      accuracyMeters: 7.0,
      sampleTime: t4,
    );
    expect(state.timeline[1].status, StopStatus.missed);
    expect(state.timeline[2].status, StopStatus.atStop);
    expect(state.timeline[2].actualArrivalAt, t4);
  });

  test('OperatorController starts COLLEGE_TO_HOME trip with directional OSRM polyline and syncs timeline updates', () async {
    const bus = BusInfo(
      id: 'bus-bp',
      busNumber: 'MH-15-YB-07',
      schoolId: 'school-1',
      assignedRouteId: 'route-bp',
    );
    const route = RouteSummary(
      id: 'route-bp',
      name: 'Bardan Phata',
      version: 2,
      stops: _bardanPhataStops,
    );
    const workspace = OperatorWorkspace(
      profile: OperatorProfileInfo(id: 'drv-7', userId: 'u-drv-7', assignedBusId: 'bus-bp'),
      assignedBus: bus,
      authorizedBuses: [bus],
      authorizedRoutes: [route],
    );
    final tripRepo = _RecordingTripRepo();
    final poly = RoutingGeometryService.encodePolyline(const [
      GeoPointCoord(latitude: 20.0150, longitude: 73.8150),
      GeoPointCoord(latitude: 19.9975, longitude: 73.7898),
    ]);
    final geometry = RoutingGeometryService(
      httpClient: MockClient((_) async {
        return http.Response(
          jsonEncode({
            'code': 'Ok',
            'routes': [
              {'geometry': poly, 'distance': 3800.0, 'duration': 540.0},
            ],
          }),
          200,
        );
      }),
    );

    final ctrl = OperatorController(
      user: const AppUser(
        id: 'u-drv-7',
        email: 'drv7@sapkal.edu.in',
        fullName: 'Driver Seven',
        role: UserRole.driver,
        schoolId: 'school-1',
      ),
      operatorRepository: _RecordingOperatorRepo(workspace),
      tripRepository: tripRepo,
      geometryService: geometry,
    );
    addTearDown(ctrl.dispose);

    await ctrl.loadWorkspace();
    ctrl.selectDirection(TripDirection.collegeToHome);
    expect(await ctrl.startTrip(), isTrue);

    expect(tripRepo.startedDirectionWire, 'COLLEGE_TO_HOME');
    expect(tripRepo.startedVersion, 2);
    expect(tripRepo.startedPolyline, poly);
    expect(tripRepo.startedCanonicalStops?.map((s) => s.sequenceOrder).toList(), [1, 2, 3]);

    await ctrl.processTelemetrySample(
      latitude: 20.0150,
      longitude: 73.8150,
      accuracyMeters: 8.0,
      sampleTime: DateTime.utc(2026, 12, 19, 18, 0, 0),
    );
    expect(ctrl.currentStopName, 'College');
    expect(tripRepo.syncedSnapshots.length, 1);
    expect(tripRepo.syncedSnapshots.single.first.status, StopStatus.atStop);
    expect(tripRepo.syncedSnapshots.single.map((s) => s.stop.name).toList(), [
      'College',
      'Ashok Nagar',
      'Bardan Phata',
    ]);
  });

  test('FirebaseTripRepository serializes directional stop_timeline inside trips payload cleanly', () {
    final timeline = BidirectionalTripEngine.buildInitialTimeline(
      canonicalStops: _bardanPhataStops,
      direction: TripDirection.collegeToHome,
    );
    final legacy = FirebaseTripRepository.buildLegacyTripPayload(
      tripId: 'trip-1',
      busId: 'bus-27',
      driverId: 'drv-1',
      driverUserId: 'u-drv-1',
      routeId: 'route-1',
      schoolId: 'school-1',
      direction: TripDirection.collegeToHome,
      nowIso: '2026-12-19T18:10:00.000Z',
    );
    final full = FirebaseTripRepository.buildFullTripPayload(
      legacyPayload: legacy,
      busNumber: 'Bus027',
      routeName: 'Bardan Phata',
      routeVersion: 2,
      encodedPolyline: null,
      direction: TripDirection.collegeToHome,
      timeline: timeline,
      currentStopName: null,
      upcomingStopName: 'College',
    );

    expect(
      legacy.keys.toSet(),
      {
        'id',
        'bus_id',
        'driver_id',
        'driver_user_id',
        'route_id',
        'school_id',
        'status',
        'trip_type',
        'started_at',
        'ended_at',
        'distance_km',
        'avg_speed_kmh',
        'created_at',
      },
    );
    expect(legacy['trip_type'], 'drop');
    expect(full['direction'], 'COLLEGE_TO_HOME');

    final parsedTimeline = FirebaseTripRepository.parseStopTimeline(full['stop_timeline']);
    expect(parsedTimeline.map((e) => e.stop.name).toList(), [
      'College',
      'Ashok Nagar',
      'Bardan Phata',
    ]);
    expect(parsedTimeline.last.status, StopStatus.destination);
  });

  test('Corridor & segment projection algorithm detects nearby (~125m) stoppings and continuous highway pass-bys without false MISSED', () {
    // 3 stops spaced ~1km apart heading north-east
    const stops = [
      BusStopItem(stopId: 'st-a', name: 'Stop A', latitude: 20.0000, longitude: 73.7800, sequenceOrder: 1),
      BusStopItem(stopId: 'st-b', name: 'Stop B', latitude: 20.0090, longitude: 73.7800, sequenceOrder: 2),
      BusStopItem(stopId: 'st-c', name: 'Stop C', latitude: 20.0180, longitude: 73.7800, sequenceOrder: 3),
    ];
    var state = BidirectionalTripEngine.initialState(
      canonicalStops: stops,
      direction: TripDirection.homeToCollege,
    );
    final t0 = DateTime.utc(2026, 12, 21, 8, 0, 0);

    // 1. Bus pauses ~125m east of Stop A (0.0012 deg lng ~= 125m at lat 20) -> AT_STOP
    state = BidirectionalTripEngine.evaluateSample(
      state: state,
      latitude: 20.0000,
      longitude: 73.7812,
      accuracyMeters: 10.0,
      sampleTime: t0,
    );
    expect(state.timeline[0].status, StopStatus.atStop);
    expect(state.timeline[0].actualArrivalAt, t0);

    // 2. Bus leaves Stop A >180m (lat 20.0030) -> COVERED
    final t1 = t0.add(const Duration(seconds: 25));
    state = BidirectionalTripEngine.evaluateSample(
      state: state,
      latitude: 20.0030,
      longitude: 73.7800,
      accuracyMeters: 10.0,
      sampleTime: t1,
    );
    expect(state.timeline[0].status, StopStatus.covered);
    expect(state.timeline[0].actualDepartureAt, t1);

    // 3. Approaching Stop B from upstream: ping at 20.0074 (178m south of Stop B)
    final t2 = t1.add(const Duration(seconds: 25));
    state = BidirectionalTripEngine.evaluateSample(
      state: state,
      latitude: 20.0074,
      longitude: 73.7810, // ~104m east + ~178m south => ~206m away
      accuracyMeters: 10.0,
      sampleTime: t2,
    );
    expect(state.timeline[1].status, StopStatus.arriving);

    // 4. Next GPS ping 12s later is 210m past Stop B (20.0109, 73.7810), ~104m east lane -> segment passes ~104m from Stop B!
    final t3 = t2.add(const Duration(seconds: 12));
    state = BidirectionalTripEngine.evaluateSample(
      state: state,
      latitude: 20.0109,
      longitude: 73.7810,
      accuracyMeters: 10.0,
      sampleTime: t3,
    );
    expect(state.timeline[1].status, StopStatus.covered);
    expect(state.timeline[1].actualArrivalAt, isNotNull);
    expect(state.timeline[1].actualDepartureAt, t3);
  });
}
