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

/// Firestore & backend-synced [RiderRepository] reading the authenticated user's
/// `rider_views/{uid}` (or `parent_views/{uid}`), live school-wide buses/routes overview,
/// and route stops without exposing other students' private records (§11, §13).
class FirebaseRiderRepository implements RiderRepository {
  FirebaseRiderRepository({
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
  Future<RiderProfile?> fetchRiderProfile(AppUser user) async {
    if (!user.role.isRider) {
      return null;
    }

    RiderProfile? resolved;
    if (_canUseFirestore) {
      try {
        final riderSnap = await FirestoreReadHelper.getDocFast(
          _firestore.collection('rider_views').doc(user.id),
        );
        if (riderSnap != null && riderSnap.exists && riderSnap.data() != null) {
          resolved = parseRiderView(user, riderSnap.data()!);
        }
      } on FirebaseException catch (e) {
        if (e.code != 'permission-denied') rethrow;
      }

      if (resolved == null) {
        // Backwards-compatible transition read for migrated Student/Parent records (§11, §17).
        try {
          final parentSnap = await FirestoreReadHelper.getDocFast(
            _firestore.collection('parent_views').doc(user.id),
          );
          if (parentSnap != null && parentSnap.exists && parentSnap.data() != null) {
            resolved = parseParentTransitionView(user, parentSnap.data()!);
          }
        } on FirebaseException catch (e) {
          if (e.code != 'permission-denied') rethrow;
        }
      }
    }

    resolved ??= RiderProfile(
      userId: user.id,
      role: user.role,
      fullName: user.fullName,
      schoolId: user.schoolId,
    );
    return _attachSchoolCoordinates(resolved);
  }

  Future<RiderProfile> _attachSchoolCoordinates(RiderProfile profile) async {
    final schoolId = profile.schoolId?.trim() ?? '';
    if (!_canUseFirestore || schoolId.isEmpty || profile.schoolLatitude != null) {
      return profile;
    }
    try {
      final snap = await FirestoreReadHelper.getDocFast(
        _firestore.collection('schools').doc(schoolId),
      );
      final data = snap?.data();
      if (data == null) return profile;
      final lat = (data['latitude'] as num?)?.toDouble();
      final lng = (data['longitude'] as num?)?.toDouble();
      final name = (data['name'] as String?)?.trim();
      return profile.withSchoolLocation(
        schoolName: (name != null && name.isNotEmpty) ? name : null,
        schoolLatitude: (lat != null && lat != 0.0) ? lat : null,
        schoolLongitude: (lng != null && lng != 0.0) ? lng : null,
      );
    } catch (_) {
      return profile;
    }
  }

  @override
  Future<RouteSummary?> fetchRouteById(String routeId) async {
    // Firestore-first so View Trip & assigned routes open at native Firebase speed (~100–300 ms).
    if (_canUseFirestore) {
      try {
        final snap = await FirestoreReadHelper.getDocFast(_firestore.collection('routes').doc(routeId));
        if (snap != null && snap.exists && snap.data() != null) {
          return _parseRouteSummary(routeId, snap.data()!);
        }
      } on FirebaseException catch (e) {
        if (e.code != 'permission-denied') rethrow;
      }
    }

    // Fallback to backend only when Firestore route mirror is unavailable.
    final token = await _resolveAuthToken();
    if (token.isNotEmpty) {
      try {
        final overviewRes = await _http
            .get(
              Uri.parse('$_apiBaseUrl/routes/campus-overview'),
              headers: {'Authorization': 'Bearer $token'},
            )
            .timeout(const Duration(seconds: 10));
        if (overviewRes.statusCode >= 200 && overviewRes.statusCode < 300) {
          final body = jsonDecode(overviewRes.body) as Map<String, dynamic>;
          final rawRoutes = (body['routes'] as List?) ?? const [];
          for (final item in rawRoutes.whereType<Map>()) {
            final map = item.cast<String, dynamic>();
            if (map['id'] == routeId) {
              return _parseRouteSummary(routeId, map);
            }
          }
        }
      } catch (_) {}

      try {
        final stopsRes = await _http
            .get(
              Uri.parse('$_apiBaseUrl/routes/$routeId/stops'),
              headers: {'Authorization': 'Bearer $token'},
            )
            .timeout(const Duration(seconds: 10));
        if (stopsRes.statusCode >= 200 && stopsRes.statusCode < 300) {
          final rawList = jsonDecode(stopsRes.body) as List;
          final stops = rawList
              .whereType<Map>()
              .map((m) => m.cast<String, dynamic>())
              .map((m) {
                final nested = (m['stop'] as Map?)?.cast<String, dynamic>() ?? m;
                return BusStopItem(
                  stopId: (m['stop_id'] as String?) ?? (nested['id'] as String?) ?? '',
                  name: (nested['name'] as String?) ?? 'Stop',
                  latitude: (nested['latitude'] as num?)?.toDouble() ?? 0.0,
                  longitude: (nested['longitude'] as num?)?.toDouble() ?? 0.0,
                  sequenceOrder: (m['sequence_order'] as num?)?.toInt() ?? 0,
                  landmark: nested['landmark'] as String?,
                );
              })
              .toList(growable: false)
            ..sort((a, b) => a.sequenceOrder.compareTo(b.sequenceOrder));
          if (stops.isNotEmpty) {
            return RouteSummary(
              id: routeId,
              name: 'Assigned Route',
              version: 1,
              stops: stops,
            );
          }
        }
      } catch (_) {}
    }
    return null;
  }

  @override
  Future<List<CampusBusOverview>> fetchCampusOverview(String schoolId) async {
    // Firestore-first so Student & Staff active/campus bus directory loads instantaneously.
    if (_canUseFirestore && schoolId.isNotEmpty) {
      try {
        final snap = await FirestoreReadHelper.getQueryFast(
          _firestore.collection('buses').where('school_id', isEqualTo: schoolId),
        );
        if (snap != null) {
          final items = snap.docs
              .map((d) => _parseCampusBus({...d.data(), 'bus_id': d.data()['id'] ?? d.id}))
              .where((b) => b.busId.isNotEmpty)
              .toList(growable: false)
            ..sort((a, b) => a.busNumber.compareTo(b.busNumber));
          return items;
        }
      } on FirebaseException catch (e) {
        if (e.code != 'permission-denied') rethrow;
      }
    }

    return await refreshCampusOverviewFromBackend(schoolId) ?? const [];
  }

  @override
  Future<List<RouteSummary>> fetchCampusRoutes(String schoolId) async {
    if (_canUseFirestore && schoolId.isNotEmpty) {
      try {
        final snap = await FirestoreReadHelper.getQueryFast(
          _firestore.collection('routes').where('school_id', isEqualTo: schoolId),
        );
        if (snap != null && snap.docs.isNotEmpty) {
          final items = snap.docs
              .map((d) => _parseRouteSummary(d.data()['id'] as String? ?? d.id, d.data()))
              .where((r) => r.id.isNotEmpty && r.isActive)
              .toList(growable: false)
            ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
          if (items.isNotEmpty) return items;
        }
      } on FirebaseException catch (e) {
        if (e.code != 'permission-denied') rethrow;
      }
    }

    final directory = await refreshCampusDirectoryFromBackend(schoolId);
    return directory?.routes ?? const [];
  }

  /// Real-time Firestore stream of school buses & stops so Students/Staff immediately see
  /// route stop updates pushed by the Coordinator without re-logging in.
  Stream<List<CampusBusOverview>> watchCampusOverview(String schoolId) {
    if (!_canUseFirestore || schoolId.isEmpty) {
      return const Stream.empty();
    }
    return _firestore
        .collection('buses')
        .where('school_id', isEqualTo: schoolId)
        .snapshots()
        .map((snap) {
          final items = snap.docs
              .map((d) => _parseCampusBus({...d.data(), 'bus_id': d.data()['id'] ?? d.id}))
              .where((b) => b.busId.isNotEmpty)
              .toList(growable: false)
            ..sort((a, b) => a.busNumber.compareTo(b.busNumber));
          return items;
        });
  }

  /// Real-time Firestore stream of all active school routes so newly added or edited routes
  /// appear automatically in Student and Staff portals.
  Stream<List<RouteSummary>> watchCampusRoutes(String schoolId) {
    if (!_canUseFirestore || schoolId.isEmpty) {
      return const Stream.empty();
    }
    return _firestore
        .collection('routes')
        .where('school_id', isEqualTo: schoolId)
        .snapshots()
        .map((snap) {
          final items = snap.docs
              .map((d) => _parseRouteSummary(d.data()['id'] as String? ?? d.id, d.data()))
              .where((r) => r.id.isNotEmpty && r.isActive)
              .toList(growable: false)
            ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
          return items;
        });
  }

  /// Fetches both campus buses and all active routes from PostgreSQL in one request.
  Future<({List<CampusBusOverview> buses, List<RouteSummary> routes})?>
      refreshCampusDirectoryFromBackend(String schoolId) async {
    final token = await _resolveAuthToken();
    if (token.isEmpty) return null;
    try {
      final uri = Uri.parse(
        schoolId.isNotEmpty
            ? '$_apiBaseUrl/routes/campus-overview?school_id=$schoolId'
            : '$_apiBaseUrl/routes/campus-overview',
      );
      final response = await _http
          .get(uri, headers: {'Authorization': 'Bearer $token'})
          .timeout(const Duration(seconds: 10));
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final decoded = jsonDecode(response.body) as Map<String, dynamic>;
        final rawBuses = (decoded['buses'] as List?) ?? const [];
        final rawRoutes = (decoded['routes'] as List?) ?? const [];
        final buses = rawBuses
            .whereType<Map>()
            .map((m) => _parseCampusBus(m.cast<String, dynamic>()))
            .where((b) => b.busId.isNotEmpty)
            .toList(growable: false)
          ..sort((a, b) => a.busNumber.compareTo(b.busNumber));
        final routes = rawRoutes
            .whereType<Map>()
            .map((m) => m.cast<String, dynamic>())
            .map((m) => _parseRouteSummary((m['id'] as String?) ?? '', m))
            .where((r) => r.id.isNotEmpty && r.isActive)
            .toList(growable: false)
          ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        return (buses: buses, routes: routes);
      }
    } catch (_) {}
    return null;
  }

  /// Background refresh from PostgreSQL so Student & Staff always see newly approved
  /// buses/routes even if Firestore mirror sync is still propagating.
  Future<List<CampusBusOverview>?> refreshCampusOverviewFromBackend(String schoolId) async {
    final dir = await refreshCampusDirectoryFromBackend(schoolId);
    return dir?.buses;
  }

  static RouteSummary _parseRouteSummary(String routeId, Map<String, dynamic> data) {
    final rawStops = (data['stops'] as List?) ?? const [];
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

    return RouteSummary(
      id: (data['id'] as String?) ?? routeId,
      name: (data['name'] as String?) ?? 'Route',
      version: (data['version'] as num?)?.toInt() ?? 1,
      stops: stops,
      routeNumber: data['route_number'] as String?,
      isActive: data['is_active'] != false,
    );
  }

  static CampusBusOverview _parseCampusBus(Map<String, dynamic> map) {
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

    return CampusBusOverview(
      busId: (map['bus_id'] as String?) ?? (map['id'] as String?) ?? '',
      busNumber: (map['bus_number'] as String?) ?? 'Bus',
      schoolId: map['school_id'] as String?,
      registrationNumber: map['registration_number'] as String?,
      status: map['status'] as String?,
      assignedRouteId: map['assigned_route_id'] as String?,
      assignedRouteName: map['assigned_route_name'] as String?,
      routeVersion: (map['route_version'] as num?)?.toInt() ?? 1,
      routeGeometry: map['route_geometry'] as String?,
      driverName: map['driver_name'] as String?,
      stops: stops,
    );
  }

  /// Maps Firestore `rider_views/{uid}` JSON while preserving trusted [AppUser.role].
  static RiderProfile parseRiderView(AppUser user, Map<String, dynamic> data) {
    final className = data['class_name'] as String?;
    final section = data['section'] as String?;
    final department = data['department'] as String?;
    final label = department ??
        (className != null && className.isNotEmpty
            ? (section != null && section.isNotEmpty ? '$className-$section' : className)
            : null);

    return RiderProfile(
      userId: user.id,
      role: user.role,
      fullName: (data['full_name'] as String?) ?? user.fullName,
      schoolId: (data['school_id'] as String?) ?? user.schoolId,
      assignedBusId: data['assigned_bus_id'] as String?,
      assignedBusNumber: data['assigned_bus_number'] as String?,
      assignedRouteId: data['assigned_route_id'] as String?,
      assignedRouteName: data['assigned_route_name'] as String?,
      pickupStopId: data['pickup_stop_id'] as String?,
      pickupStopName: data['pickup_stop_name'] as String?,
      dropStopId: data['drop_stop_id'] as String?,
      dropStopName: data['drop_stop_name'] as String?,
      departmentOrClass: label,
    );
  }

  /// Extracts primary rider stop/bus assignment from `parent_views/{uid}` safely.
  static RiderProfile parseParentTransitionView(AppUser user, Map<String, dynamic> data) {
    final rawChildren = (data['children'] as List?) ?? const [];
    if (rawChildren.isEmpty || rawChildren.first is! Map) {
      return RiderProfile(
        userId: user.id,
        role: user.role,
        fullName: user.fullName,
        schoolId: user.schoolId,
      );
    }
    final first = (rawChildren.first as Map).cast<String, dynamic>();
    final className = first['class_name'] as String?;
    final section = first['section'] as String?;
    return RiderProfile(
      userId: user.id,
      role: user.role,
      fullName: (first['student_name'] as String?) ?? user.fullName,
      schoolId: user.schoolId,
      assignedBusId: first['bus_id'] as String?,
      assignedBusNumber: first['bus_number'] as String?,
      assignedRouteId: first['route_id'] as String?,
      assignedRouteName: first['route_name'] as String?,
      pickupStopId: first['pickup_stop_id'] as String?,
      pickupStopName: first['pickup_stop_name'] as String?,
      dropStopId: first['drop_stop_id'] as String?,
      dropStopName: first['drop_stop_name'] as String?,
      departmentOrClass: className != null && className.isNotEmpty
          ? (section != null && section.isNotEmpty ? '$className-$section' : className)
          : null,
    );
  }
}
