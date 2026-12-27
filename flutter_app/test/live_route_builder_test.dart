import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yellowbird/core/models/domain_models.dart';
import 'package:yellowbird/core/services/firebase_operator_repository.dart';
import 'package:yellowbird/core/services/location_capture_service.dart';
import 'package:yellowbird/core/services/nashik_landmark_search_service.dart';
import 'package:yellowbird/core/services/service_contracts.dart';
import 'package:yellowbird/core/theme/yb_theme.dart';
import 'package:yellowbird/features/auth/auth_controller.dart';
import 'package:yellowbird/features/coordinator/live_route_builder_screen.dart';
import 'package:yellowbird/features/coordinator/route_builder_controller.dart';
import 'package:yellowbird/features/operator/operator_shell.dart';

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

class _StubTripRepo implements TripRepository {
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
  Stream<List<ActiveTripSummary>> watchSchoolActiveTrips(String schoolId) => const Stream.empty();

  @override
  Stream<List<StopProgressItem>> watchTripStopTimeline(String tripId) => const Stream.empty();
}

class _CapturedSubmission {
  const _CapturedSubmission({
    required this.coordinatorUid,
    required this.busId,
    required this.submissionId,
    required this.routeName,
    required this.stops,
  });

  final String coordinatorUid;
  final String busId;
  final String submissionId;
  final String routeName;
  final List<RouteDraftStop> stops;
}

class _CapturedDirectRouteEdit {
  const _CapturedDirectRouteEdit({
    required this.routeId,
    required this.routeName,
    required this.stops,
  });

  final String routeId;
  final String routeName;
  final List<RouteDraftStop> stops;
}

class _FakeBuilderOperatorRepo implements OperatorRepository {
  _FakeBuilderOperatorRepo({this.workspace});

  OperatorWorkspace? workspace;
  final List<String> suggestions = ['Near Sadhna Misal', 'Ashok Police Chowk'];
  int suggestionIndex = 0;
  bool failSubmission = false;
  final List<_CapturedSubmission> submissions = [];
  final List<_CapturedDirectRouteEdit> directEdits = [];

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
  }) async =>
      workspace;

  @override
  Future<String?> suggestLandmark({required double latitude, required double longitude}) async {
    if (suggestionIndex >= suggestions.length) return 'Campus Gate';
    return suggestions[suggestionIndex++];
  }

  @override
  Future<void> submitCoordinatorRoute({
    required String coordinatorUid,
    required String busId,
    required String submissionId,
    required String routeName,
    required List<RouteDraftStop> stops,
  }) async {
    if (failSubmission) {
      throw Exception('Network unavailable');
    }
    submissions.add(
      _CapturedSubmission(
        coordinatorUid: coordinatorUid,
        busId: busId,
        submissionId: submissionId,
        routeName: routeName,
        stops: stops,
      ),
    );
  }

  @override
  Future<RouteSummary> updateCoordinatorApprovedRoute({
    required String routeId,
    required String routeName,
    required List<RouteDraftStop> stops,
  }) async {
    if (failSubmission) {
      throw const RouteSubmissionException('Network unavailable');
    }
    directEdits.add(
      _CapturedDirectRouteEdit(
        routeId: routeId,
        routeName: routeName,
        stops: stops,
      ),
    );
    final updated = RouteSummary(
      id: routeId,
      name: routeName,
      version: 2,
      stops: [
        for (var i = 0; i < stops.length; i++)
          BusStopItem(
            stopId: stops[i].stopId ?? 'new-stop-${i + 1}',
            name: stops[i].name,
            latitude: stops[i].latitude,
            longitude: stops[i].longitude,
            sequenceOrder: i + 1,
            landmark: stops[i].suggestedLandmark,
          ),
      ],
    );
    if (workspace != null) {
      workspace = OperatorWorkspace(
        profile: workspace!.profile,
        assignedBus: workspace!.assignedBus,
        authorizedBuses: workspace!.authorizedBuses,
        authorizedRoutes: [
          updated,
          for (final existing in workspace!.authorizedRoutes)
            if (existing.id != routeId) existing,
        ],
        passengers: workspace!.passengers,
        parentUserIds: workspace!.parentUserIds,
      );
    }
    return updated;
  }
}

class _FakeLocationCaptureService implements LocationCaptureService {
  final List<LocationFix> fixes = const [
    LocationFix(latitude: 19.99123, longitude: 73.78456, accuracyMeters: 9.0),
    LocationFix(latitude: 20.00234, longitude: 73.79567, accuracyMeters: 11.0),
    LocationFix(latitude: 20.01100, longitude: 73.81200, accuracyMeters: 8.0),
  ];
  int _idx = 0;

  @override
  Future<LocationFix> captureCurrentLocation() async {
    final fix = fixes[_idx % fixes.length];
    _idx++;
    return fix;
  }
}

const _coordUser = AppUser(
  id: 'coord-1111',
  email: 'coord@sapkal.edu.in',
  fullName: 'Vikram Shinde',
  role: UserRole.busCoordinator,
  schoolId: 'school-1',
);

const _assignedBus = BusInfo(
  id: 'bus-11',
  busNumber: 'MH-15-YB-11',
  schoolId: 'school-1',
  status: 'active',
);

Future<void> _scrollTo(WidgetTester tester, Finder finder, {double delta = 200}) async {
  final verticalScrollable =
      find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).last;
  await tester.scrollUntilVisible(finder, delta, scrollable: verticalScrollable);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('Submission IDs match 32-char lowercase hex rule and Nominatim parser formats landmarks', () {
    final id = RouteBuilderController.generateHex32Id();
    expect(RegExp(r'^[0-9a-f]{32}$').hasMatch(id), isTrue);

    expect(
      FirebaseOperatorRepository.parseNominatimLandmark({
        'name': 'Ashok Police Chowk',
        'address': {'road': 'Trimbak Road'},
      }),
      'Near Ashok Police Chowk',
    );
    expect(
      FirebaseOperatorRepository.parseNominatimLandmark({
        'address': {'road': 'Gangapur Road', 'city': 'Nashik'},
      }),
      'Gangapur Road',
    );
  });

  test('Draft persists across reloads and preserves idempotent submissionId on failed submit', () async {
    final repo = _FakeBuilderOperatorRepo()..failSubmission = true;
    final location = _FakeLocationCaptureService();

    final ctrl1 = RouteBuilderController(
      coordinator: _coordUser,
      bus: _assignedBus,
      operatorRepository: repo,
      locationService: location,
    );
    await ctrl1.loadDraft();
    final originalSubmissionId = ctrl1.submissionId;
    ctrl1.setRouteName('  Bardan Phata  ');

    expect(await ctrl1.dropStopHere(), isTrue);
    expect(ctrl1.pendingCapture?.suggestedName, 'Near Sadhna Misal');
    ctrl1.confirmPendingStop('Bardan Phata');

    final submitFailed = await ctrl1.submitRoute();
    expect(submitFailed, isFalse);
    expect(ctrl1.errorMessage, 'Could not submit. Your draft is saved on this device.');
    expect(ctrl1.stops.length, 1);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    ctrl1.dispose();

    // Reload fresh controller for same coordinator + bus scope
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(RouteBuilderController.draftPrefKey);
    expect(raw, isNotNull);
    final decoded = jsonDecode(raw!) as Map<String, dynamic>;
    expect(decoded['submissionId'], originalSubmissionId);

    repo.failSubmission = false;
    final ctrl2 = RouteBuilderController(
      coordinator: _coordUser,
      bus: _assignedBus,
      operatorRepository: repo,
      locationService: location,
    );
    addTearDown(ctrl2.dispose);
    await ctrl2.loadDraft();

    expect(ctrl2.submissionId, originalSubmissionId);
    expect(ctrl2.routeName, '  Bardan Phata  ');
    expect(ctrl2.stops.single.name, 'Bardan Phata');

    expect(await ctrl2.submitRoute(), isTrue);
    expect(repo.submissions.single.submissionId, originalSubmissionId);
    expect(repo.submissions.single.routeName, 'Bardan Phata');
    expect(ctrl2.stops, isEmpty);
    expect(ctrl2.submissionId, isNot(originalSubmissionId));
  });

  test('Non-coordinator role cannot drop stops in RouteBuilderController', () async {
    const driver = AppUser(
      id: 'drv-1',
      email: 'driver@sapkal.edu.in',
      fullName: 'Driver One',
      role: UserRole.driver,
    );
    final ctrl = RouteBuilderController(
      coordinator: driver,
      bus: _assignedBus,
      operatorRepository: _FakeBuilderOperatorRepo(),
      locationService: _FakeLocationCaptureService(),
    );
    addTearDown(ctrl.dispose);

    expect(await ctrl.dropStopHere(), isFalse);
    expect(ctrl.errorMessage, 'Only Bus Coordinators can configure routes.');
  });

  testWidgets(
      'BUS_COORDINATOR opens LiveRouteBuilderScreen from OperatorShell, captures GPS stops, reorders, and submits',
      (tester) async {
    final opRepo = _FakeBuilderOperatorRepo(
      workspace: const OperatorWorkspace(
        profile: OperatorProfileInfo(id: 'c-1', userId: 'coord-1111', assignedBusId: 'bus-11'),
        assignedBus: _assignedBus,
        authorizedBuses: [_assignedBus],
      ),
    );
    final location = _FakeLocationCaptureService();
    final authController = AuthController(repository: _StubAuthRepo());
    addTearDown(authController.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: YbTheme.lightTheme,
        home: OperatorShell(
          user: _coordUser,
          authController: authController,
          operatorRepository: opRepo,
          tripRepository: _StubTripRepo(),
          locationCaptureService: location,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Live Route Builder'));
    await tester.pumpAndSettle();

    expect(find.text('Live Route Builder'), findsOneWidget);
    // Only a single Close 'X' icon is rendered in the AppBar (no duplicate left + right X).
    expect(find.byTooltip('Close'), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Enter official route name'), 'Bardan Phata');
    await tester.pumpAndSettle();

    await tester.tap(find.text('Continue to stops'));
    await tester.pumpAndSettle();
    expect(find.text('Drop Stop Here'), findsOneWidget);

    // Stop 1
    await tester.tap(find.text('Drop Stop Here'));
    await tester.pumpAndSettle();
    expect(find.text('Name this Stop'), findsOneWidget);
    expect(find.text('Near Sadhna Misal'), findsOneWidget);
    await tester.tap(find.text('Save Stop'));
    await tester.pumpAndSettle();

    // Stop 2
    await tester.tap(find.text('Drop Stop Here'));
    await tester.pumpAndSettle();
    expect(find.text('Ashok Police Chowk'), findsOneWidget);
    await tester.tap(find.text('Save Stop'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Review all stops'));
    await tester.pumpAndSettle();
    expect(find.text('Dropped Stops (2)'), findsOneWidget);
    expect(find.text('Submit Route (2 stops)'), findsOneWidget);

    // Move stop 2 up so order reverses
    await _scrollTo(tester, find.byTooltip('Move up').last);
    await tester.tap(find.byTooltip('Move up').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Submit Route (2 stops)'));
    await tester.pumpAndSettle();

    expect(opRepo.submissions.length, 1);
    final submitted = opRepo.submissions.single;
    expect(submitted.coordinatorUid, _coordUser.id);
    expect(submitted.busId, _assignedBus.id);
    expect(submitted.routeName, 'Bardan Phata');
    expect(submitted.stops.map((s) => s.name).toList(), ['Ashok Police Chowk', 'Near Sadhna Misal']);
    expect(find.text('Route sent to the school admin for review.'), findsOneWidget);
    await _scrollTo(tester, find.textContaining('Pending Admin approval before daily trips.'), delta: -200);
    expect(find.textContaining('Pending Admin approval before daily trips.'), findsOneWidget);
  });

  testWidgets('LiveRouteBuilderScreen lets coordinator delete an unwanted dropped stop before submit',
      (tester) async {
    final opRepo = _FakeBuilderOperatorRepo();
    final ctrl = RouteBuilderController(
      coordinator: _coordUser,
      bus: _assignedBus,
      operatorRepository: opRepo,
      locationService: _FakeLocationCaptureService(),
    );
    addTearDown(ctrl.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: YbTheme.lightTheme,
        home: LiveRouteBuilderScreen(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextField, 'Enter official route name'), 'Nashik Road');
    await tester.tap(find.text('Continue to stops'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Drop Stop Here'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save Stop'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Review all stops'));
    await tester.pumpAndSettle();
    expect(find.text('Dropped Stops (1)'), findsOneWidget);
    await _scrollTo(tester, find.byTooltip('Remove stop'));
    await tester.tap(find.byTooltip('Remove stop'));
    await tester.pumpAndSettle();

    expect(find.text('Dropped Stops (0)'), findsOneWidget);
    expect(find.textContaining('No stops dropped yet.'), findsOneWidget);
    expect(find.textContaining('Submit Route'), findsNothing);
  });

  test('NashikLandmarkSearchService prioritizes Nashik city and district landmarks first', () async {
    final svc = NashikLandmarkSearchService(
      httpClient: MockClient((_) async {
        return http.Response(
          jsonEncode([
            {
              'name': 'Outside Stop',
              'display_name': 'Outside Stop, Pune, Maharashtra, India',
              'lat': '18.5204',
              'lon': '73.8567',
            },
            {
              'name': 'Bardan Phata Bus Stop',
              'display_name': 'Bardan Phata Bus Stop, Gangapur Road, Nashik, Maharashtra',
              'lat': '20.0089',
              'lon': '73.7532',
            },
          ]),
          200,
        );
      }),
    );

    final bardan = await svc.search('Bardan');
    expect(bardan, isNotEmpty);
    expect(bardan.first.name, 'Bardan Phata');
    expect(bardan.first.isNashikPriority, isTrue);

    final sinnar = await svc.search('Sinnar');
    expect(sinnar.any((s) => s.name.contains('Sinnar') && s.isNashikPriority), isTrue);

    final googleSvc = NashikLandmarkSearchService(
      googleMapsApiKey: 'test-places-key',
      httpClient: MockClient((req) async {
        expect(req.headers['X-Goog-Api-Key'], 'test-places-key');
        if (req.url.path.contains('searchNearby')) {
          return http.Response(
            jsonEncode({
              'places': [
                {
                  'displayName': {'text': 'Bhonsala Military School'},
                  'formattedAddress': 'Rambhoomi, Dr Moonje Marg, Nashik',
                  'location': {'latitude': 20.0055, 'longitude': 73.7514},
                },
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'places': [
              {
                'displayName': {'text': 'Shri Guruji Hospital Nashik'},
                'formattedAddress': 'Gangapur Road, Nashik, Maharashtra',
                'location': {'latitude': 20.0117, 'longitude': 73.7486},
              },
            ],
          }),
          200,
        );
      }),
    );

    final googleHits = await googleSvc.search('Guruji Hospital');
    expect(googleHits.any((r) => r.name.contains('Guruji Hospital') && r.isNashikPriority), isTrue);

    final nearby = await googleSvc.searchNearby(latitude: 20.0085, longitude: 73.7530);
    expect(nearby.any((r) => r.name == 'Bhonsala Military School'), isTrue);

    final hint = await googleSvc.nearestPlaceLandmark(latitude: 20.0085, longitude: 73.7530);
    expect(hint, 'Near Bhonsala Military School');
  });

  testWidgets('Coordinator selects a manual Nashik landmark stop on map and submits route to Admin',
      (tester) async {
    final opRepo = _FakeBuilderOperatorRepo();
    final ctrl = RouteBuilderController(
      coordinator: _coordUser,
      bus: _assignedBus,
      operatorRepository: opRepo,
      locationService: _FakeLocationCaptureService(),
    );
    addTearDown(ctrl.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: YbTheme.lightTheme,
        home: LiveRouteBuilderScreen(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'Enter official route name'),
      'Bardan Manual Corridor',
    );
    await tester.tap(find.text('Continue to stops'));
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.byKey(const ValueKey<String>('select_stop_on_map_btn')));
    await tester.tap(find.byKey(const ValueKey<String>('select_stop_on_map_btn')));
    await tester.pumpAndSettle();

    expect(find.text('Select Stop on Map'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey<String>('map_stop_search_input')), 'Bardan');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Bardan Phata').first);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('confirm_manual_stop_btn')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Review all stops'));
    await tester.pumpAndSettle();
    expect(find.text('Dropped Stops (1)'), findsOneWidget);

    await tester.tap(find.text('Submit Route (1 stops)'));
    await tester.pumpAndSettle();

    expect(opRepo.submissions.length, 1);
    expect(opRepo.submissions.single.routeName, 'Bardan Manual Corridor');
    expect(opRepo.submissions.single.stops.single.name, 'Bardan Phata');
    expect(opRepo.submissions.single.stops.single.latitude, closeTo(20.0085, 0.001));
  });

  test('FirebaseOperatorRepository.submitCoordinatorRoute posts via backend endpoint when JWT is available',
      () async {
    SharedPreferences.setMockInitialValues({'yb_access_token': 'jwt-coord-token'});
    http.Request? capturedRequest;
    final client = MockClient((req) async {
      capturedRequest = req;
      return http.Response(
        jsonEncode({'status': 'submitted', 'submission_id': '0123456789abcdef0123456789abcdef'}),
        201,
      );
    });

    final repo = FirebaseOperatorRepository(
      httpClient: client,
      apiBaseUrl: 'https://yellow-bird.onrender.com/api/v1',
    );

    await repo.submitCoordinatorRoute(
      coordinatorUid: 'coord-1111',
      busId: 'bus-027',
      submissionId: '0123456789abcdef0123456789abcdef',
      routeName: '  Ashok nagar  ',
      stops: const [
        RouteDraftStop(
          localId: 's1',
          name: '  bardan phata  ',
          latitude: 20.02425,
          longitude: 73.72165,
        ),
      ],
    );

    expect(capturedRequest, isNotNull);
    expect(capturedRequest!.method, 'POST');
    expect(capturedRequest!.url.toString(), 'https://yellow-bird.onrender.com/api/v1/coordinators/submissions');
    expect(capturedRequest!.headers['Authorization'], 'Bearer jwt-coord-token');
    final body = jsonDecode(capturedRequest!.body) as Map<String, dynamic>;
    expect(body['bus_id'], 'bus-027');
    expect(body['name'], 'Ashok nagar');
    expect(body['submission_id'], '0123456789abcdef0123456789abcdef');
    expect((body['stops'] as List).single['name'], 'bardan phata');
  });

  test('FirebaseOperatorRepository.submitCoordinatorRoute surfaces server detail on 403 and preserves draft',
      () async {
    SharedPreferences.setMockInitialValues({'yb_access_token': 'jwt-coord-token'});
    final client = MockClient((_) async {
      return http.Response(
        jsonEncode({'detail': 'Assigned bus does not match this coordinator account'}),
        403,
      );
    });

    final repo = FirebaseOperatorRepository(
      httpClient: client,
      apiBaseUrl: 'https://yellow-bird.onrender.com/api/v1',
    );
    final ctrl = RouteBuilderController(
      coordinator: _coordUser,
      bus: _assignedBus,
      operatorRepository: repo,
      locationService: _FakeLocationCaptureService(),
    );
    addTearDown(ctrl.dispose);
    await ctrl.loadDraft();
    ctrl.setRouteName('Ashok nagar');
    expect(await ctrl.dropStopHere(), isTrue);
    ctrl.confirmPendingStop('Bardan Phata');

    expect(await ctrl.submitRoute(), isFalse);
    expect(
      ctrl.errorMessage,
      'Assigned bus does not match this coordinator account Your draft is saved on this device.',
    );
    expect(ctrl.stops.length, 1);
  });

  testWidgets(
      'BUS_COORDINATOR uses separate Edit Route button to shift stops up/down and save directly without Admin re-approval',
      (tester) async {
    const approvedRoute = RouteSummary(
      id: 'route-approved-1',
      name: 'Ashok Nagar Route',
      version: 1,
      stops: [
        BusStopItem(
          stopId: 'stop-a',
          name: 'Bardan Phata',
          latitude: 20.0085,
          longitude: 73.7530,
          sequenceOrder: 1,
        ),
        BusStopItem(
          stopId: 'stop-b',
          name: 'Ambika Sweets',
          latitude: 20.0110,
          longitude: 73.7600,
          sequenceOrder: 2,
        ),
        BusStopItem(
          stopId: 'stop-c',
          name: 'Sapkal College',
          latitude: 20.0250,
          longitude: 73.7900,
          sequenceOrder: 3,
        ),
      ],
    );
    const busWithRoute = BusInfo(
      id: 'bus-11',
      busNumber: 'MH-15-YB-11',
      schoolId: 'school-1',
      assignedRouteId: 'route-approved-1',
      routeName: 'Ashok Nagar Route',
      status: 'active',
    );
    final opRepo = _FakeBuilderOperatorRepo(
      workspace: const OperatorWorkspace(
        profile: OperatorProfileInfo(id: 'c-1', userId: 'coord-1111', assignedBusId: 'bus-11'),
        assignedBus: busWithRoute,
        authorizedBuses: [busWithRoute],
        authorizedRoutes: [approvedRoute],
      ),
    );
    final authController = AuthController(repository: _StubAuthRepo());
    addTearDown(authController.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: YbTheme.lightTheme,
        home: OperatorShell(
          user: _coordUser,
          authController: authController,
          operatorRepository: opRepo,
          tripRepository: _StubTripRepo(),
          locationCaptureService: _FakeLocationCaptureService(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Live Route Builder'));
    await tester.pumpAndSettle();

    // Verify single close 'X' icon in Live Route Builder header
    expect(find.byTooltip('Close'), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);

    // Tap dedicated 'Edit Route' button
    await tester.tap(find.byKey(const ValueKey<String>('edit_route_mode_btn')));
    await tester.pumpAndSettle();

    expect(find.text('Edit Approved Route'), findsOneWidget);
    expect(find.text('Stops (3)'), findsOneWidget);

    // Shift Stop 2 ('Ambika Sweets') UP to position 1
    await _scrollTo(tester, find.byTooltip('Move up').at(1));
    await tester.tap(find.byTooltip('Move up').at(1));
    await tester.pumpAndSettle();

    // Save directly without Admin re-approval
    await _scrollTo(tester, find.byKey(const ValueKey<String>('save_edited_route_btn')));
    await tester.tap(find.byKey(const ValueKey<String>('save_edited_route_btn')));
    await tester.pumpAndSettle();

    expect(opRepo.submissions, isEmpty);
    expect(opRepo.directEdits.length, 1);
    final edit = opRepo.directEdits.single;
    expect(edit.routeId, 'route-approved-1');
    expect(edit.stops.map((s) => s.stopId).toList(), ['stop-b', 'stop-a', 'stop-c']);
    expect(edit.stops.map((s) => s.name).toList(), ['Ambika Sweets', 'Bardan Phata', 'Sapkal College']);
    expect(find.textContaining('updated live for drivers and students'), findsOneWidget);
  });

  test('FirebaseOperatorRepository.updateCoordinatorApprovedRoute sends PUT without admin re-approval',
      () async {
    SharedPreferences.setMockInitialValues({'yb_access_token': 'jwt-coord-token'});
    http.Request? capturedRequest;
    final client = MockClient((req) async {
      capturedRequest = req;
      return http.Response(
        jsonEncode({
          'status': 'updated',
          'requires_admin_approval': false,
          'route': {
            'id': 'route-1',
            'name': 'Ashok Nagar Route',
            'version': 2,
            'is_active': true,
            'stops': [
              {
                'stop_id': 'stop-2',
                'name': 'Ambika Sweets',
                'latitude': 20.011,
                'longitude': 73.760,
                'sequence_order': 1,
              },
              {
                'stop_id': 'stop-1',
                'name': 'Bardan Phata',
                'latitude': 20.0085,
                'longitude': 73.753,
                'sequence_order': 2,
              },
            ],
          },
        }),
        200,
      );
    });

    final repo = FirebaseOperatorRepository(
      httpClient: client,
      apiBaseUrl: 'https://yellow-bird.onrender.com/api/v1',
    );

    final updated = await repo.updateCoordinatorApprovedRoute(
      routeId: 'route-1',
      routeName: 'Ashok Nagar Route',
      stops: const [
        RouteDraftStop(
          localId: 'stop-2',
          stopId: 'stop-2',
          name: 'Ambika Sweets',
          latitude: 20.011,
          longitude: 73.760,
        ),
        RouteDraftStop(
          localId: 'stop-1',
          stopId: 'stop-1',
          name: 'Bardan Phata',
          latitude: 20.0085,
          longitude: 73.753,
        ),
      ],
    );

    expect(capturedRequest, isNotNull);
    expect(capturedRequest!.method, 'PUT');
    expect(capturedRequest!.url.toString(), 'https://yellow-bird.onrender.com/api/v1/coordinators/routes/route-1');
    expect(updated.version, 2);
    expect(updated.stops.map((s) => s.stopId).toList(), ['stop-2', 'stop-1']);
  });
}
