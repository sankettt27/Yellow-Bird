import 'dart:async';
import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart' as fb_auth;
import 'package:firebase_core/firebase_core.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_constants.dart';
import '../models/domain_models.dart';
import 'firestore_read_helper.dart';
import 'service_contracts.dart';

/// Reads `driver_views/{uid}` or `coordinator_views/{uid}` directly from Firestore first
/// (`~100–300 ms`) so Drivers & Coordinators stay on Firebase at runtime, falling back
/// to FastAPI (`/coordinators/me`, `/drivers/workspace`) only when a Firestore mirror
/// has not materialized yet.
class FirebaseOperatorRepository implements OperatorRepository {
  FirebaseOperatorRepository({
    FirebaseFirestore? firestore,
    http.Client? httpClient,
    String? apiBaseUrl,
  })  : _firestoreOverride = firestore,
        _http = httpClient ?? http.Client(),
        _apiBaseUrl = (apiBaseUrl ?? AppConstants.defaultApiBaseUrl).replaceAll(RegExp(r'/+$'), '');

  static const String _prefTokenKey = 'yb_access_token';

  final FirebaseFirestore? _firestoreOverride;
  final http.Client _http;
  final String _apiBaseUrl;

  bool get _canUseFirestore => _firestoreOverride != null || Firebase.apps.isNotEmpty;

  FirebaseFirestore get _firestore => _firestoreOverride ?? FirebaseFirestore.instance;

  @override
  Future<OperatorWorkspace?> fetchOperatorWorkspace(AppUser user) async {
    if (!user.role.isOperator) {
      return null;
    }

    if (user.role == UserRole.busCoordinator) {
      if (_canUseFirestore) {
        try {
          final coordSnap = await FirestoreReadHelper.getDocFast(
            _firestore.collection('coordinator_views').doc(user.id),
          );
          if (coordSnap != null && coordSnap.exists && coordSnap.data() != null) {
            return parseOperatorView(user.id, coordSnap.data()!);
          }
        } catch (_) {
          // Fall back to /coordinators/me if Firestore mirror is missing or denied.
        }
      }

      final backendResult = await _fetchCoordinatorFallback();
      if (backendResult.status == _FallbackStatus.ok && backendResult.data != null) {
        return parseOperatorView(user.id, backendResult.data!);
      }

      if (backendResult.status == _FallbackStatus.notAssigned) {
        return OperatorWorkspace(
          profile: OperatorProfileInfo(id: user.id, userId: user.id),
        );
      }

      if (backendResult.errorMessage != null) {
        throw Exception(backendResult.errorMessage);
      }
      return null;
    }

    if (_canUseFirestore) {
      try {
        final driverSnap = await FirestoreReadHelper.getDocFast(
          _firestore.collection('driver_views').doc(user.id),
        );
        if (driverSnap != null && driverSnap.exists && driverSnap.data() != null) {
          return parseOperatorView(user.id, driverSnap.data()!);
        }
      } catch (_) {
        // Fall back to backend workspace if Firestore driver_views is missing or unreachable.
      }
    }

    final driverBackend = await _fetchDriverBackendWorkspace();
    if (driverBackend != null) {
      return parseOperatorView(user.id, driverBackend);
    }
    return null;
  }

  /// Real-time Firestore mirror watcher so Drivers & Coordinators immediately receive
  /// approved route edits without restarting or logging out.
  Stream<OperatorWorkspace?> watchOperatorWorkspace(AppUser user) {
    if (!user.role.isOperator || !_canUseFirestore) {
      return const Stream.empty();
    }
    final collection =
        user.role == UserRole.busCoordinator ? 'coordinator_views' : 'driver_views';
    return _firestore
        .collection(collection)
        .doc(user.id)
        .snapshots()
        .map((snap) {
          if (!snap.exists || snap.data() == null) return null;
          return parseOperatorView(user.id, snap.data()!);
        });
  }

  /// Non-blocking refresh against PostgreSQL so newly activated buses or deleted/approved
  /// routes appear automatically even if Firestore mirror lag occurred.
  Future<OperatorWorkspace?> refreshWorkspaceFromBackend(AppUser user) async {
    if (!user.role.isOperator) return null;
    if (user.role == UserRole.busCoordinator) {
      final backendResult = await _fetchCoordinatorFallback(timeout: const Duration(seconds: 10));
      if (backendResult.status == _FallbackStatus.ok && backendResult.data != null) {
        return parseOperatorView(user.id, backendResult.data!);
      }
      return null;
    }
    final driverBackend = await _fetchDriverBackendWorkspace();
    if (driverBackend != null) {
      return parseOperatorView(user.id, driverBackend);
    }
    return null;
  }

  Future<Map<String, dynamic>?> _fetchDriverBackendWorkspace() async {
    final token = await _resolveAuthToken();
    if (token.isEmpty) return null;
    try {
      final response = await _http
          .get(
            Uri.parse('$_apiBaseUrl/drivers/workspace'),
            headers: {'Authorization': 'Bearer $token'},
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return jsonDecode(response.body) as Map<String, dynamic>;
      }
    } catch (_) {
      // Fall back to Firestore driver_views/{uid} when backend is unreachable.
    }
    return null;
  }

  Future<String> _resolveAuthToken() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_prefTokenKey)?.trim() ?? '';
    if (stored.isNotEmpty) return stored;
    if (Firebase.apps.isNotEmpty) {
      try {
        return (await fb_auth.FirebaseAuth.instance.currentUser?.getIdToken())?.trim() ?? '';
      } catch (_) {}
    }
    return '';
  }

  @override
  Future<List<BusInfo>> fetchAuthorizedBuses(String userId) async {
    try {
      final driverSnap = await _firestore.collection('driver_views').doc(userId).get();
      if (driverSnap.exists && driverSnap.data() != null) {
        return parseOperatorView(userId, driverSnap.data()!).authorizedBuses;
      }
    } catch (_) {}

    final backendResult = await _fetchCoordinatorFallback();
    if (backendResult.status == _FallbackStatus.ok && backendResult.data != null) {
      return parseOperatorView(userId, backendResult.data!).authorizedBuses;
    }

    try {
      final coordSnap = await _firestore.collection('coordinator_views').doc(userId).get();
      if (coordSnap.exists && coordSnap.data() != null) {
        return parseOperatorView(userId, coordSnap.data()!).authorizedBuses;
      }
    } catch (_) {}
    return const [];
  }

  @override
  Future<List<RouteSummary>> fetchAuthorizedRoutes(String userId) async {
    final backendResult = await _fetchCoordinatorFallback(timeout: const Duration(seconds: 10));
    if (backendResult.status == _FallbackStatus.ok && backendResult.data != null) {
      return parseOperatorView(userId, backendResult.data!).authorizedRoutes;
    }

    if (_canUseFirestore) {
      try {
        final coordSnap = await FirestoreReadHelper.getDocFast(
          _firestore.collection('coordinator_views').doc(userId),
        );
        if (coordSnap != null && coordSnap.exists && coordSnap.data() != null) {
          return parseOperatorView(userId, coordSnap.data()!).authorizedRoutes;
        }
      } catch (_) {}

      try {
        final driverSnap = await FirestoreReadHelper.getDocFast(
          _firestore.collection('driver_views').doc(userId),
        );
        if (driverSnap != null && driverSnap.exists && driverSnap.data() != null) {
          return parseOperatorView(userId, driverSnap.data()!).authorizedRoutes;
        }
      } catch (_) {}
    }
    return const [];
  }

  @override
  Future<OperatorWorkspace?> selectDriverAssignment({
    required String userId,
    String? busId,
    String? routeId,
  }) async {
    final token = await _resolveAuthToken();
    if (token.isEmpty) {
      throw const RouteSubmissionException('Session expired. Please sign out and sign in again.');
    }
    final response = await _http
        .post(
          Uri.parse('$_apiBaseUrl/drivers/select-assignment'),
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'bus_id': ?busId,
            'route_id': ?routeId,
          }),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode >= 200 && response.statusCode < 300) {
      final decoded = jsonDecode(response.body) as Map<String, dynamic>;
      return parseOperatorView(userId, decoded);
    }
    final detail = _extractErrorDetail(response.body) ??
        'Unable to update bus/route assignment (HTTP ${response.statusCode}).';
    throw RouteSubmissionException(detail);
  }

  @override
  Future<String?> suggestLandmark({required double latitude, required double longitude}) async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(_prefTokenKey);

    if (token != null && token.isNotEmpty) {
      try {
        final response = await _http
            .get(
              Uri.parse('$_apiBaseUrl/coordinators/reverse-geocode?lat=$latitude&lng=$longitude'),
              headers: {'Authorization': 'Bearer $token'},
            )
            .timeout(const Duration(seconds: 5));
        if (response.statusCode >= 200 && response.statusCode < 300) {
          final body = jsonDecode(response.body) as Map<String, dynamic>;
          final suggestion = parseLandmarkResponse(body);
          if (suggestion != null) return suggestion;
        }
      } catch (_) {
        // Fall through to Nominatim reverse geocoding when backend lookup is unavailable.
      }
    }

    try {
      final response = await _http
          .get(
            Uri.parse(
              'https://nominatim.openstreetmap.org/reverse?format=jsonv2&lat=$latitude&lon=$longitude&addressdetails=1&zoom=18&accept-language=en',
            ),
            headers: const {
              'Accept': 'application/json',
              'User-Agent': 'YellowBird-SchoolBusTracker/1.0',
            },
          )
          .timeout(const Duration(seconds: 6));
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final body = jsonDecode(response.body) as Map<String, dynamic>;
        return parseNominatimLandmark(body);
      }
    } catch (_) {
      // Allow manual naming offline when reverse geocoding fails.
    }
    return null;
  }

  static String? parseLandmarkResponse(Map<String, dynamic> body) {
    final landmark = (body['landmark'] as String?)?.trim();
    if (landmark != null && landmark.isNotEmpty) {
      return landmark.toLowerCase().startsWith('near ') ? landmark : 'Near $landmark';
    }
    final name = (body['name'] as String?)?.trim();
    if (name != null && name.isNotEmpty) return name;
    final locality = (body['locality'] as String?)?.trim();
    if (locality != null && locality.isNotEmpty) return locality;
    return null;
  }

  static String? parseNominatimLandmark(Map<String, dynamic> json) {
    final addr = (json['address'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
    final landmark = (json['name'] as String?) ??
        (addr['amenity'] as String?) ??
        (addr['building'] as String?);
    if (landmark != null && landmark.trim().isNotEmpty) {
      return 'Near ${landmark.trim()}';
    }
    final road = (addr['road'] as String?) ??
        (addr['neighbourhood'] as String?) ??
        (addr['suburb'] as String?);
    if (road != null && road.trim().isNotEmpty) {
      return road.trim();
    }
    final locality = (addr['suburb'] as String?) ??
        (addr['city_district'] as String?) ??
        (addr['city'] as String?) ??
        (addr['town'] as String?);
    if (locality != null && locality.trim().isNotEmpty) {
      return locality.trim();
    }
    return null;
  }

  @override
  Future<void> submitCoordinatorRoute({
    required String coordinatorUid,
    required String busId,
    required String submissionId,
    required String routeName,
    required List<RouteDraftStop> stops,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(_prefTokenKey)?.trim() ?? '';
    final cleanName = routeName.trim();
    final normalizedStops = stops
        .map((s) => {
              'latitude': s.latitude,
              'longitude': s.longitude,
              'name': s.name.trim(),
            })
        .toList(growable: false);

    String? backendError;
    if (token.isNotEmpty) {
      try {
        final response = await _http
            .post(
              Uri.parse('$_apiBaseUrl/coordinators/submissions'),
              headers: {
                'Authorization': 'Bearer $token',
                'Content-Type': 'application/json',
              },
              body: jsonEncode({
                'submission_id': submissionId,
                'bus_id': busId,
                'name': cleanName,
                'stops': normalizedStops,
              }),
            )
            .timeout(const Duration(seconds: 30));

        if (response.statusCode >= 200 && response.statusCode < 300) {
          return;
        }
        if (response.statusCode == 401) {
          backendError = 'Session expired. Please sign out and sign in again.';
        } else {
          final parsedDetail = _extractErrorDetail(response.body);
          backendError = parsedDetail ?? 'Could not submit route (HTTP ${response.statusCode}).';
          if (response.statusCode == 400 || response.statusCode == 403 || response.statusCode == 422) {
            throw RouteSubmissionException(backendError);
          }
        }
      } on RouteSubmissionException {
        rethrow;
      } catch (_) {
        backendError ??= 'Unable to reach server.';
      }
    }

    // Fallback to direct Firestore submission when client custom claims allow it.
    try {
      final docRef = _firestore
          .collection('coordinator_views')
          .doc(coordinatorUid)
          .collection('submissions')
          .doc(submissionId);
      await _firestore.runTransaction((tx) async {
        final existing = await tx.get(docRef);
        if (!existing.exists) {
          tx.set(docRef, {
            'bus_id': busId,
            'name': cleanName,
            'stops': normalizedStops,
            'submitted_at': FieldValue.serverTimestamp(),
          });
        }
      });
      return;
    } catch (_) {
      if (backendError != null) {
        throw RouteSubmissionException(backendError);
      }
      throw const RouteSubmissionException('Could not submit route. Check internet and try again.');
    }
  }

  @override
  Future<RouteSummary> updateCoordinatorApprovedRoute({
    required String routeId,
    required String routeName,
    required List<RouteDraftStop> stops,
  }) async {
    final token = await _resolveAuthToken();
    if (token.isEmpty) {
      throw const RouteSubmissionException('Session expired. Please sign out and sign in again.');
    }

    final normalizedStops = stops
        .map(
          (s) => {
            if (s.stopId != null && s.stopId!.trim().isNotEmpty) 'stop_id': s.stopId!.trim(),
            'name': s.name.trim(),
            'latitude': s.latitude,
            'longitude': s.longitude,
            if (s.suggestedLandmark != null && s.suggestedLandmark!.trim().isNotEmpty)
              'landmark': s.suggestedLandmark!.trim(),
          },
        )
        .toList(growable: false);

    try {
      final response = await _http
          .put(
            Uri.parse('$_apiBaseUrl/coordinators/routes/$routeId'),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'name': routeName.trim(),
              'stops': normalizedStops,
            }),
          )
          .timeout(const Duration(seconds: 30));

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final decoded = jsonDecode(response.body) as Map<String, dynamic>;
        final routeMap = (decoded['route'] as Map?)?.cast<String, dynamic>();
        if (routeMap != null) {
          return _parseRoute(routeMap);
        }
        return RouteSummary(
          id: routeId,
          name: routeName.trim(),
          version: 1,
          stops: const [],
        );
      }

      if (response.statusCode == 401) {
        throw const RouteSubmissionException('Session expired. Please sign out and sign in again.');
      }
      final detail = _extractErrorDetail(response.body) ??
          'Unable to save route changes (HTTP ${response.statusCode}).';
      throw RouteSubmissionException(detail);
    } on RouteSubmissionException {
      rethrow;
    } catch (_) {
      throw const RouteSubmissionException('Unable to reach server. Check internet and try again.');
    }
  }

  static String? _extractErrorDetail(String rawBody) {
    if (rawBody.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(rawBody);
      if (decoded is Map && decoded['detail'] is String) {
        final detail = (decoded['detail'] as String).trim();
        if (detail.isNotEmpty) return detail;
      }
    } catch (_) {
      // Ignore non-JSON error responses.
    }
    return null;
  }

  Future<_CoordinatorFallbackResult> _fetchCoordinatorFallback({
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(_prefTokenKey);
    if (token == null || token.isEmpty) {
      return const _CoordinatorFallbackResult(
        status: _FallbackStatus.failed,
        errorMessage: 'Coordinator session token missing. Please sign out and sign in again.',
      );
    }
    try {
      final response = await _http
          .get(
            Uri.parse('$_apiBaseUrl/coordinators/me'),
            headers: {'Authorization': 'Bearer $token'},
          )
          .timeout(timeout);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return _CoordinatorFallbackResult(
          status: _FallbackStatus.ok,
          data: jsonDecode(response.body) as Map<String, dynamic>,
        );
      }
      if (response.statusCode == 404) {
        return const _CoordinatorFallbackResult(status: _FallbackStatus.notAssigned);
      }
      return _CoordinatorFallbackResult(
        status: _FallbackStatus.failed,
        errorMessage: 'Unable to load coordinator bus assignment (HTTP ${response.statusCode}).',
      );
    } catch (_) {
      return const _CoordinatorFallbackResult(
        status: _FallbackStatus.failed,
        errorMessage: 'Unable to reach server for coordinator workspace. Check internet and tap Retry.',
      );
    }
  }

  /// Maps raw Firestore `driver_views` / `coordinator_views` JSON into [OperatorWorkspace].
  static OperatorWorkspace parseOperatorView(String uid, Map<String, dynamic> data) {
    final driverMap = (data['driver'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
    final busMap = (data['bus'] as Map?)?.cast<String, dynamic>();
    final routeMap = (data['route'] as Map?)?.cast<String, dynamic>();
    final connMap = (data['connections'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};

    final profile = OperatorProfileInfo(
      id: (driverMap['id'] as String?) ?? uid,
      userId: (driverMap['user_id'] as String?) ?? uid,
      assignedBusId: driverMap['assigned_bus_id'] as String?,
      licenseNumber: driverMap['license_number'] as String?,
      status: (driverMap['status'] as String?) ?? 'available',
      emergencyContact: driverMap['emergency_contact'] as String?,
    );

    final assignedBus = busMap != null
        ? _parseBus(busMap, routeName: connMap['route_name'] as String? ?? routeMap?['name'] as String?)
        : null;

    final authorizedBuses = <BusInfo>[
      ?assignedBus,
      ..._parseBusList(data['authorized_buses'], defaultRouteName: routeMap?['name'] as String?),
    ];
    final uniqueBuses = <String, BusInfo>{
      for (final bus in authorizedBuses) bus.id: bus,
    }.values.toList(growable: false);

    final primaryRoute = routeMap != null ? _parseRoute(routeMap) : null;
    final authorizedRoutes = <RouteSummary>[
      if (primaryRoute != null && primaryRoute.isActive) primaryRoute,
      ..._parseRouteList(data['authorized_routes']).where((r) => r.isActive),
    ];
    final uniqueRoutes = <String, RouteSummary>{
      for (final route in authorizedRoutes) route.id: route,
    }.values.toList(growable: false);

    final rawStudents = (connMap['students'] as List?) ?? const [];
    final passengers = rawStudents
        .whereType<Map>()
        .map((item) => item.cast<String, dynamic>())
        .map(
          (item) => PassengerManifestItem(
            studentId: (item['student_id'] as String?) ?? '',
            studentName: (item['student_name'] as String?) ?? 'Student',
            className: item['class_name'] as String?,
            section: item['section'] as String?,
            rollNumber: item['roll_number'] as String?,
            pickupStopName: item['pickup_stop_name'] as String?,
            dropStopName: item['drop_stop_name'] as String?,
            parentUserId: item['parent_user_id'] as String?,
            parentName: item['parent_name'] as String?,
            parentPhone: item['parent_phone'] as String?,
            parentEmail: item['parent_email'] as String?,
          ),
        )
        .toList(growable: false);

    final parentIds = ((data['parent_user_ids'] as List?) ?? const [])
        .whereType<String>()
        .where((id) => id.isNotEmpty)
        .toList(growable: false);

    return OperatorWorkspace(
      profile: profile,
      assignedBus: assignedBus,
      authorizedBuses: uniqueBuses,
      authorizedRoutes: uniqueRoutes,
      passengers: passengers,
      parentUserIds: parentIds,
    );
  }

  static BusInfo _parseBus(Map<String, dynamic> map, {String? routeName}) {
    return BusInfo(
      id: (map['id'] as String?) ?? '',
      busNumber: (map['bus_number'] as String?) ?? 'Bus',
      schoolId: map['school_id'] as String?,
      registrationNumber: map['registration_number'] as String?,
      model: map['model'] as String?,
      assignedRouteId: map['assigned_route_id'] as String?,
      routeName: (map['route_name'] as String?) ?? routeName,
      capacity: (map['capacity'] as num?)?.toInt(),
      status: map['status'] as String?,
    );
  }

  static List<BusInfo> _parseBusList(dynamic raw, {String? defaultRouteName}) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((m) => _parseBus(m.cast<String, dynamic>(), routeName: defaultRouteName))
        .where((b) => b.id.isNotEmpty)
        .toList(growable: false);
  }

  static RouteSummary _parseRoute(Map<String, dynamic> map) {
    final rawStops = (map['stops'] as List?) ?? const [];
    final stops = rawStops
        .whereType<Map>()
        .map((m) => m.cast<String, dynamic>())
        .map(
          (m) => BusStopItem(
            stopId: (m['stop_id'] as String?) ?? '',
            name: (m['name'] as String?) ?? 'Stop',
            latitude: (m['latitude'] as num?)?.toDouble() ?? 0.0,
            longitude: (m['longitude'] as num?)?.toDouble() ?? 0.0,
            sequenceOrder: (m['sequence_order'] as num?)?.toInt() ?? 0,
            landmark: m['landmark'] as String?,
          ),
        )
        .toList(growable: false)
      ..sort((a, b) => a.sequenceOrder.compareTo(b.sequenceOrder));

    final statusRaw = (map['status'] as String?)?.toLowerCase();
    final isActive = map['is_active'] != false && (statusRaw == null || statusRaw == 'active');

    return RouteSummary(
      id: (map['id'] as String?) ?? '',
      name: (map['name'] as String?) ?? 'Assigned Route',
      version: (map['version'] as num?)?.toInt() ?? 1,
      stops: stops,
      routeNumber: map['route_number'] as String?,
      isActive: isActive,
    );
  }

  static List<RouteSummary> _parseRouteList(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((m) => _parseRoute(m.cast<String, dynamic>()))
        .where((r) => r.id.isNotEmpty)
        .toList(growable: false);
  }
}

enum _FallbackStatus { ok, notAssigned, failed }

class _CoordinatorFallbackResult {
  const _CoordinatorFallbackResult({
    required this.status,
    this.data,
    this.errorMessage,
  });

  final _FallbackStatus status;
  final Map<String, dynamic>? data;
  final String? errorMessage;
}
