import 'dart:async';

import 'package:flutter/foundation.dart';
import '../../core/models/domain_models.dart';
import '../../core/services/firebase_operator_repository.dart';
import '../../core/services/routing_geometry_service.dart';
import '../../core/services/service_contracts.dart';
import '../trips/bidirectional_trip_engine.dart';

/// Result of verifying app permissions AND device Location state before starting a trip.
enum StartPermissionGateResult {
  ready,
  missingPermission,
  locationServicesDisabled,
}

/// Shared state controller for `BUS_COORDINATOR` and `DRIVER` operator workflows.
/// Manages workspace loading, authorized bus/route/direction selection,
/// bidirectional road geometry, stop-timeline progression, and Driver trips.
class OperatorController extends ChangeNotifier {
  OperatorController({
    required this._user,
    this._operatorRepository,
    this._tripRepository,
    this._backgroundGpsBridge,
    RoutingGeometryService? geometryService,
  }) : _geometryService = geometryService ?? RoutingGeometryService();

  AppUser _user;
  final OperatorRepository? _operatorRepository;
  final TripRepository? _tripRepository;
  final BackgroundGpsBridge? _backgroundGpsBridge;
  final RoutingGeometryService _geometryService;

  bool _isLoading = false;
  bool _isMutatingTrip = false;
  bool _isSyncingAssignment = false;
  bool _disposed = false;
  String? _loadError;
  String? _actionError;
  String? _assignmentNotice;
  String _busSearchQuery = '';
  String _routeSearchQuery = '';

  OperatorWorkspace? _workspace;
  ActiveTripSummary? _activeTrip;
  String? _selectedBusId;
  String? _selectedRouteId;
  TripDirection _selectedDirection = TripDirection.homeToCollege;
  DirectionRouteGeometry? _activeGeometry;
  BidirectionalProgressState? _progressState;
  StreamSubscription<List<StopProgressItem>>? _timelineSub;
  StreamSubscription<NativeTrackingServiceStatus>? _bgStatusSub;
  StreamSubscription<OperatorWorkspace?>? _workspaceSub;
  StreamSubscription<List<ActiveTripSummary>>? _schoolTripsSub;
  List<ActiveTripSummary> _schoolActiveTrips = const [];
  String? _boundSchoolTripsSchoolId;

  TrackingPermissionsStatus? _permissionsStatus;
  NativeTrackingServiceStatus? _nativeStatus;
  bool _interruptedTripDetected = false;
  bool _hasAttemptedStart = false;
  int _pingsCount = 0;
  int _lastRecordedFixMs = 0;
  int _lastLiveSyncMs = 0;
  final Set<String> _endedTripIds = {};

  AppUser get user => _user;
  bool get isCoordinator => _user.role == UserRole.busCoordinator;
  bool get isDriver => _user.role == UserRole.driver;
  bool get isLoading => _isLoading;
  bool get isMutatingTrip => _isMutatingTrip;
  bool get isSyncingAssignment => _isSyncingAssignment;
  String? get loadError => _loadError;
  String? get actionError => _actionError;
  String? get assignmentNotice => _assignmentNotice;
  String get busSearchQuery => _busSearchQuery;
  String get routeSearchQuery => _routeSearchQuery;
  OperatorWorkspace? get workspace => _workspace;
  ActiveTripSummary? get activeTrip => _activeTrip;
  bool get isOnTrip => _activeTrip != null;
  TripDirection get selectedDirection => _selectedDirection;
  DirectionRouteGeometry? get activeGeometry => _activeGeometry;
  TrackingPermissionsStatus? get permissionsStatus => _permissionsStatus;
  NativeTrackingServiceStatus? get nativeStatus => _nativeStatus;
  bool get interruptedTripDetected => _interruptedTripDetected;
  bool get hasAttemptedStart => _hasAttemptedStart;
  int get pingsCount => _pingsCount;
  bool get isDeviceLocationOff =>
      (_permissionsStatus != null && !_permissionsStatus!.locationServicesEnabled) ||
      (_nativeStatus?.isGpsDisabled == true);
  double get liveSpeedKmh =>
      (isDeviceLocationOff || gpsState == 'gps_lost' || !bgServiceActive)
          ? 0.0
          : (_nativeStatus?.speedKmh ?? _activeTrip?.speedKmh ?? 0.0);
  double get liveAccuracyMeters => _nativeStatus?.accuracyMeters ?? 0.0;
  int get queuedCount => _nativeStatus?.queuedCount ?? 0;
  bool get internetOnline => _nativeStatus?.internetOnline ?? true;
  bool get bgServiceActive => _nativeStatus?.isRunning ?? false;
  int get lastHeartbeatAtMs => _nativeStatus?.lastHeartbeatAtMs ?? 0;
  String get gpsState => _nativeStatus?.gpsStatus ?? (isOnTrip ? 'acquiring' : 'idle');
  List<StopProgressItem> get stopTimeline {
    if (_progressState != null) return _progressState!.timeline;
    final route = selectedRoute;
    if (route == null) return const [];
    return BidirectionalTripEngine.buildInitialTimeline(
      canonicalStops: route.stops,
      direction: _activeTrip?.direction ?? _selectedDirection,
    );
  }

  String? get currentStopName => _progressState?.currentStopName ?? _activeTrip?.currentStopName;
  String? get upcomingStopName =>
      _progressState?.upcomingStopName ?? _activeTrip?.upcomingStopName;

  List<BusInfo> get authorizedBuses => (_workspace?.authorizedBuses ?? const []).where((b) {
        final st = b.status?.trim().toLowerCase();
        if (st == null || st.isEmpty || st == 'active') return true;
        return isOnTrip && b.id == _activeTrip?.busId && st == 'on_trip';
      }).toList(growable: false);

  List<BusInfo> get filteredAuthorizedBuses {
    final q = _busSearchQuery.trim().toLowerCase();
    final buses = authorizedBuses;
    if (q.isEmpty) return buses;
    return buses
        .where(
          (b) =>
              b.busNumber.toLowerCase().contains(q) ||
              (b.registrationNumber ?? '').toLowerCase().contains(q) ||
              (b.routeName ?? '').toLowerCase().contains(q),
        )
        .toList(growable: false);
  }

  List<RouteSummary> get authorizedRoutes =>
      (_workspace?.authorizedRoutes ?? const []).where((r) => r.isActive).toList(growable: false);

  List<RouteSummary> get filteredAuthorizedRoutes {
    final q = _routeSearchQuery.trim().toLowerCase();
    final routes = authorizedRoutes;
    if (q.isEmpty) return routes;
    return routes
        .where(
          (r) =>
              r.name.toLowerCase().contains(q) ||
              r.stops.any((s) => s.name.toLowerCase().contains(q)),
        )
        .toList(growable: false);
  }
  List<PassengerManifestItem> get passengers => _workspace?.passengers ?? const [];

  BusInfo? get selectedBus {
    final buses = authorizedBuses;
    if (buses.isEmpty) return null;
    if (_selectedBusId != null) {
      for (final bus in buses) {
        if (bus.id == _selectedBusId) return bus;
      }
    }
    return _workspace?.assignedBus ?? buses.first;
  }

  RouteSummary? get selectedRoute {
    final routes = authorizedRoutes;
    if (routes.isEmpty) return null;
    if (_selectedRouteId != null) {
      for (final route in routes) {
        if (route.id == _selectedRouteId) return route;
      }
    }
    final assignedRouteId = selectedBus?.assignedRouteId;
    if (assignedRouteId != null) {
      for (final route in routes) {
        if (route.id == assignedRouteId) return route;
      }
    }
    return routes.first;
  }

  List<BusStopItem> get orderedStopsForSelection =>
      selectedRoute?.orderedStopsFor(_activeTrip?.direction ?? _selectedDirection) ?? const [];

  String? get _effectiveSchoolId {
    final busSchool = selectedBus?.schoolId ?? _workspace?.assignedBus?.schoolId;
    if (busSchool != null && busSchool.isNotEmpty) return busSchool;
    for (final bus in authorizedBuses) {
      if (bus.schoolId != null && bus.schoolId!.isNotEmpty) {
        return bus.schoolId;
      }
    }
    return _user.schoolId;
  }

  bool _isOwnTrip(ActiveTripSummary trip) {
    if (_activeTrip != null && trip.tripId == _activeTrip!.tripId) return true;
    return trip.isOwnedByDriver(
      userId: _user.id,
      profileDriverId: _workspace?.profile.id,
    );
  }

  /// Returns another driver's currently active trip on [routeId], or `null` if
  /// the route has no running trip by another driver (pre-selecting an idle route
  /// by multiple drivers remains allowed until a trip is actually started).
  ActiveTripSummary? activeTripConflictForRoute(String routeId) {
    for (final trip in _schoolActiveTrips) {
      if (trip.routeId != routeId) continue;
      if (_endedTripIds.contains(trip.tripId)) continue;
      if (_isOwnTrip(trip)) continue;
      return trip;
    }
    return null;
  }

  bool isRouteLockedByAnotherDriver(String routeId) =>
      activeTripConflictForRoute(routeId) != null;

  String? get preTripValidationError {
    if (!isDriver) return 'Only assigned Drivers can execute daily bus trips.';
    final bus = selectedBus;
    if (bus == null) return 'No authorized bus is assigned to your account.';
    if (bus.schoolId != null && _user.schoolId != null && bus.schoolId != _user.schoolId) {
      return 'Selected bus belongs to another school.';
    }
    final route = selectedRoute;
    if (route == null || !route.isActive) {
      return 'No approved active route is configured for this bus.';
    }
    final routeConflict = activeTripConflictForRoute(route.id);
    if (routeConflict != null) {
      return '${route.name} is already on an active trip (Bus ${routeConflict.busNumber}). Select another route.';
    }
    if (isOnTrip) return 'An active trip is already in progress.';
    return null;
  }

  bool get canStartTrip => !_isLoading && !_isMutatingTrip && preTripValidationError == null;

  void syncUser(AppUser nextUser) {
    if (_user.id == nextUser.id && _user.role == nextUser.role && _user.schoolId == nextUser.schoolId) {
      _user = nextUser;
      return;
    }
    _user = nextUser;
    void _ = loadWorkspace();
  }

  Future<void> loadWorkspace() async {
    if (_operatorRepository == null) return;
    _isLoading = true;
    _loadError = null;
    _notify();

    try {
      final workspaceFuture = _operatorRepository.fetchOperatorWorkspace(_user);
      final activeTripFuture = (isDriver && _tripRepository != null)
          ? _tripRepository.fetchMyActiveTrip(_user.id)
          : Future<ActiveTripSummary?>.value(null);
      final readinessFuture = refreshTrackingReadiness();

      final results = await Future.wait<Object?>([
        workspaceFuture,
        activeTripFuture,
        readinessFuture,
      ]);
      if (_disposed) return;

      final loaded = results[0] as OperatorWorkspace?;
      final rawResumedTrip = results[1] as ActiveTripSummary?;
      final resumedTrip =
          (rawResumedTrip != null && !_endedTripIds.contains(rawResumedTrip.tripId))
              ? rawResumedTrip
              : null;

      _workspace = loaded;
      _activeTrip = resumedTrip;

      if (resumedTrip != null) {
        _selectedBusId = resumedTrip.busId;
        _selectedRouteId = resumedTrip.routeId;
        _selectedDirection = resumedTrip.direction;
        _initProgressFromActiveRoute(resumedTrip.direction);
        _bindTimelineStream(resumedTrip.tripId, resumedTrip.direction);
        unawaited(_syncAndResumeNativeService(resumedTrip, loaded));
      } else {
        _selectedBusId = loaded?.assignedBus?.id ??
            (loaded != null && loaded.authorizedBuses.isNotEmpty ? loaded.authorizedBuses.first.id : null);
        _syncDefaultRouteForSelectedBus();
      }
      _isLoading = false;
      _notify();
      _bindWorkspaceStream();
      _bindSchoolTripsStream();
      unawaited(_refreshGeometry());
      unawaited(_refreshWorkspaceSilently());
    } catch (err) {
      if (_disposed) return;
      _isLoading = false;
      _loadError = err.toString().replaceFirst('Exception: ', '');
      _notify();
    }
  }

  void setBusSearchQuery(String query) {
    _busSearchQuery = query;
    _notify();
  }

  void setRouteSearchQuery(String query) {
    _routeSearchQuery = query;
    _notify();
  }

  Future<void> selectBus(String busId) async {
    if (isOnTrip) return;
    if (authorizedBuses.every((b) => b.id != busId)) return;
    final previousBusId = _selectedBusId;
    final previousRouteId = _selectedRouteId;
    _selectedBusId = busId;
    _actionError = null;
    _assignmentNotice = null;
    _syncDefaultRouteForSelectedBus();
    _notify();
    unawaited(_refreshGeometry());

    if (isDriver && _operatorRepository != null) {
      _isSyncingAssignment = true;
      _notify();
      try {
        final updated = await _operatorRepository.selectDriverAssignment(
          userId: _user.id,
          busId: busId,
        );
        if (_disposed) return;
        if (updated != null) {
          _workspace = updated;
          _selectedBusId = updated.assignedBus?.id ?? busId;
          _syncDefaultRouteForSelectedBus();
          _assignmentNotice = 'Active bus updated in Admin portal.';
          unawaited(_refreshGeometry());
        }
      } catch (err) {
        if (_disposed) return;
        _selectedBusId = previousBusId;
        _selectedRouteId = previousRouteId;
        _actionError = err.toString().replaceFirst('Exception: ', '');
        unawaited(_refreshGeometry());
      } finally {
        if (!_disposed) {
          _isSyncingAssignment = false;
          _notify();
        }
      }
    }
  }

  Future<void> selectRoute(String routeId) async {
    if (isOnTrip) return;
    if (authorizedRoutes.every((r) => r.id != routeId)) return;
    final conflict = activeTripConflictForRoute(routeId);
    if (conflict != null) {
      _actionError =
          'Route ${conflict.routeName} is currently on an active trip (Bus ${conflict.busNumber}). Wait until that trip ends or select another route.';
      _assignmentNotice = null;
      _notify();
      return;
    }
    final previousRouteId = _selectedRouteId;
    _selectedRouteId = routeId;
    _actionError = null;
    _assignmentNotice = null;
    _notify();
    unawaited(_refreshGeometry());

    final bus = selectedBus;
    if (isDriver && bus != null && _operatorRepository != null) {
      _isSyncingAssignment = true;
      _notify();
      try {
        final updated = await _operatorRepository.selectDriverAssignment(
          userId: _user.id,
          busId: bus.id,
          routeId: routeId,
        );
        if (_disposed) return;
        if (updated != null) {
          _workspace = updated;
          _selectedBusId = updated.assignedBus?.id ?? bus.id;
          _selectedRouteId = updated.assignedBus?.assignedRouteId ?? routeId;
          _assignmentNotice = 'Selected route updated in Admin portal.';
          unawaited(_refreshGeometry());
        }
      } catch (err) {
        if (_disposed) return;
        _selectedRouteId = previousRouteId;
        _actionError = err.toString().replaceFirst('Exception: ', '');
        unawaited(_refreshGeometry());
      } finally {
        if (!_disposed) {
          _isSyncingAssignment = false;
          _notify();
        }
      }
    }
  }

  void selectDirection(TripDirection direction) {
    if (isOnTrip) return;
    _selectedDirection = direction;
    _actionError = null;
    _notify();
    unawaited(_refreshGeometry());
  }

  Future<bool> startTrip() async {
    if (_tripRepository == null || _isMutatingTrip) return false;
    final validation = preTripValidationError;
    if (validation != null) {
      _actionError = validation;
      _notify();
      return false;
    }

    final bus = selectedBus!;
    final route = selectedRoute!;
    final profile = _workspace?.profile;

    _isMutatingTrip = true;
    _actionError = null;
    _notify();

    try {
      final rawExisting = await _tripRepository.fetchMyActiveTrip(_user.id);
      final existing =
          (rawExisting != null && !_endedTripIds.contains(rawExisting.tripId))
              ? rawExisting
              : null;
      if (existing != null) {
        if (_disposed) return false;
        _activeTrip = existing;
        _selectedBusId = existing.busId;
        _selectedRouteId = existing.routeId;
        _selectedDirection = existing.direction;
        _initProgressFromActiveRoute(existing.direction);
        _bindTimelineStream(existing.tripId, existing.direction);
        _isMutatingTrip = false;
        _notify();
        unawaited(_syncAndResumeNativeService(existing, _workspace));
        return true;
      }

      // Enforce Location permissions, phone Location toggle ON, and a live
      // GPS fix BEFORE creating any trip record in Firestore or backend.
      PreTripLocationFix? initialLocation;
      if (_backgroundGpsBridge != null) {
        final perms = await _backgroundGpsBridge.checkPermissionsStatus();
        _permissionsStatus = perms;
        if (!perms.hasAnyLocation) {
          _actionError =
              'Location permission is required. Allow Precise Location before starting a trip.';
          return false;
        }
        if (!perms.locationServicesEnabled) {
          _actionError =
              'Phone Location is turned OFF. Turn on device Location to start your trip and send live bus coordinates.';
          return false;
        }
        initialLocation = await _backgroundGpsBridge.acquireInitialGpsFix();
        if (_disposed) return false;
        if (initialLocation == null || !initialLocation.hasValidCoordinates) {
          _actionError =
              'Could not acquire a live GPS coordinate yet. Ensure Location is ON (High Accuracy) and tap Start Trip again.';
          return false;
        }
      }

      DirectionRouteGeometry geometry;
      final cachedGeo = _activeGeometry;
      if (cachedGeo != null &&
          cachedGeo.isRoadGeometry &&
          cachedGeo.routeId == route.id &&
          cachedGeo.routeVersion == route.version &&
          cachedGeo.direction == _selectedDirection &&
          cachedGeo.points.length >= 2) {
        geometry = cachedGeo;
      } else {
        geometry = await _geometryService
            .fetchDirectionalGeometry(
              route: route,
              direction: _selectedDirection,
            )
            .timeout(
              const Duration(seconds: 3),
              onTimeout: () {
                final stopPts = route
                    .orderedStopsFor(_selectedDirection)
                    .map((s) => GeoPointCoord(latitude: s.latitude, longitude: s.longitude))
                    .toList(growable: false);
                return DirectionRouteGeometry(
                  routeId: route.id,
                  routeVersion: route.version,
                  direction: _selectedDirection,
                  points: stopPts,
                  encodedPolyline: RoutingGeometryService.encodePolyline(stopPts),
                );
              },
            );
      }
      if (_disposed) return false;
      _activeGeometry = geometry;

      final started = await _tripRepository.startTrip(
        driverUserId: _user.id,
        driverId: profile?.id ?? _user.id,
        schoolId: bus.schoolId ?? _user.schoolId,
        busId: bus.id,
        busNumber: bus.busNumber,
        routeId: route.id,
        routeName: route.name,
        direction: _selectedDirection,
        routeVersion: route.version,
        canonicalStops: route.stops,
        encodedPolyline: geometry.encodedPolyline,
        initialLocation: initialLocation,
      );
      if (_disposed) return false;
      _endedTripIds.remove(started.tripId);
      _activeTrip = started;
      _pingsCount = initialLocation != null && initialLocation.hasValidCoordinates ? 1 : 0;
      _lastRecordedFixMs = initialLocation?.capturedAt.millisecondsSinceEpoch ?? 0;
      _interruptedTripDetected = false;
      _initProgressFromActiveRoute(started.direction);
      _bindTimelineStream(started.tripId, started.direction);
      // Transition UI immediately into Active Trip view instead of blocking on post-start telemetry.
      _isMutatingTrip = false;
      _notify();

      if (initialLocation != null && initialLocation.hasValidCoordinates) {
        unawaited(
          processTelemetrySample(
            latitude: initialLocation.latitude,
            longitude: initialLocation.longitude,
            accuracyMeters: initialLocation.accuracyMeters,
            sampleTime: initialLocation.capturedAt,
          ),
        );
      }
      unawaited(_startNativeTrackingForTrip(started, profile?.id ?? _user.id));
      return true;
    } catch (err) {
      if (_disposed) return false;
      _actionError = err.toString().replaceFirst('Exception: ', '');
      return false;
    } finally {
      if (!_disposed && _isMutatingTrip) {
        _isMutatingTrip = false;
        _notify();
      }
    }
  }

  /// Processes a live GPS fix against the directional stop timeline and syncs
  /// changed arrival/departure transitions to the shared trip timeline (§10, §15).
  Future<void> processTelemetrySample({
    required double latitude,
    required double longitude,
    required double accuracyMeters,
    required DateTime sampleTime,
  }) async {
    final active = _activeTrip;
    final currentProgress = _progressState;
    if (active == null || currentProgress == null) return;

    final next = BidirectionalTripEngine.evaluateSample(
      state: currentProgress,
      latitude: latitude,
      longitude: longitude,
      accuracyMeters: accuracyMeters,
      sampleTime: sampleTime,
    );
    if (!next.changed) {
      _progressState = next;
      return;
    }

    _progressState = next;
    _activeTrip = ActiveTripSummary(
      tripId: active.tripId,
      busId: active.busId,
      busNumber: active.busNumber,
      routeId: active.routeId,
      routeName: active.routeName,
      direction: active.direction,
      health: active.health,
      routeVersion: active.routeVersion,
      schoolId: active.schoolId,
      encodedPolyline: active.encodedPolyline,
      startedAt: active.startedAt,
      pingsCount: active.pingsCount,
      currentStopName: next.currentStopName,
      upcomingStopName: next.upcomingStopName,
      driverName: active.driverName,
      lastFixAt: sampleTime,
      speedKmh: active.speedKmh,
    );
    _notify();

    await _tripRepository?.syncStopProgressSnapshot(
      tripId: active.tripId,
      busId: active.busId,
      direction: active.direction,
      timeline: next.timeline,
    );
  }

  Future<bool> endTrip() async {
    final active = _activeTrip;
    if (_tripRepository == null || active == null || _isMutatingTrip) return false;

    _isMutatingTrip = true;
    _actionError = null;
    _notify();

    try {
      _endedTripIds.add(active.tripId);
      try {
        await _backgroundGpsBridge?.stopService().timeout(const Duration(seconds: 2));
      } catch (_) {}
      await _tripRepository
          .endTrip(active.tripId, busIdHint: active.busId)
          .timeout(const Duration(seconds: 5), onTimeout: () {});
      if (_disposed) return false;
      unawaited(_timelineSub?.cancel());
      unawaited(_bgStatusSub?.cancel());
      _timelineSub = null;
      _bgStatusSub = null;
      _activeTrip = null;
      _progressState = null;
      _interruptedTripDetected = false;
      _pingsCount = 0;
      _lastRecordedFixMs = 0;
      _isMutatingTrip = false;
      _notify();
      return true;
    } catch (err) {
      if (_disposed) return false;
      _actionError = err.toString().replaceFirst('Exception: ', '');
      return false;
    } finally {
      if (!_disposed && _isMutatingTrip) {
        _isMutatingTrip = false;
        _notify();
      }
    }
  }

  void clearActionError() {
    if (_actionError != null) {
      _actionError = null;
      _notify();
    }
  }

  void _initProgressFromActiveRoute(TripDirection direction) {
    final route = selectedRoute;
    if (route == null) return;
    _progressState = BidirectionalTripEngine.initialState(
      canonicalStops: route.stops,
      direction: direction,
    );
  }

  void _bindTimelineStream(String tripId, TripDirection direction) {
    unawaited(_timelineSub?.cancel());
    _timelineSub = _tripRepository?.watchTripStopTimeline(tripId).listen((items) {
      if (_disposed || items.isEmpty) return;
      final existing = _progressState;
      // Do not overwrite an active in-memory BidirectionalProgressState that already has
      // corridor proximity envelopes and newer progression samples from this device.
      if (existing != null && existing.lastSampleTime != null) {
        final incomingSig = _timelineStopsSignature(items);
        final existingSig = _timelineStopsSignature(existing.timeline);
        if (incomingSig != existingSig) {
          final mergedStops = items.map((e) => e.stop).toList(growable: false);
          _progressState = BidirectionalTripEngine.mergeUpdatedStops(
            state: existing,
            canonicalStops: mergedStops,
          );
          _notify();
          return;
        }
        final localClosed = existing.timeline
            .where((s) =>
                s.status == StopStatus.covered ||
                s.status == StopStatus.atStop ||
                s.status == StopStatus.missed)
            .length;
        final remoteClosed = items
            .where((s) =>
                s.status == StopStatus.covered ||
                s.status == StopStatus.atStop ||
                s.status == StopStatus.missed)
            .length;
        if (localClosed >= remoteClosed) {
          return;
        }
      }

      String? derivedCurrent;
      String? derivedUpcoming;
      int? derivedActiveIdx;
      for (var i = 0; i < items.length; i++) {
        final item = items[i];
        if (item.status == StopStatus.atStop) {
          derivedActiveIdx = i;
          derivedCurrent = item.stop.name;
        } else if (item.status == StopStatus.covered && derivedActiveIdx == null) {
          derivedCurrent = item.stop.name;
        }
        if (derivedUpcoming == null &&
            (item.status == StopStatus.arriving ||
                item.status == StopStatus.upcoming ||
                item.status == StopStatus.destination)) {
          derivedUpcoming = item.stop.name;
        }
      }

      _progressState = BidirectionalProgressState(
        direction: direction,
        timeline: items,
        lastSampleTime: existing?.lastSampleTime,
        lastFix: existing?.lastFix,
        activeStopIndex: derivedActiveIdx ?? existing?.activeStopIndex,
        currentStopName: derivedCurrent ?? existing?.currentStopName,
        upcomingStopName: derivedUpcoming,
        stopEnvelopes: existing?.stopEnvelopes ?? const {},
        changed: false,
      );
      _notify();
    });
  }

  Future<void> _refreshGeometry() async {
    final route = selectedRoute;
    if (route == null) {
      if (_activeGeometry != null) {
        _activeGeometry = null;
        _notify();
      }
      return;
    }
    final direction = _activeTrip?.direction ?? _selectedDirection;
    final orderedStops = route.orderedStopsFor(direction);
    final stopPoints = orderedStops
        .map((s) => GeoPointCoord(latitude: s.latitude, longitude: s.longitude))
        .toList(growable: false);
    final stopSig = DirectionRouteGeometry.computeStopsSignature(route, direction);
    if (_activeGeometry == null ||
        _activeGeometry!.routeId != route.id ||
        _activeGeometry!.routeVersion != route.version ||
        _activeGeometry!.direction != direction ||
        (_activeGeometry!.stopsSignature.isNotEmpty &&
            _activeGeometry!.stopsSignature != stopSig)) {
      _activeGeometry = DirectionRouteGeometry(
        routeId: route.id,
        routeVersion: route.version,
        direction: direction,
        points: stopPoints,
        encodedPolyline: RoutingGeometryService.encodePolyline(stopPoints),
        stopsSignature: stopSig,
      );
      _notify();
    }

    final resolved = await _geometryService.fetchDirectionalGeometry(
      route: route,
      direction: direction,
    );
    if (_disposed) return;
    final latestRoute = selectedRoute;
    if (latestRoute?.id != route.id || (_activeTrip?.direction ?? _selectedDirection) != direction) {
      return;
    }
    if (DirectionRouteGeometry.computeStopsSignature(latestRoute!, direction) != stopSig) {
      return;
    }
    _activeGeometry = DirectionRouteGeometry(
      routeId: resolved.routeId,
      routeVersion: resolved.routeVersion,
      direction: resolved.direction,
      points: resolved.points,
      encodedPolyline: resolved.encodedPolyline,
      totalDistanceKm: resolved.totalDistanceKm,
      totalDurationMinutes: resolved.totalDurationMinutes,
      isRoadGeometry: resolved.isRoadGeometry,
      stopsSignature: stopSig,
    );
    _notify();
  }

  /// Applies a coordinator-edited route in memory immediately so the Coordinator
  /// and active trip views reflect changes before Firestore/backend finishes round-tripping.
  void applyUpdatedRoute(RouteSummary updated) {
    if (_disposed) return;
    final currentWs = _workspace;
    if (currentWs != null) {
      final updatedRoutes = <RouteSummary>[
        for (final r in currentWs.authorizedRoutes) r.id == updated.id ? updated : r,
        if (!currentWs.authorizedRoutes.any((r) => r.id == updated.id)) updated,
      ];
      final updatedBuses = currentWs.authorizedBuses
          .map(
            (b) => b.assignedRouteId == updated.id
                ? BusInfo(
                    id: b.id,
                    busNumber: b.busNumber,
                    schoolId: b.schoolId,
                    registrationNumber: b.registrationNumber,
                    model: b.model,
                    assignedRouteId: b.assignedRouteId,
                    routeName: updated.name,
                    capacity: b.capacity,
                    status: b.status,
                  )
                : b,
          )
          .toList(growable: false);
      final currentBus = currentWs.assignedBus;
      final nextBus = (currentBus != null && currentBus.assignedRouteId == updated.id)
          ? BusInfo(
              id: currentBus.id,
              busNumber: currentBus.busNumber,
              schoolId: currentBus.schoolId,
              registrationNumber: currentBus.registrationNumber,
              model: currentBus.model,
              assignedRouteId: currentBus.assignedRouteId,
              routeName: updated.name,
              capacity: currentBus.capacity,
              status: currentBus.status,
            )
          : currentBus;
      _workspace = OperatorWorkspace(
        profile: currentWs.profile,
        assignedBus: nextBus,
        authorizedBuses: updatedBuses,
        authorizedRoutes: updatedRoutes,
        passengers: currentWs.passengers,
        parentUserIds: currentWs.parentUserIds,
      );
    }

    if (isOnTrip && _progressState != null) {
      final activeRouteId = _activeTrip?.routeId ?? _selectedRouteId;
      if (activeRouteId == updated.id) {
        _progressState = BidirectionalTripEngine.mergeUpdatedStops(
          state: _progressState!,
          canonicalStops: updated.stops,
        );
      }
    }

    if (selectedRoute?.id == updated.id || _activeTrip?.routeId == updated.id) {
      unawaited(_refreshGeometry());
    }
    _notify();
    unawaited(loadWorkspace());
  }

  static String _timelineStopsSignature(List<StopProgressItem> items) {
    final buffer = StringBuffer('${items.length}:');
    for (final item in items) {
      final s = item.stop;
      buffer.write(
        '${s.stopId}|${s.name.trim()}|${s.latitude.toStringAsFixed(5)},${s.longitude.toStringAsFixed(5)};',
      );
    }
    return buffer.toString();
  }

  void _bindSchoolTripsStream() {
    if (!isDriver || _tripRepository == null) return;
    final schoolId = _effectiveSchoolId;
    if (schoolId == null || schoolId.isEmpty) return;
    if (_boundSchoolTripsSchoolId == schoolId && _schoolTripsSub != null) return;
    _boundSchoolTripsSchoolId = schoolId;
    unawaited(_schoolTripsSub?.cancel());
    _schoolTripsSub = _tripRepository.watchSchoolActiveTrips(schoolId).listen(
      (trips) {
        if (_disposed) return;
        _schoolActiveTrips = trips;
        _notify();
      },
      onError: (_) {},
    );
  }

  void _bindWorkspaceStream() {
    final repo = _operatorRepository;
    if (repo is! FirebaseOperatorRepository) return;
    unawaited(_workspaceSub?.cancel());
    _workspaceSub = repo.watchOperatorWorkspace(_user).listen(
      (fresh) {
        if (_disposed || fresh == null) return;
        final prevRoute = selectedRoute;
        final prevSig = prevRoute != null
            ? DirectionRouteGeometry.computeStopsSignature(
                prevRoute,
                _activeTrip?.direction ?? _selectedDirection,
              )
            : null;
        _workspace = fresh;
        _bindSchoolTripsStream();
        if (!isOnTrip) {
          final hasCurrentBus =
              _selectedBusId != null && authorizedBuses.any((b) => b.id == _selectedBusId);
          if (!hasCurrentBus) {
            _selectedBusId = fresh.assignedBus?.id ??
                (authorizedBuses.isNotEmpty ? authorizedBuses.first.id : null);
          }
          final hasCurrentRoute =
              _selectedRouteId != null && authorizedRoutes.any((r) => r.id == _selectedRouteId);
          if (!hasCurrentRoute) {
            _syncDefaultRouteForSelectedBus();
          }
          unawaited(_refreshGeometry());
        } else {
          final updatedRoute = selectedRoute;
          if (updatedRoute != null) {
            final dir = _activeTrip?.direction ?? _selectedDirection;
            final nextSig = DirectionRouteGeometry.computeStopsSignature(updatedRoute, dir);
            if (prevSig != null && nextSig != prevSig) {
              if (_progressState != null) {
                _progressState = BidirectionalTripEngine.mergeUpdatedStops(
                  state: _progressState!,
                  canonicalStops: updatedRoute.stops,
                );
              }
              unawaited(_refreshGeometry());
            }
          }
        }
        _notify();
      },
      onError: (_) {},
    );
  }

  Future<void> _refreshWorkspaceSilently() async {
    final repo = _operatorRepository;
    if (repo is! FirebaseOperatorRepository) return;
    try {
      final fresh = await repo.refreshWorkspaceFromBackend(_user);
      if (_disposed || fresh == null) return;
      _workspace = fresh;
      _bindSchoolTripsStream();
      if (!isOnTrip) {
        final hasCurrentBus = _selectedBusId != null &&
            authorizedBuses.any((b) => b.id == _selectedBusId);
        if (!hasCurrentBus) {
          _selectedBusId = fresh.assignedBus?.id ??
              (authorizedBuses.isNotEmpty ? authorizedBuses.first.id : null);
        }
        final hasCurrentRoute = _selectedRouteId != null &&
            authorizedRoutes.any((r) => r.id == _selectedRouteId);
        if (!hasCurrentRoute) {
          _syncDefaultRouteForSelectedBus();
        }
        unawaited(_refreshGeometry());
      }
      _notify();
    } catch (_) {
      // Non-fatal background sync failure; keep Firestore workspace visible.
    }
  }

  void _syncDefaultRouteForSelectedBus() {
    final preferredId = selectedBus?.assignedRouteId;
    if (preferredId != null && authorizedRoutes.any((r) => r.id == preferredId)) {
      _selectedRouteId = preferredId;
    } else if (authorizedRoutes.isNotEmpty) {
      _selectedRouteId = authorizedRoutes.first.id;
    } else {
      _selectedRouteId = null;
    }
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<void> refreshTrackingReadiness() async {
    final bridge = _backgroundGpsBridge;
    if (bridge == null) return;
    try {
      _permissionsStatus = await bridge.checkPermissionsStatus();
      _nativeStatus = await bridge.getServiceStatus();
      if (_nativeStatus?.interruptedWasActive == true) {
        _interruptedTripDetected = true;
      }
      _notify();
    } catch (_) {
      // Non-fatal readiness poll error.
    }
  }

  /// Requests startup notification readiness without premature background location prompts.
  Future<void> requestStartupNotificationReadiness() async {
    final bridge = _backgroundGpsBridge;
    if (bridge == null) return;
    _permissionsStatus = await bridge.requestStartupPermissions();
    _notify();
  }

  /// Requests foreground location, notifications, Android "Allow all the time",
  /// and system Location Services after clicking Start Trip (§15, User Request #42).
  Future<StartPermissionGateResult> prepareAndValidateStartPermissionsWithDetails() async {
    _hasAttemptedStart = true;
    _actionError = null;
    final bridge = _backgroundGpsBridge;
    if (bridge == null) {
      _notify();
      return StartPermissionGateResult.ready;
    }

    var perms = await bridge.requestForegroundPermissions();
    _permissionsStatus = perms;
    if (!perms.hasAnyLocation) {
      _notify();
      return StartPermissionGateResult.missingPermission;
    }
    if (!perms.backgroundLocation) {
      perms = await bridge.requestBackgroundPermission();
      _permissionsStatus = perms;
    }
    perms = await bridge.ensureDeviceLocationEnabled();
    _permissionsStatus = perms;
    _notify();
    if (!perms.locationServicesEnabled) {
      return StartPermissionGateResult.locationServicesDisabled;
    }
    return StartPermissionGateResult.ready;
  }

  Future<bool> prepareAndValidateStartPermissions() async {
    final result = await prepareAndValidateStartPermissionsWithDetails();
    return result == StartPermissionGateResult.ready;
  }

  Future<void> requestPreciseLocation() async {
    final bridge = _backgroundGpsBridge;
    if (bridge == null) return;
    _permissionsStatus = await bridge.requestForegroundPermissions();
    _notify();
  }

  Future<void> requestBackgroundAlways() async {
    final bridge = _backgroundGpsBridge;
    if (bridge == null) return;
    final next = await bridge.requestBackgroundPermission();
    _permissionsStatus = next;
    if (!next.backgroundLocation) {
      await bridge.openLocationSettings();
    }
    _notify();
  }

  Future<void> openBatterySettings() async {
    await _backgroundGpsBridge?.openBatteryOptimizationSettings();
  }

  Future<void> openLocationSettings() async {
    await _backgroundGpsBridge?.openLocationSettings();
  }

  Future<void> openDeviceLocationSettings() async {
    await _backgroundGpsBridge?.openDeviceLocationSettings();
  }

  void dismissInterruptedNotice() {
    if (_interruptedTripDetected) {
      _interruptedTripDetected = false;
      _notify();
    }
  }

  Future<void> _syncAndResumeNativeService(
    ActiveTripSummary resumedTrip,
    OperatorWorkspace? loaded,
  ) async {
    final bridge = _backgroundGpsBridge;
    if (bridge == null) return;
    try {
      _permissionsStatus = await bridge.checkPermissionsStatus();
      final status = await bridge.getServiceStatus();
      _nativeStatus = status;
      final driverId = loaded?.profile.id ?? _user.id;
      if (status.interruptedWasActive || !status.isRunning) {
        _interruptedTripDetected = status.interruptedWasActive || !status.isRunning;
        await _startNativeTrackingForTrip(resumedTrip, driverId);
      } else {
        _bindNativeStatusStream();
      }
    } catch (_) {
      // Keep trip active even if native telemetry status query lags.
    }
  }

  Future<void> _startNativeTrackingForTrip(
    ActiveTripSummary trip,
    String driverId,
  ) async {
    final bridge = _backgroundGpsBridge;
    if (bridge == null) return;
    _bindNativeStatusStream();
    final status = await bridge.startService(
      busId: trip.busId,
      tripId: trip.tripId,
      driverId: driverId,
      driverUserId: _user.id,
    );
    if (_disposed) return;
    _nativeStatus = status;
  }

  void _bindNativeStatusStream() {
    final bridge = _backgroundGpsBridge;
    if (bridge == null) return;
    unawaited(_bgStatusSub?.cancel());
    _bgStatusSub = bridge.statusStream.listen((status) {
      if (_disposed) return;
      _nativeStatus = status;
      if (status.interruptedWasActive && isOnTrip) {
        _interruptedTripDetected = true;
      }
      if (isOnTrip &&
          status.locationEnabled &&
          status.gpsStatus == 'active' &&
          status.hasValidCoordinates &&
          status.lastGpsAtMs > _lastRecordedFixMs) {
        _lastRecordedFixMs = status.lastGpsAtMs;
        _pingsCount++;
        final sampleTime = DateTime.fromMillisecondsSinceEpoch(status.lastGpsAtMs, isUtc: true);
        void _ = processTelemetrySample(
          latitude: status.latitude,
          longitude: status.longitude,
          accuracyMeters: status.accuracyMeters,
          sampleTime: sampleTime,
        );
        final active = _activeTrip;
        final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
        if (active != null && (nowMs - _lastLiveSyncMs >= 4000)) {
          _lastLiveSyncMs = nowMs;
          unawaited(
            _tripRepository?.syncLiveTelemetry(
                  tripId: active.tripId,
                  busId: active.busId,
                  latitude: status.latitude,
                  longitude: status.longitude,
                  speedKmh: status.speedKmh,
                  heading: status.heading,
                  accuracyMeters: status.accuracyMeters,
                  gpsStatus: status.gpsStatus,
                  serviceState: 'active',
                  routeName: active.routeName,
                  direction: active.direction,
                  currentStopName: currentStopName,
                  upcomingStopName: upcomingStopName,
                  sampleTime: sampleTime,
                ) ??
                Future<void>.value(),
          );
        }
      }
      _notify();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_timelineSub?.cancel());
    unawaited(_bgStatusSub?.cancel());
    unawaited(_workspaceSub?.cancel());
    unawaited(_schoolTripsSub?.cancel());
    _timelineSub = null;
    _bgStatusSub = null;
    _workspaceSub = null;
    _schoolTripsSub = null;
    super.dispose();
  }
}
