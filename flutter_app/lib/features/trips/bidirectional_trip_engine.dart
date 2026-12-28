import 'dart:math' as math;

import '../../core/config/app_constants.dart';
import '../../core/models/domain_models.dart';
import '../../core/services/routing_geometry_service.dart';

/// Spatial proximity envelope recorded per stop along the active route corridor.
class StopProximityRecord {
  const StopProximityRecord({
    required this.minDistanceMeters,
    required this.closestFixTime,
    this.firstNearbyTime,
  });

  final double minDistanceMeters;
  final DateTime closestFixTime;
  final DateTime? firstNearbyTime;

  bool get wasEverNearby => firstNearbyTime != null;
}

/// Immutable snapshot produced by [BidirectionalTripEngine] for a trip.
class BidirectionalProgressState {
  const BidirectionalProgressState({
    required this.direction,
    required this.timeline,
    this.lastSampleTime,
    this.lastFix,
    this.activeStopIndex,
    this.currentStopName,
    this.upcomingStopName,
    this.stopEnvelopes = const {},
    this.changed = false,
  });

  final TripDirection direction;
  final List<StopProgressItem> timeline;
  final DateTime? lastSampleTime;
  final GeoPointCoord? lastFix;
  final int? activeStopIndex;
  final String? currentStopName;
  final String? upcomingStopName;
  final Map<String, StopProximityRecord> stopEnvelopes;
  final bool changed;
}

/// Direction-aware stop ordering and monotonic GPS stop progression engine (§10, §14, §15).
///
/// Uses:
/// - **Monotonic Frontier Scanning** + **Stop Corridor Envelope Map (`O(N)` per ping)**:
///   tracks closest observed distance and first nearby entry timestamp per stop.
/// - **Continuous Segment Orthogonal Projection**: projects stops onto `[prevFix -> currFix]`
///   in local tangent-plane meters for consecutive road samples (`<= 450m`, `<= 45s`) so fast
///   pass-bys between discrete 3s GPS pings still detect arrival and departure timestamps.
/// - **Downstream Corridor Progression**: if a bus passes within 220m of a stop (without
///   stopping on exact coordinates) and advances along `(stop_i -> stop_{i+1})`, the passed
///   stop transitions to `COVERED` using its real closest-approach timestamp instead of
///   stalling or falsely marking `MISSED`.
class BidirectionalTripEngine {
  const BidirectionalTripEngine._();

  static const double arrivalRadiusMeters = AppConstants.stopProximityCandidateMeters; // 100m
  static const double maxNearbyArrivalRadiusMeters = 165.0;
  static const double nearbyCorridorRadiusMeters = 220.0;
  static const double segmentCorridorRadiusMeters = 165.0;
  static const double departureHysteresisMeters = 165.0;
  static const double approachingRadiusMeters = 300.0;
  static const double maxContinuousSegmentMeters = 450.0;
  static const int maxContinuousSegmentSeconds = 45;

  static double _effectiveArrivalRadius(double accuracyMeters) {
    final acc = accuracyMeters.isFinite && accuracyMeters > 0 ? accuracyMeters : 0.0;
    return (125.0 + 0.30 * acc).clamp(125.0, maxNearbyArrivalRadiusMeters);
  }

  /// Evaluates a single GPS fix against [state] strictly forward along the active route.

  /// Generates ordered directional stop items without mutating [canonicalStops].
  /// Optionally appends [collegeEndpointIfMissing] if canonical stops end elsewhere.
  static List<StopProgressItem> buildInitialTimeline({
    required List<BusStopItem> canonicalStops,
    required TripDirection direction,
    String? assignedStopId,
    BusStopItem? collegeEndpointIfMissing,
  }) {
    final ascending = [...canonicalStops]
      ..sort((a, b) => a.sequenceOrder.compareTo(b.sequenceOrder));

    if (collegeEndpointIfMissing != null &&
        ascending.every((s) => s.stopId != collegeEndpointIfMissing.stopId)) {
      ascending.add(collegeEndpointIfMissing);
    }

    final ordered = direction == TripDirection.collegeToHome
        ? ascending.reversed.toList(growable: false)
        : List<BusStopItem>.unmodifiable(ascending);

    final result = <StopProgressItem>[];
    for (var i = 0; i < ordered.length; i++) {
      final stop = ordered[i];
      final isTerminal = i == ordered.length - 1;
      result.add(
        StopProgressItem(
          stop: stop,
          travelSequence: i + 1,
          status: isTerminal ? StopStatus.destination : StopStatus.upcoming,
          isAssignedStop: assignedStopId != null && stop.stopId == assignedStopId,
        ),
      );
    }
    return List.unmodifiable(result);
  }

  /// Creates an initial [BidirectionalProgressState] ready for telemetry updates.
  static BidirectionalProgressState initialState({
    required List<BusStopItem> canonicalStops,
    required TripDirection direction,
    String? assignedStopId,
    BusStopItem? collegeEndpointIfMissing,
  }) {
    final timeline = buildInitialTimeline(
      canonicalStops: canonicalStops,
      direction: direction,
      assignedStopId: assignedStopId,
      collegeEndpointIfMissing: collegeEndpointIfMissing,
    );
    return BidirectionalProgressState(
      direction: direction,
      timeline: timeline,
      upcomingStopName: timeline.isNotEmpty ? timeline.first.stop.name : null,
      changed: false,
    );
  }

  /// Evaluates a single GPS fix against [state] strictly forward along the active route.
  static BidirectionalProgressState evaluateSample({
    required BidirectionalProgressState state,
    required double latitude,
    required double longitude,
    required double accuracyMeters,
    required DateTime sampleTime,
  }) {
    if (state.timeline.isEmpty) {
      return state;
    }

    // Reject (0,0) and coarse (>70m) fixes so progression stays reliable.
    if ((latitude == 0.0 && longitude == 0.0) ||
        accuracyMeters > AppConstants.coarseAccuracyRejectThresholdMeters) {
      return _unchanged(state);
    }

    // Enforce monotonic sample timestamps so buffered offline retries never move backwards.
    final utcTime = sampleTime.toUtc();
    if (state.lastSampleTime != null && !utcTime.isAfter(state.lastSampleTime!)) {
      return _unchanged(state);
    }

    final updated = [...state.timeline];
    final envelopes = Map<String, StopProximityRecord>.from(state.stopEnvelopes);
    final currPoint = GeoPointCoord(latitude: latitude, longitude: longitude);
    final prevPoint = state.lastFix;
    final prevTime = state.lastSampleTime;
    final segMoveMeters = prevPoint != null
        ? RoutingGeometryService.haversineDistanceMeters(
            prevPoint.latitude,
            prevPoint.longitude,
            latitude,
            longitude,
          )
        : double.infinity;
    final dtSeconds = prevTime != null ? utcTime.difference(prevTime).inSeconds : 999999;
    final isContinuousSegment = prevPoint != null &&
        prevTime != null &&
        segMoveMeters > 1.0 &&
        segMoveMeters <= maxContinuousSegmentMeters &&
        dtSeconds > 0 &&
        dtSeconds <= maxContinuousSegmentSeconds;

    final effectiveArrivalM = _effectiveArrivalRadius(accuracyMeters);
    final departureRadiusM = math.max(departureHysteresisMeters, effectiveArrivalM + 35.0);

    var activeIdx = state.activeStopIndex;
    var anyChanged = false;

    // 1. Update corridor proximity envelopes for all pending stops strictly ahead of closed stops.
    final scanFloor = updated.indexWhere(
      (item) => item.status != StopStatus.covered && item.status != StopStatus.missed,
    );
    final segPerpDistances = <int, ({double perpDist, DateTime crossTime})>{};
    if (scanFloor != -1) {
      for (var i = scanFloor; i < updated.length; i++) {
        final stop = updated[i].stop;
        final dCurr = RoutingGeometryService.haversineDistanceMeters(
          latitude,
          longitude,
          stop.latitude,
          stop.longitude,
        );
        var bestDist = dCurr;
        var bestTime = utcTime;

        if (isContinuousSegment) {
          final proj = _projectStopOntoSegment(
            p1: prevPoint,
            p2: currPoint,
            target: GeoPointCoord(latitude: stop.latitude, longitude: stop.longitude),
          );
          final crossTime = prevTime.add(
            Duration(milliseconds: (proj.t * dtSeconds * 1000).round()),
          );
          segPerpDistances[i] = (perpDist: proj.distanceMeters, crossTime: crossTime);
          if (proj.t > 0.0 && proj.t < 1.0 && proj.distanceMeters < bestDist) {
            bestDist = proj.distanceMeters;
            bestTime = crossTime;
          }
        }

        final existingEnv = envelopes[stop.stopId];
        final firstNearby = existingEnv?.firstNearbyTime ??
            (bestDist <= nearbyCorridorRadiusMeters ? bestTime : null);
        if (existingEnv == null || bestDist < existingEnv.minDistanceMeters) {
          envelopes[stop.stopId] = StopProximityRecord(
            minDistanceMeters: bestDist,
            closestFixTime: bestTime,
            firstNearbyTime: firstNearby,
          );
        } else if (existingEnv.firstNearbyTime == null && firstNearby != null) {
          envelopes[stop.stopId] = StopProximityRecord(
            minDistanceMeters: existingEnv.minDistanceMeters,
            closestFixTime: existingEnv.closestFixTime,
            firstNearbyTime: firstNearby,
          );
        }
      }
    }

    // 2. Check departure from active AT_STOP if bus left the hysteresis radius.
    if (activeIdx != null && activeIdx < updated.length) {
      final activeStop = updated[activeIdx];
      final distFromActive = RoutingGeometryService.haversineDistanceMeters(
        latitude,
        longitude,
        activeStop.stop.latitude,
        activeStop.stop.longitude,
      );
      if (distFromActive > departureRadiusM) {
        updated[activeIdx] = activeStop.copyWith(
          status: StopStatus.covered,
          actualDepartureAt: utcTime,
        );
        activeIdx = null;
        anyChanged = true;
      }
    }

    // 3. Auto-cover stops whose continuous segment swept cleanly past them without pausing nearby.
    var startScanIdx = updated.indexWhere(
      (item) => item.status != StopStatus.covered && item.status != StopStatus.missed,
    );
    while (activeIdx == null && startScanIdx != -1 && startScanIdx < updated.length - 1) {
      final item = updated[startScanIdx];
      final dCurr = RoutingGeometryService.haversineDistanceMeters(
        latitude,
        longitude,
        item.stop.latitude,
        item.stop.longitude,
      );
      final segHit = segPerpDistances[startScanIdx];
      final sweptPastStop = segHit != null &&
          segHit.perpDist <= segmentCorridorRadiusMeters &&
          dCurr > departureRadiusM;
      final env = envelopes[item.stop.stopId];
      final nextStop = updated[startScanIdx + 1].stop;
      final dNext = RoutingGeometryService.haversineDistanceMeters(
        latitude,
        longitude,
        nextStop.latitude,
        nextStop.longitude,
      );
      final alongNext = _alongTrackRatio(
        from: GeoPointCoord(latitude: item.stop.latitude, longitude: item.stop.longitude),
        to: GeoPointCoord(latitude: nextStop.latitude, longitude: nextStop.longitude),
        point: currPoint,
      );
      final progressedPastNearby = env != null &&
          env.wasEverNearby &&
          dCurr > effectiveArrivalM &&
          ((dCurr > env.minDistanceMeters + 50.0 && alongNext > 0.25) ||
              (alongNext >= 0.45 && dNext < dCurr));

      if (sweptPastStop || progressedPastNearby) {
        updated[startScanIdx] = item.copyWith(
          status: StopStatus.covered,
          actualArrivalAt: item.actualArrivalAt ?? env?.firstNearbyTime ?? segHit?.crossTime ?? utcTime,
          actualDepartureAt: item.actualDepartureAt ?? utcTime,
        );
        anyChanged = true;
        startScanIdx = updated.indexWhere(
          (e) => e.status != StopStatus.covered && e.status != StopStatus.missed,
        );
      } else {
        break;
      }
    }

    // 4. Find earliest non-final stop to scan strictly forward for arrival or downstream jump.
    if (startScanIdx != -1) {
      int? reachedIdx;
      for (var i = startScanIdx; i < updated.length; i++) {
        final item = updated[i];
        if (item.status == StopStatus.covered || item.status == StopStatus.missed) {
          continue;
        }
        final distM = RoutingGeometryService.haversineDistanceMeters(
          latitude,
          longitude,
          item.stop.latitude,
          item.stop.longitude,
        );
        if (distM <= effectiveArrivalM) {
          reachedIdx = i;
          break;
        }
      }

      if (reachedIdx != null) {
        // Preceding stops that saw nearby corridor presence become COVERED; far-off skips become MISSED.
        for (var k = startScanIdx; k < reachedIdx; k++) {
          final prev = updated[k];
          final env = envelopes[prev.stop.stopId];
          if (prev.status == StopStatus.atStop || (env != null && env.wasEverNearby)) {
            updated[k] = prev.copyWith(
              status: StopStatus.covered,
              actualArrivalAt: prev.actualArrivalAt ?? env?.firstNearbyTime ?? env?.closestFixTime,
              actualDepartureAt: prev.actualDepartureAt ?? utcTime,
            );
            anyChanged = true;
          } else if (prev.status != StopStatus.covered && prev.status != StopStatus.missed) {
            updated[k] = prev.copyWith(status: StopStatus.missed);
            anyChanged = true;
          }
        }

        final target = updated[reachedIdx];
        final targetEnv = envelopes[target.stop.stopId];
        if (target.status != StopStatus.atStop) {
          updated[reachedIdx] = target.copyWith(
            status: StopStatus.atStop,
            actualArrivalAt: target.actualArrivalAt ?? targetEnv?.firstNearbyTime ?? utcTime,
          );
          anyChanged = true;
        }
        activeIdx = reachedIdx;
      } else if (activeIdx == null) {
        // Check approaching radius only for the next pending stop.
        final nextPending = updated[startScanIdx];
        if (nextPending.status == StopStatus.upcoming ||
            nextPending.status == StopStatus.destination) {
          final distToNext = RoutingGeometryService.haversineDistanceMeters(
            latitude,
            longitude,
            nextPending.stop.latitude,
            nextPending.stop.longitude,
          );
          if (distToNext <= approachingRadiusMeters) {
            updated[startScanIdx] = nextPending.copyWith(status: StopStatus.arriving);
            anyChanged = true;
          }
        }
      }
    }

    String? currentStopName;
    if (activeIdx != null && activeIdx < updated.length) {
      currentStopName = updated[activeIdx].stop.name;
    } else {
      for (var i = updated.length - 1; i >= 0; i--) {
        if (updated[i].status == StopStatus.covered) {
          currentStopName = updated[i].stop.name;
          break;
        }
      }
    }

    String? upcomingStopName;
    for (final item in updated) {
      if (item.status == StopStatus.arriving ||
          item.status == StopStatus.upcoming ||
          item.status == StopStatus.destination) {
        upcomingStopName = item.stop.name;
        break;
      }
    }

    return BidirectionalProgressState(
      direction: state.direction,
      timeline: List.unmodifiable(updated),
      lastSampleTime: utcTime,
      lastFix: currPoint,
      activeStopIndex: activeIdx,
      currentStopName: currentStopName,
      upcomingStopName: upcomingStopName,
      stopEnvelopes: Map.unmodifiable(envelopes),
      changed: anyChanged,
    );
  }

  /// Orthogonal projection of [target] onto segment `[p1 -> p2]` in local meters.
  static ({double t, double distanceMeters}) _projectStopOntoSegment({
    required GeoPointCoord p1,
    required GeoPointCoord p2,
    required GeoPointCoord target,
  }) {
    final refLatRad = ((p1.latitude + p2.latitude) * 0.5) * math.pi / 180.0;
    const mPerDegLat = 111195.0;
    final mPerDegLng = 111195.0 * math.cos(refLatRad).abs().clamp(0.1, 1.0);

    final ax = 0.0;
    final ay = 0.0;
    final bx = (p2.longitude - p1.longitude) * mPerDegLng;
    final by = (p2.latitude - p1.latitude) * mPerDegLat;
    final sx = (target.longitude - p1.longitude) * mPerDegLng;
    final sy = (target.latitude - p1.latitude) * mPerDegLat;

    final abx = bx - ax;
    final aby = by - ay;
    final abLenSq = abx * abx + aby * aby;
    if (abLenSq <= 1e-6) {
      return (t: 0.0, distanceMeters: math.sqrt(sx * sx + sy * sy));
    }
    final rawT = ((sx - ax) * abx + (sy - ay) * aby) / abLenSq;
    final t = rawT.clamp(0.0, 1.0);
    final projX = ax + t * abx;
    final projY = ay + t * aby;
    final dx = sx - projX;
    final dy = sy - projY;
    return (t: t, distanceMeters: math.sqrt(dx * dx + dy * dy));
  }

  /// Normalized scalar projection `u` of [point] along segment `[from -> to]`.
  static double _alongTrackRatio({
    required GeoPointCoord from,
    required GeoPointCoord to,
    required GeoPointCoord point,
  }) {
    final refLatRad = ((from.latitude + to.latitude) * 0.5) * math.pi / 180.0;
    const mPerDegLat = 111195.0;
    final mPerDegLng = 111195.0 * math.cos(refLatRad).abs().clamp(0.1, 1.0);

    final vx = (to.longitude - from.longitude) * mPerDegLng;
    final vy = (to.latitude - from.latitude) * mPerDegLat;
    final wx = (point.longitude - from.longitude) * mPerDegLng;
    final wy = (point.latitude - from.latitude) * mPerDegLat;
    final lenSq = vx * vx + vy * vy;
    if (lenSq <= 1.0) return 0.0;
    return (wx * vx + wy * vy) / lenSq;
  }

  /// Reconciles live [state] onto an updated [RouteSummary] stop sequence
  /// while preserving visited/active stop progress and corridor envelopes.
  static BidirectionalProgressState mergeUpdatedStops({
    required BidirectionalProgressState state,
    required List<BusStopItem> canonicalStops,
  }) {
    final freshBase = buildInitialTimeline(
      canonicalStops: canonicalStops,
      direction: state.direction,
    );
    if (freshBase.isEmpty) {
      return _unchanged(state);
    }

    final byId = <String, StopProgressItem>{};
    final byName = <String, StopProgressItem>{};
    for (final item in state.timeline) {
      final sid = item.stop.stopId.trim();
      final key = item.stop.name.trim().toLowerCase();
      if (sid.isNotEmpty) byId[sid] = item;
      if (key.isNotEmpty) byName.putIfAbsent(key, () => item);
    }

    final merged = <StopProgressItem>[];
    for (var i = 0; i < freshBase.length; i++) {
      final base = freshBase[i];
      final isLast = i == freshBase.length - 1;
      final prev = byId[base.stop.stopId.trim()] ??
          byName[base.stop.name.trim().toLowerCase()];
      if (prev == null) {
        merged.add(base);
        continue;
      }
      var status = prev.status;
      if (isLast) {
        if (status != StopStatus.atStop && status != StopStatus.covered) {
          status = StopStatus.destination;
        }
      } else if (status == StopStatus.destination) {
        status = StopStatus.upcoming;
      }
      merged.add(
        base.copyWith(
          status: status,
          actualArrivalAt: prev.actualArrivalAt,
          actualDepartureAt: prev.actualDepartureAt,
          isAssignedStop: prev.isAssignedStop,
        ),
      );
    }

    final activeIdx = merged.indexWhere((e) => e.status == StopStatus.atStop);
    String? currentName;
    for (final item in merged) {
      if (item.status == StopStatus.atStop || item.status == StopStatus.covered) {
        currentName = item.stop.name;
      }
    }
    String? upcomingName;
    for (final item in merged) {
      if (item.status == StopStatus.arriving ||
          item.status == StopStatus.upcoming ||
          item.status == StopStatus.destination) {
        upcomingName = item.stop.name;
        break;
      }
    }

    return BidirectionalProgressState(
      direction: state.direction,
      timeline: List.unmodifiable(merged),
      lastSampleTime: state.lastSampleTime,
      lastFix: state.lastFix,
      activeStopIndex: activeIdx >= 0 ? activeIdx : null,
      currentStopName: currentName,
      upcomingStopName: upcomingName,
      stopEnvelopes: state.stopEnvelopes,
      changed: true,
    );
  }

  static BidirectionalProgressState _unchanged(BidirectionalProgressState state) {
    return BidirectionalProgressState(
      direction: state.direction,
      timeline: state.timeline,
      lastSampleTime: state.lastSampleTime,
      lastFix: state.lastFix,
      activeStopIndex: state.activeStopIndex,
      currentStopName: state.currentStopName,
      upcomingStopName: state.upcomingStopName,
      stopEnvelopes: state.stopEnvelopes,
      changed: false,
    );
  }
}
