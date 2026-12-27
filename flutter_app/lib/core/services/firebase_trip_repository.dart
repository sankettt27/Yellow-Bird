import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart' as fb_auth;
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/trips/bidirectional_trip_engine.dart';
import '../config/app_constants.dart';
import '../models/domain_models.dart';
import 'firebase_auth_repository.dart';
import 'firestore_read_helper.dart';
import 'service_contracts.dart';

/// Firestore-backed [TripRepository] persisting trips in `trips/{tripId}` (with
/// embedded directional `stop_timeline` and `direction` metadata) plus best-effort
/// Firestore `live_buses/{busId}`, RTDB `live_buses/{busId}`, and backend `/tracking/live-sync`
/// mirrors so Driver, Student, Staff, and Admin Live Tracking stay in sync.
class FirebaseTripRepository implements TripRepository {
  FirebaseTripRepository({
    FirebaseFirestore? firestore,
    FirebaseDatabase? database,
    http.Client? httpClient,
    String? apiBaseUrl,
  })  : _firestoreOverride = firestore,
        _databaseOverride = database,
        _http = httpClient ?? http.Client(),
        _apiBaseUrl = (apiBaseUrl ?? AppConstants.defaultApiBaseUrl).replaceAll(RegExp(r'/+$'), '');

  static const String _prefTokenKey = 'yb_access_token';

  final FirebaseFirestore? _firestoreOverride;
  final FirebaseDatabase? _databaseOverride;
  final http.Client _http;
  final String _apiBaseUrl;

  FirebaseFirestore get _firestore => _firestoreOverride ?? FirebaseFirestore.instance;

  FirebaseDatabase? get _database {
    if (_databaseOverride != null) return _databaseOverride;
    if (Firebase.apps.isEmpty) return null;
    try {
      return FirebaseDatabase.instanceFor(
        app: Firebase.app(),
        databaseURL: AppConstants.firebaseRtdbUrl,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<ActiveTripSummary?> fetchMyActiveTrip(String driverUserId) async {
    final snap = await FirestoreReadHelper.getQueryFast(
      _firestore.collection('trips').where('driver_user_id', isEqualTo: driverUserId),
    );
    if (snap == null) return null;

    final nowUtc = DateTime.now().toUtc();
    final inProgress = snap.docs
        .map((d) => docToActiveTrip(d.id, d.data(), nowUtc: nowUtc))
        .whereType<ActiveTripSummary>()
        .toList(growable: false)
      ..sort((a, b) {
        final aMs = a.startedAt?.millisecondsSinceEpoch ?? 0;
        final bMs = b.startedAt?.millisecondsSinceEpoch ?? 0;
        return bMs.compareTo(aMs);
      });

    return inProgress.isNotEmpty ? inProgress.first : null;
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
    try {
      final existing = await fetchMyActiveTrip(driverUserId);
      if (existing != null) {
        return existing;
      }
    } on FirebaseException catch (e) {
      if (e.code != 'permission-denied') rethrow;
    }

    if (routeId.isNotEmpty) {
      try {
        final routeSnap = await FirestoreReadHelper.getQueryFast(
          _firestore.collection('trips').where('route_id', isEqualTo: routeId),
        );
        if (routeSnap != null) {
          final nowUtc = DateTime.now().toUtc();
          for (final doc in routeSnap.docs) {
            final active = docToActiveTrip(doc.id, doc.data(), nowUtc: nowUtc);
            if (active == null) continue;
            if (!active.isOwnedByDriver(userId: driverUserId, profileDriverId: driverId)) {
              throw RouteSubmissionException(
                'Route $routeName already has an active trip with Bus ${active.busNumber}. Select another route.',
              );
            }
          }
        }
      } on FirebaseException catch (e) {
        if (e.code != 'permission-denied') rethrow;
      }
    }

    final tripId = _generateUuidV4();
    final startedAt = DateTime.now().toUtc();
    final nowIso = startedAt.toIso8601String();
    final initialTimeline = BidirectionalTripEngine.buildInitialTimeline(
      canonicalStops: canonicalStops,
      direction: direction,
    );
    final firstUpcoming = initialTimeline.isNotEmpty ? initialTimeline.first.stop.name : null;

    final legacyPayload = buildLegacyTripPayload(
      tripId: tripId,
      busId: busId,
      driverId: driverId,
      driverUserId: driverUserId,
      routeId: routeId,
      schoolId: schoolId,
      direction: direction,
      nowIso: nowIso,
    );

    final fullPayload = buildFullTripPayload(
      legacyPayload: legacyPayload,
      busNumber: busNumber,
      routeName: routeName,
      routeVersion: routeVersion,
      encodedPolyline: encodedPolyline,
      direction: direction,
      timeline: initialTimeline,
      currentStopName: null,
      upcomingStopName: firstUpcoming,
      initialLocation: initialLocation,
    );

    final tripRef = _firestore.collection('trips').doc(tripId);
    await _runWithAuthRefresh(() async {
      try {
        await tripRef.set(fullPayload).timeout(const Duration(seconds: 6));
      } on FirebaseException catch (e) {
        if (e.code != 'permission-denied') rethrow;
        // Fallback to exact `firebaseMobile.ts` fields if strict rules restrict extra keys.
        await tripRef.set(legacyPayload).timeout(const Duration(seconds: 6));
      } on TimeoutException {
        // Firestore local persistence queues offline/slow writes cleanly.
      }
    });

    // Best-effort `live_buses/{busId}` start mirror (Firestore + RTDB + backend live-sync).
    // Always write explicit `service_state: 'active'` and `ended_at: null` so a newly started
    // trip never inherits leftover `stopped` / `TRIP_ENDED` fields from a previous trip.
    final hasFix = initialLocation != null && initialLocation.hasValidCoordinates;
    final updatedMs = (initialLocation?.capturedAt ?? startedAt).millisecondsSinceEpoch;
    final livePacket = <String, dynamic>{
      'bus_id': busId,
      'bus_number': busNumber,
      'trip_id': tripId,
      'driver_id': driverId,
      'driver_user_id': driverUserId,
      'route_id': routeId,
      'route_name': routeName,
      'route_version': routeVersion,
      'direction': direction.wireValue,
      'school_id': schoolId,
      'status': 'in_progress',
      'event_type': 'TRIP_STARTED',
      'service_state': 'active',
      'gps_status': hasFix ? 'active' : 'acquiring',
      'location_enabled': hasFix,
      'ended_at': null,
      'speed': 0.0,
      if (hasFix) ...{
        'latitude': initialLocation.latitude,
        'longitude': initialLocation.longitude,
        'accuracy': initialLocation.accuracyMeters.round(),
        'heading': initialLocation.heading.round(),
      },
      'current_stop_name': null,
      'upcoming_stop_name': firstUpcoming,
      'updated_at_ms': updatedMs,
      'heartbeat_at_ms': startedAt.millisecondsSinceEpoch,
    };

    try {
      await _firestore
          .collection('live_buses')
          .doc(busId)
          .set(livePacket, SetOptions(merge: true))
          .timeout(const Duration(seconds: 4));
    } catch (_) {}

    unawaited(_mirrorRtdbLiveBus(busId, livePacket));
    unawaited(
      _postBackendLiveSync(
        {
          'bus_id': busId,
          'trip_id': tripId,
          'event_type': 'TRIP_STARTED',
          'latitude': initialLocation?.latitude ?? 0.0,
          'longitude': initialLocation?.longitude ?? 0.0,
          'speed': 0.0,
          'heading': initialLocation?.heading ?? 0.0,
          'accuracy': initialLocation?.accuracyMeters ?? 0.0,
          'status': 'in_progress',
          'gps_status': hasFix ? 'active' : 'acquiring',
          'service_state': 'active',
          'route_id': routeId,
          'route_name': routeName,
          'direction': direction.wireValue,
          'upcoming_stop_name': firstUpcoming,
          'timestamp_ms': updatedMs,
        },
        timeout: const Duration(seconds: 25),
      ),
    );

    return ActiveTripSummary(
      tripId: tripId,
      busId: busId,
      busNumber: busNumber,
      routeId: routeId,
      routeName: routeName,
      direction: direction,
      health: TelemetryHealth.live,
      routeVersion: routeVersion,
      schoolId: schoolId,
      driverId: driverId,
      driverUserId: driverUserId,
      encodedPolyline: encodedPolyline,
      startedAt: startedAt,
      pingsCount: hasFix ? 1 : 0,
      upcomingStopName: firstUpcoming,
      lastFixAt: initialLocation?.capturedAt,
      speedKmh: 0.0,
      initialLatitude: hasFix ? initialLocation.latitude : null,
      initialLongitude: hasFix ? initialLocation.longitude : null,
    );
  }

  @override
  Future<void> syncStopProgressSnapshot({
    required String tripId,
    required String busId,
    required TripDirection direction,
    required List<StopProgressItem> timeline,
  }) async {
    String? currentStopName;
    String? upcomingStopName;
    for (final item in timeline) {
      if (item.status == StopStatus.atStop) {
        currentStopName = item.stop.name;
      } else if (item.status == StopStatus.covered && currentStopName == null) {
        currentStopName = item.stop.name;
      }
      if (upcomingStopName == null &&
          (item.status == StopStatus.arriving ||
              item.status == StopStatus.upcoming ||
              item.status == StopStatus.destination)) {
        upcomingStopName = item.stop.name;
      }
    }

    final timelineMaps = serializeStopTimeline(direction: direction, timeline: timeline);

    try {
      await _runWithAuthRefresh(() async {
        await _firestore.collection('trips').doc(tripId).set(
          {
            'current_stop_name': currentStopName,
            'upcoming_stop_name': upcomingStopName,
            'stop_timeline': timelineMaps,
            'updated_at_ms': DateTime.now().toUtc().millisecondsSinceEpoch,
          },
          SetOptions(merge: true),
        ).timeout(const Duration(seconds: 5));
      });
    } on TimeoutException {
      // Queued in Firestore offline cache.
    } on FirebaseException catch (e) {
      if (e.code != 'permission-denied') rethrow;
    }

    try {
      await _firestore.collection('live_buses').doc(busId).set(
        {
          'bus_id': busId,
          'trip_id': tripId,
          'direction': direction.wireValue,
          'current_stop_name': currentStopName,
          'upcoming_stop_name': upcomingStopName,
          'updated_at_ms': DateTime.now().toUtc().millisecondsSinceEpoch,
        },
        SetOptions(merge: true),
      ).timeout(const Duration(seconds: 4));
    } catch (_) {}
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
  }) async {
    final tsMs = (sampleTime ?? DateTime.now().toUtc()).millisecondsSinceEpoch;
    final packet = <String, dynamic>{
      'bus_id': busId,
      'trip_id': tripId,
      'latitude': latitude,
      'longitude': longitude,
      'speed': speedKmh,
      'heading': heading.round(),
      'accuracy': accuracyMeters.round(),
      'status': 'in_progress',
      'event_type': 'LOCATION_UPDATE',
      'gps_status': gpsStatus,
      'service_state': serviceState,
      'route_name': ?routeName,
      if (direction != null) 'direction': direction.wireValue,
      'current_stop_name': ?currentStopName,
      'upcoming_stop_name': ?upcomingStopName,
      'updated_at_ms': tsMs,
      'heartbeat_at_ms': DateTime.now().toUtc().millisecondsSinceEpoch,
    };
    unawaited(_mirrorRtdbLiveBus(busId, packet));
    try {
      await _firestore.collection('live_buses').doc(busId).set(packet, SetOptions(merge: true));
    } catch (_) {}
    unawaited(
      _postBackendLiveSync({
        'bus_id': busId,
        'trip_id': tripId,
        'event_type': 'LOCATION_UPDATE',
        'latitude': latitude,
        'longitude': longitude,
        'speed': speedKmh,
        'heading': heading,
        'accuracy': accuracyMeters,
        'status': 'in_progress',
        'gps_status': gpsStatus,
        'service_state': serviceState,
        'route_name': routeName,
        'direction': direction?.wireValue,
        'current_stop_name': currentStopName,
        'upcoming_stop_name': upcomingStopName,
        'timestamp_ms': tsMs,
      }),
    );
  }

  @override
  Future<void> endTrip(String tripId, {String? busIdHint}) async {
    final now = DateTime.now().toUtc();
    String? busId = busIdHint;
    if (busId == null || busId.isEmpty) {
      try {
        final tripSnap = await _runWithAuthRefresh(
          () => _firestore
              .collection('trips')
              .doc(tripId)
              .get()
              .timeout(const Duration(seconds: 3)),
        );
        busId = tripSnap.data()?['bus_id'] as String?;
      } catch (_) {}
    }

    try {
      await _runWithAuthRefresh(() async {
        await _firestore.collection('trips').doc(tripId).set(
          {
            'status': 'completed',
            'ended_at': now.toIso8601String(),
            'updated_at_ms': now.millisecondsSinceEpoch,
          },
          SetOptions(merge: true),
        ).timeout(const Duration(seconds: 5));
      });
    } on TimeoutException {
      // Queued locally in Firestore persistence.
    }

    if (busId != null && busId.isNotEmpty) {
      final endPacket = <String, dynamic>{
        'bus_id': busId,
        'trip_id': tripId,
        'status': 'completed',
        'event_type': 'TRIP_ENDED',
        'service_state': 'stopped',
        'location_enabled': false,
        'speed': 0.0,
        'updated_at_ms': now.millisecondsSinceEpoch,
        'heartbeat_at_ms': now.millisecondsSinceEpoch,
      };
      // Dispatch Firestore live_buses, RTDB live_buses, and backend PostgreSQL/FCM completion in parallel
      // so student portals, Live routes, and Live buses update immediately without hanging offline.
      await Future.wait([
        _firestore
            .collection('live_buses')
            .doc(busId)
            .set(endPacket, SetOptions(merge: true))
            .timeout(const Duration(seconds: 3))
            .catchError((_) {}),
        _mirrorRtdbLiveBus(busId, endPacket).timeout(const Duration(seconds: 3)).catchError((_) {}),
        _postBackendLiveSync(
          {
            'bus_id': busId,
            'trip_id': tripId,
            'event_type': 'TRIP_ENDED',
            'status': 'completed',
            'service_state': 'stopped',
            'speed': 0.0,
            'timestamp_ms': now.millisecondsSinceEpoch,
          },
          timeout: const Duration(seconds: 25),
        ),
      ]).timeout(const Duration(seconds: 4), onTimeout: () => const []);
    }
  }

  Future<T> _runWithAuthRefresh<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on fb_auth.FirebaseAuthException catch (e) {
      if (!_isExpiredTokenCode(e.code)) rethrow;
      if (await _tryRefreshFirebaseAuth()) {
        return action();
      }
      rethrow;
    } on FirebaseException catch (e) {
      if (!_isExpiredTokenCode(e.code)) rethrow;
      if (await _tryRefreshFirebaseAuth()) {
        return action();
      }
      rethrow;
    }
  }

  bool _isExpiredTokenCode(String code) {
    final normalized = code.toLowerCase();
    return normalized == 'user-token-expired' ||
        normalized == 'invalid-user-token' ||
        normalized == 'requires-recent-login' ||
        normalized == 'unauthenticated';
  }

  Future<bool> _tryRefreshFirebaseAuth() async {
    if (Firebase.apps.isEmpty) return false;
    return FirebaseAuthRepository.refreshSessionWithBridge(
      firebaseAuth: fb_auth.FirebaseAuth.instance,
      httpClient: _http,
      apiBaseUrl: _apiBaseUrl,
    );
  }

  Future<void> _mirrorRtdbLiveBus(String busId, Map<String, dynamic> packet) async {
    final db = _database;
    if (db == null || busId.isEmpty) return;
    try {
      await db.ref('live_buses/$busId').update(packet);
    } catch (_) {
      // Ignore RTDB client permission errors; backend Service Account live-sync also writes RTDB.
    }
  }

  Future<void> _postBackendLiveSync(
    Map<String, dynamic> body, {
    Duration timeout = const Duration(seconds: 12),
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var token = prefs.getString(_prefTokenKey)?.trim() ?? '';
      if (token.isEmpty && Firebase.apps.isNotEmpty) {
        token = (await fb_auth.FirebaseAuth.instance.currentUser?.getIdToken())?.trim() ?? '';
      }
      if (token.isEmpty) return;
      final uri = Uri.parse('$_apiBaseUrl/tracking/live-sync');
      final encoded = jsonEncode(body);
      var response = await _http
          .post(
            uri,
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: encoded,
          )
          .timeout(timeout);
      if (response.statusCode == 401 && Firebase.apps.isNotEmpty) {
        final refreshed =
            (await fb_auth.FirebaseAuth.instance.currentUser?.getIdToken(true))?.trim() ?? '';
        if (refreshed.isNotEmpty) {
          response = await _http
              .post(
                uri,
                headers: {
                  'Authorization': 'Bearer $refreshed',
                  'Content-Type': 'application/json',
                },
                body: encoded,
              )
              .timeout(timeout);
        }
      }
    } catch (_) {
      // Best-effort sync; local tracking remains resilient offline.
    }
  }

  /// Backend fallback fetching `/tracking/trips/active` so Student/Staff portals still
  /// discover active trips even if Firestore streams lag or client rules block `trips`.
  Future<List<ActiveTripSummary>?> fetchSchoolActiveTripsFromBackend(String schoolId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var token = prefs.getString(_prefTokenKey)?.trim() ?? '';
      if (token.isEmpty && Firebase.apps.isNotEmpty) {
        token = (await fb_auth.FirebaseAuth.instance.currentUser?.getIdToken())?.trim() ?? '';
      }
      if (token.isEmpty) return null;
      final response = await _http
          .get(
            Uri.parse('$_apiBaseUrl/tracking/trips/active'),
            headers: {'Authorization': 'Bearer $token'},
          )
          .timeout(const Duration(seconds: 12));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return null;
      }
      final rawList = jsonDecode(response.body);
      if (rawList is! List) return const [];
      final nowUtc = DateTime.now().toUtc();
      final results = <ActiveTripSummary>[];
      for (final item in rawList.whereType<Map>()) {
        final map = item.cast<String, dynamic>();
        final itemSchool = map['school_id'] as String?;
        if (schoolId.isNotEmpty && itemSchool != null && itemSchool.isNotEmpty && itemSchool != schoolId) {
          continue;
        }
        final startedAt = DateTime.tryParse((map['started_at'] as String?) ?? '');
        if (startedAt != null && nowUtc.difference(startedAt.toUtc()).inHours >= 12) {
          continue;
        }
        results.add(
          ActiveTripSummary(
            tripId: (map['id'] as String?) ?? '',
            busId: (map['bus_id'] as String?) ?? '',
            busNumber: (map['bus_number'] as String?) ?? 'Bus',
            routeId: (map['route_id'] as String?) ?? '',
            routeName: (map['route_name'] as String?) ?? 'Assigned Route',
            direction: TripDirection.fromWire(
              (map['direction'] as String?) ?? (map['trip_type'] as String?),
            ),
            health: TelemetryHealth.live,
            schoolId: itemSchool ?? schoolId,
            driverId: map['driver_id'] as String?,
            driverUserId: map['driver_user_id'] as String?,
            startedAt: startedAt,
            upcomingStopName: map['upcoming_stop_name'] as String?,
            speedKmh: (map['speed_kmh'] as num?)?.toDouble() ?? 0.0,
            initialLatitude: (map['latitude'] as num?)?.toDouble(),
            initialLongitude: (map['longitude'] as num?)?.toDouble(),
          ),
        );
      }
      return results.where((t) => t.tripId.isNotEmpty && t.busId.isNotEmpty).toList(growable: false);
    } catch (_) {
      return null;
    }
  }

  @override
  Stream<List<ActiveTripSummary>> watchSchoolActiveTrips(String schoolId) {
    final controller = StreamController<List<ActiveTripSummary>>.broadcast();
    final tripsDocsByBus = <String, ActiveTripSummary>{};
    final liveDocsByBus = <String, ActiveTripSummary>{};
    final endedTripIdsFromTrips = <String>{};
    final endedTsByBus = <String, int>{};
    final liveTsByBus = <String, int>{};

    void emitMerged() {
      if (controller.isClosed) return;
      final byBus = <String, ActiveTripSummary>{};
      for (final entry in tripsDocsByBus.entries) {
        final busId = entry.key;
        final trip = entry.value;
        final endedTs = endedTsByBus[busId] ?? 0;
        final tripMs = trip.startedAt?.millisecondsSinceEpoch ?? 0;
        if (endedTs > 0 && endedTs >= tripMs && !liveDocsByBus.containsKey(busId)) {
          continue;
        }
        byBus[busId] = trip;
      }
      for (final entry in liveDocsByBus.entries) {
        final busId = entry.key;
        final live = entry.value;
        if (endedTripIdsFromTrips.contains(live.tripId)) {
          continue;
        }
        final existing = byBus[busId];
        if (existing == null) {
          byBus[busId] = live;
        } else {
          // Prefer `trips` stop timeline/polyline metadata while enriching live upcoming stop/speed.
          byBus[busId] = existing.copyWith(
            upcomingStopName: live.upcomingStopName ?? existing.upcomingStopName,
            speedKmh: live.speedKmh > 0 ? live.speedKmh : existing.speedKmh,
          );
        }
      }
      final merged = byBus.values.toList(growable: false)
        ..sort((a, b) {
          final aMs = a.startedAt?.millisecondsSinceEpoch ?? 0;
          final bMs = b.startedAt?.millisecondsSinceEpoch ?? 0;
          return bMs.compareTo(aMs);
        });
      controller.add(merged);
    }

    StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? tripsSub;
    StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? liveSub;

    controller.onListen = () {
      tripsSub = _firestore
          .collection('trips')
          .where('school_id', isEqualTo: schoolId)
          .snapshots()
          .listen(
            (snap) {
              final nowUtc = DateTime.now().toUtc();
              tripsDocsByBus.clear();
              endedTripIdsFromTrips.clear();
              final parsed = <ActiveTripSummary>[];
              for (final d in snap.docs) {
                final raw = d.data();
                if (raw['status'] == 'completed' ||
                    (raw['ended_at'] is String && (raw['ended_at'] as String).isNotEmpty)) {
                  endedTripIdsFromTrips.add((raw['id'] as String?) ?? d.id);
                  continue;
                }
                final trip = docToActiveTrip(d.id, raw, nowUtc: nowUtc);
                if (trip != null) {
                  parsed.add(trip);
                }
              }
              parsed.sort((a, b) {
                final aMs = a.startedAt?.millisecondsSinceEpoch ?? 0;
                final bMs = b.startedAt?.millisecondsSinceEpoch ?? 0;
                return bMs.compareTo(aMs);
              });
              for (final trip in parsed) {
                if (trip.busId.isEmpty) continue;
                tripsDocsByBus.putIfAbsent(trip.busId, () => trip);
              }
              emitMerged();
            },
            onError: (_) {},
          );

      liveSub = _firestore
          .collection('live_buses')
          .where('school_id', isEqualTo: schoolId)
          .snapshots()
          .listen(
            (snap) {
              final nowUtc = DateTime.now().toUtc();
              liveDocsByBus.clear();
              endedTsByBus.clear();
              liveTsByBus.clear();
              for (final d in snap.docs) {
                final raw = d.data();
                final busId = ((raw['bus_id'] as String?) ?? d.id).trim();
                if (busId.isEmpty) continue;
                final statusVal = (raw['status'] as String?)?.toLowerCase();
                final svcVal = (raw['service_state'] as String?)?.toLowerCase();
                final eventVal = (raw['event_type'] as String?)?.toUpperCase();
                final updMs = (raw['updated_at_ms'] as num?)?.toInt() ??
                    (raw['heartbeat_at_ms'] as num?)?.toInt() ??
                    0;
                if (statusVal == 'completed' || svcVal == 'stopped' || eventVal == 'TRIP_ENDED') {
                  if (updMs > (endedTsByBus[busId] ?? 0)) {
                    endedTsByBus[busId] = updMs;
                  }
                  continue;
                }
                final live = liveBusDocToActiveTrip(d.id, raw, nowUtc: nowUtc);
                if (live != null && updMs >= (liveTsByBus[busId] ?? 0)) {
                  liveTsByBus[busId] = updMs;
                  liveDocsByBus[busId] = live;
                }
              }
              emitMerged();
            },
            onError: (_) {},
          );
    };

    controller.onCancel = () async {
      await tripsSub?.cancel();
      await liveSub?.cancel();
      await controller.close();
    };

    return controller.stream;
  }

  static ActiveTripSummary? liveBusDocToActiveTrip(
    String docId,
    Map<String, dynamic> data, {
    DateTime? nowUtc,
  }) {
    final statusVal = (data['status'] as String?)?.toLowerCase();
    final svcVal = (data['service_state'] as String?)?.toLowerCase();
    final eventVal = (data['event_type'] as String?)?.toUpperCase();
    if (statusVal == 'completed' || svcVal == 'stopped' || eventVal == 'TRIP_ENDED') {
      return null;
    }
    if (statusVal != 'in_progress' && svcVal != 'active') {
      return null;
    }
    final updMs = (data['updated_at_ms'] as num?)?.toInt() ??
        (data['heartbeat_at_ms'] as num?)?.toInt();
    final refNow = nowUtc ?? DateTime.now().toUtc();
    DateTime? startedAt;
    if (updMs != null && updMs > 0) {
      final lastTouch = DateTime.fromMillisecondsSinceEpoch(updMs, isUtc: true);
      if (refNow.difference(lastTouch).inHours >= 12) {
        return null;
      }
      startedAt = lastTouch;
    }
    final busId = ((data['bus_id'] as String?) ?? docId).trim();
    if (busId.isEmpty) return null;
    final tripId = ((data['trip_id'] as String?) ?? busId).trim();
    final lat = (data['latitude'] as num?)?.toDouble();
    final lng = (data['longitude'] as num?)?.toDouble();
    final hasValidCoords = lat != null && lng != null && !(lat == 0.0 && lng == 0.0);

    return ActiveTripSummary(
      tripId: tripId.isNotEmpty ? tripId : busId,
      busId: busId,
      busNumber: (data['bus_number'] as String?) ?? 'Bus',
      routeId: (data['route_id'] as String?) ?? '',
      routeName: (data['route_name'] as String?) ?? 'Assigned Route',
      direction: TripDirection.fromWire(
        (data['direction'] as String?) ?? (data['trip_type'] as String?),
      ),
      health: TelemetryHealth.live,
      routeVersion: (data['route_version'] as num?)?.toInt() ?? 1,
      schoolId: data['school_id'] as String?,
      driverId: data['driver_id'] as String?,
      driverUserId: data['driver_user_id'] as String?,
      startedAt: startedAt,
      currentStopName: data['current_stop_name'] as String?,
      upcomingStopName: data['upcoming_stop_name'] as String?,
      speedKmh: (data['speed'] as num?)?.toDouble() ?? 0.0,
      initialLatitude: hasValidCoords ? lat : null,
      initialLongitude: hasValidCoords ? lng : null,
    );
  }

  @override
  Stream<List<StopProgressItem>> watchTripStopTimeline(String tripId) {
    return _firestore
        .collection('trips')
        .doc(tripId)
        .snapshots()
        .map((snap) => parseStopTimeline(snap.data()?['stop_timeline']));
  }

  static Map<String, dynamic> buildLegacyTripPayload({
    required String tripId,
    required String busId,
    required String driverId,
    required String driverUserId,
    required String routeId,
    required String? schoolId,
    required TripDirection direction,
    required String nowIso,
  }) {
    return <String, dynamic>{
      'id': tripId,
      'bus_id': busId,
      'driver_id': driverId,
      'driver_user_id': driverUserId,
      'route_id': routeId,
      'school_id': schoolId,
      'status': 'in_progress',
      'trip_type': direction == TripDirection.homeToCollege ? 'pickup' : 'drop',
      'started_at': nowIso,
      'ended_at': null,
      'distance_km': 0,
      'avg_speed_kmh': 0,
      'created_at': nowIso,
    };
  }

  static Map<String, dynamic> buildFullTripPayload({
    required Map<String, dynamic> legacyPayload,
    required String busNumber,
    required String routeName,
    required int routeVersion,
    required String? encodedPolyline,
    required TripDirection direction,
    required List<StopProgressItem> timeline,
    required String? currentStopName,
    required String? upcomingStopName,
    PreTripLocationFix? initialLocation,
  }) {
    return <String, dynamic>{
      ...legacyPayload,
      'bus_number': busNumber,
      'route_name': routeName,
      'route_version': routeVersion,
      'encoded_polyline': encodedPolyline,
      'direction': direction.wireValue,
      'stop_count': timeline.length,
      'current_stop_name': currentStopName,
      'upcoming_stop_name': upcomingStopName,
      'gps_verified': initialLocation != null && initialLocation.hasValidCoordinates,
      if (initialLocation != null && initialLocation.hasValidCoordinates) ...{
        'initial_latitude': initialLocation.latitude,
        'initial_longitude': initialLocation.longitude,
        'initial_accuracy': initialLocation.accuracyMeters,
      },
      'stop_timeline': serializeStopTimeline(direction: direction, timeline: timeline),
    };
  }

  static List<Map<String, dynamic>> serializeStopTimeline({
    required TripDirection direction,
    required List<StopProgressItem> timeline,
  }) {
    return timeline
        .map(
          (item) => <String, dynamic>{
            'stop_id': item.stop.stopId,
            'stop_name': item.stop.name,
            'latitude': item.stop.latitude,
            'longitude': item.stop.longitude,
            'sequence_order': item.stop.sequenceOrder,
            'travel_sequence': item.travelSequence,
            'direction': direction.wireValue,
            'status': item.status.wireValue,
            'actual_arrival_at': item.actualArrivalAt?.toUtc().toIso8601String(),
            'actual_departure_at': item.actualDepartureAt?.toUtc().toIso8601String(),
          },
        )
        .toList(growable: false);
  }

  static List<StopProgressItem> parseStopTimeline(Object? rawTimeline) {
    if (rawTimeline is! List) return const [];
    final items = rawTimeline
        .whereType<Map>()
        .map((m) => m.cast<String, dynamic>())
        .map(
          (data) => StopProgressItem(
            stop: BusStopItem(
              stopId: (data['stop_id'] as String?) ?? '',
              name: (data['stop_name'] as String?) ?? 'Stop',
              latitude: (data['latitude'] as num?)?.toDouble() ?? 0.0,
              longitude: (data['longitude'] as num?)?.toDouble() ?? 0.0,
              sequenceOrder: (data['sequence_order'] as num?)?.toInt() ?? 0,
            ),
            travelSequence: (data['travel_sequence'] as num?)?.toInt() ?? 0,
            status: _parseStopStatus(data['status'] as String?),
            actualArrivalAt: DateTime.tryParse((data['actual_arrival_at'] as String?) ?? ''),
            actualDepartureAt: DateTime.tryParse((data['actual_departure_at'] as String?) ?? ''),
          ),
        )
        .toList(growable: false)
      ..sort((a, b) => a.travelSequence.compareTo(b.travelSequence));
    return items;
  }

  static ActiveTripSummary? docToActiveTrip(
    String docId,
    Map<String, dynamic> data, {
    DateTime? nowUtc,
  }) {
    if (data['status'] != 'in_progress') {
      return null;
    }
    if (data['ended_at'] != null && (data['ended_at'] as String?)?.isNotEmpty == true) {
      return null;
    }
    final startedAt = DateTime.tryParse((data['started_at'] as String?) ?? '');
    if (startedAt != null) {
      final refNow = nowUtc ?? DateTime.now().toUtc();
      // Ignore abandoned ghost trips older than 12 hours unless updated recently.
      final updatedMs = (data['updated_at_ms'] as num?)?.toInt();
      final lastTouch = updatedMs != null
          ? DateTime.fromMillisecondsSinceEpoch(updatedMs, isUtc: true)
          : startedAt.toUtc();
      if (refNow.difference(lastTouch).inHours >= 12) {
        return null;
      }
    }
    return ActiveTripSummary(
      tripId: (data['id'] as String?) ?? docId,
      busId: (data['bus_id'] as String?) ?? '',
      busNumber: (data['bus_number'] as String?) ?? 'Bus',
      routeId: (data['route_id'] as String?) ?? '',
      routeName: (data['route_name'] as String?) ?? 'Assigned Route',
      direction: TripDirection.fromWire(
        (data['direction'] as String?) ?? (data['trip_type'] as String?),
      ),
      health: TelemetryHealth.live,
      routeVersion: (data['route_version'] as num?)?.toInt() ?? 1,
      schoolId: data['school_id'] as String?,
      driverId: data['driver_id'] as String?,
      driverUserId: data['driver_user_id'] as String?,
      encodedPolyline: data['encoded_polyline'] as String?,
      startedAt: startedAt,
      currentStopName: data['current_stop_name'] as String?,
      upcomingStopName: data['upcoming_stop_name'] as String?,
      driverName: data['driver_name'] as String?,
      speedKmh: (data['speed_kmh'] as num?)?.toDouble() ?? 0.0,
      initialLatitude: (data['initial_latitude'] as num?)?.toDouble(),
      initialLongitude: (data['initial_longitude'] as num?)?.toDouble(),
    );
  }

  static StopStatus _parseStopStatus(String? raw) {
    switch (raw?.trim().toUpperCase()) {
      case 'ARRIVING':
        return StopStatus.arriving;
      case 'AT_STOP':
        return StopStatus.atStop;
      case 'COVERED':
        return StopStatus.covered;
      case 'MISSED':
        return StopStatus.missed;
      case 'DESTINATION':
        return StopStatus.destination;
      case 'UPCOMING':
      default:
        return StopStatus.upcoming;
    }
  }

  static String _generateUuidV4() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}
