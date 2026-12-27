import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';

import '../config/app_constants.dart';
import '../models/domain_models.dart';
import 'service_contracts.dart';

/// Streams live bus GPS packets from Firebase Realtime Database (`/live_buses/{busId}`)
/// and Firestore (`live_buses/{busId}`), applying monotonic timestamp ordering,
/// `(0,0)` rejection, and preserved 45s heartbeat / 120s stale health classification (§15).
class FirebaseTelemetryRepository implements TelemetryRepository {
  FirebaseTelemetryRepository({
    FirebaseFirestore? firestore,
    FirebaseDatabase? database,
  })  : _firestoreOverride = firestore,
        _databaseOverride = database;

  final FirebaseFirestore? _firestoreOverride;
  final FirebaseDatabase? _databaseOverride;

  FirebaseFirestore get _firestore => _firestoreOverride ?? FirebaseFirestore.instance;

  FirebaseDatabase get _database =>
      _databaseOverride ??
      FirebaseDatabase.instanceFor(
        app: Firebase.app(),
        databaseURL: AppConstants.firebaseRtdbUrl,
      );

  @override
  Stream<BusTelemetrySnapshot?> watchBusTelemetry(String busId) {
    final controller = StreamController<BusTelemetrySnapshot?>.broadcast();
    Map<String, dynamic>? latestMerged;
    var lastMarkerTs = 0;

    void handleIncoming(Map<String, dynamic>? raw) {
      if (raw == null || controller.isClosed) return;
      final hbMs = (raw['heartbeat_at_ms'] as num?)?.toInt() ?? 0;
      final updMs = (raw['updated_at_ms'] as num?)?.toInt() ?? 0;
      final incomingTs = hbMs > updMs ? hbMs : updMs;
      final incomingTripId = (raw['trip_id'] as String?)?.trim() ?? '';
      final currentTripId = (latestMerged?['trip_id'] as String?)?.trim() ?? '';
      final isEnded = raw['status'] == 'completed' ||
          raw['event_type'] == 'TRIP_ENDED' ||
          raw['service_state'] == 'stopped';
      final isNewTrip = incomingTripId.isNotEmpty &&
          currentTripId.isNotEmpty &&
          incomingTripId != currentTripId;

      // Reject stale ended packets from an older trip so a newly started trip stays live.
      if (latestMerged != null && incomingTs > 0 && lastMarkerTs > 0 && incomingTs < lastMarkerTs) {
        if (!isEnded || isNewTrip || (currentTripId.isNotEmpty && incomingTripId != currentTripId)) {
          return;
        }
      }

      if (latestMerged == null || incomingTs >= lastMarkerTs || isEnded) {
        if (isNewTrip && !isEnded) {
          latestMerged = Map<String, dynamic>.from(raw);
        } else {
          latestMerged = {...?latestMerged, ...raw};
        }
        if (incomingTs > lastMarkerTs) {
          lastMarkerTs = incomingTs;
        }
        controller.add(parseSnapshot(busId, latestMerged!));
      }
    }

    StreamSubscription<DatabaseEvent>? rtdbSub;
    StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? fsSub;

    controller.onListen = () {
      try {
        rtdbSub = _database.ref('live_buses/$busId').onValue.listen(
          (event) {
            final value = event.snapshot.value;
            if (value is Map) {
              handleIncoming(Map<String, dynamic>.from(value));
            }
          },
          onError: (_) {},
        );
      } catch (_) {
        // Continue with Firestore fallback stream if RTDB handle fails.
      }

      fsSub = _firestore.collection('live_buses').doc(busId).snapshots().listen(
        (snap) {
          if (snap.exists && snap.data() != null) {
            handleIncoming(snap.data());
          }
        },
        onError: (_) {},
      );
    };

    controller.onCancel = () async {
      await rtdbSub?.cancel();
      await fsSub?.cancel();
      await controller.close();
    };

    return controller.stream;
  }

  /// Evaluates telemetry packet health using preserved `firebaseLive.ts` thresholds:
  /// `45_000 ms` heartbeat timeout and `120_000 ms` GPS stale limit.
  static BusTelemetrySnapshot parseSnapshot(
    String busId,
    Map<String, dynamic> raw, {
    DateTime? nowUtc,
  }) {
    final nowMs = (nowUtc ?? DateTime.now().toUtc()).millisecondsSinceEpoch;
    final status = raw['status'] as String?;
    final eventType = raw['event_type'] as String?;
    final serviceState = raw['service_state'] as String?;
    final gpsStatus = raw['gps_status'] as String?;
    final internetOnline = raw['internet_online'] != false;

    final lat = (raw['latitude'] as num?)?.toDouble() ?? 0.0;
    final lng = (raw['longitude'] as num?)?.toDouble() ?? 0.0;
    final speedKmh = ((raw['speed_kmh'] as num?) ?? (raw['speed'] as num?) ?? 0.0).toDouble();
    final heading = (raw['heading'] as num?)?.toDouble() ?? 0.0;
    final accuracy = (raw['accuracy'] as num?)?.toDouble() ?? 0.0;
    final queuedCount = (raw['queued_count'] as num?)?.toInt() ?? 0;

    final updatedAtMs = (raw['updated_at_ms'] as num?)?.toInt();
    final heartbeatAtMs = (raw['heartbeat_at_ms'] as num?)?.toInt() ?? updatedAtMs;
    final recordedAt = updatedAtMs != null
        ? DateTime.fromMillisecondsSinceEpoch(updatedAtMs, isUtc: true)
        : null;

    TelemetryHealth health;
    if (status == 'completed' || serviceState == 'stopped' || eventType == 'TRIP_ENDED') {
      health = TelemetryHealth.ended;
    } else if (heartbeatAtMs != null && nowMs - heartbeatAtMs > AppConstants.clientHeartbeatTimeoutMs) {
      health = !internetOnline && nowMs - heartbeatAtMs < AppConstants.clientGpsStaleTimeoutMs
          ? TelemetryHealth.offline
          : TelemetryHealth.interrupted;
    } else if (serviceState == 'gps_lost' ||
        gpsStatus == 'gps_lost' ||
        serviceState == 'gps_disabled' ||
        gpsStatus == 'gps_disabled' ||
        serviceState == 'permission_denied' ||
        gpsStatus == 'permission_denied' ||
        raw['location_enabled'] == false ||
        (lat == 0.0 && lng == 0.0)) {
      health = TelemetryHealth.gpsLost;
    } else if (!internetOnline) {
      health = TelemetryHealth.offline;
    } else if (updatedAtMs != null &&
        nowMs - updatedAtMs > AppConstants.clientHeartbeatTimeoutMs &&
        raw['heartbeat_at_ms'] == null) {
      health = TelemetryHealth.interrupted;
    } else {
      health = TelemetryHealth.live;
    }

    return BusTelemetrySnapshot(
      busId: busId,
      latitude: lat,
      longitude: lng,
      speedKmh: speedKmh < 0 ? 0.0 : speedKmh,
      heading: heading,
      accuracyMeters: accuracy,
      health: health,
      recordedAt: recordedAt,
      queuedCount: queuedCount,
      internetOnline: internetOnline,
    );
  }
}
