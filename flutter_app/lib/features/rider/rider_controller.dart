import 'dart:async';

import 'package:flutter/foundation.dart';
import '../../core/config/app_constants.dart';
import '../../core/models/domain_models.dart';
import '../../core/services/firebase_notification_repository.dart';
import '../../core/services/firebase_rider_repository.dart';
import '../../core/services/firebase_trip_repository.dart';
import '../../core/services/routing_geometry_service.dart';
import '../../core/services/service_contracts.dart';
import '../trips/bidirectional_trip_engine.dart';

/// Shared state controller for `STUDENT` and `STAFF` tracking (§11, §12, §13, §14).
/// Provides school-wide active bus listing, search by bus number/route name,
/// automatic assigned-stop highlighting, ephemeral manual stop selection,
/// live route geometry, and non-fabricated stop timelines.
class RiderController extends ChangeNotifier {
  RiderController({
    required this._user,
    this._riderRepository,
    this._tripRepository,
    this._telemetryRepository,
    this._notificationRepository,
    RoutingGeometryService? geometryService,
  }) : _geometryService = geometryService ?? RoutingGeometryService();

  AppUser _user;
  final RiderRepository? _riderRepository;
  final TripRepository? _tripRepository;
  final TelemetryRepository? _telemetryRepository;
  final NotificationRepository? _notificationRepository;
  final RoutingGeometryService _geometryService;

  bool _isLoading = false;
  bool _disposed = false;
  String? _loadError;
  String _searchQuery = '';

  RiderProfile? _profile;
  RouteSummary? _assignedRoute;
  List<CampusBusOverview> _campusBuses = const [];
  List<RouteSummary> _campusRoutes = const [];
  CampusBusOverview? _previewedBus;
  List<ActiveTripSummary> _firestoreActiveTrips = const [];
  List<ActiveTripSummary> _backendActiveTrips = const [];
  List<ActiveTripSummary> _activeTrips = const [];
  final Map<String, ActiveTripSummary> _recentlyEndedByBusId = {};
  final Set<String> _endedTripIds = {};
  final Set<String> _seenAlertIds = {};
  final DateTime _sessionStartedUtc = DateTime.now().toUtc();
  List<RiderNotificationItem> _notifications = const [];
  ActiveTripSummary? _selectedTrip;
  RouteSummary? _selectedTripRoute;
  List<StopProgressItem> _streamedTimeline = const [];
  List<GeoPointCoord> _routePolyline = const [];
  BusTelemetrySnapshot? _liveTelemetry;
  String? _manualSelectedStopId;

  StreamSubscription<List<ActiveTripSummary>>? _tripsSub;
  StreamSubscription<List<StopProgressItem>>? _timelineSub;
  StreamSubscription<BusTelemetrySnapshot?>? _telemetrySub;
  StreamSubscription<List<RiderNotificationItem>>? _notificationsSub;
  StreamSubscription<List<CampusBusOverview>>? _campusSub;
  StreamSubscription<List<RouteSummary>>? _routesSub;
  Timer? _stalenessTimer;

  AppUser get user => _user;
  bool get isLoading => _isLoading;
  String? get loadError => _loadError;
  String get searchQuery => _searchQuery;
  RiderProfile? get profile => _profile;
  RouteSummary? get assignedRoute => _assignedRoute;
  List<CampusBusOverview> get campusBuses => _campusBuses;
  List<RouteSummary> get campusRoutes => _campusRoutes;
  CampusBusOverview? get previewedBus => _previewedBus;
  List<ActiveTripSummary> get activeTrips => _activeTrips;
  List<ActiveTripSummary> get recentlyEndedTrips {
    final activeBusIds = _activeTrips.map((t) => t.busId).toSet();
    final q = _searchQuery.trim().toLowerCase();
    return _recentlyEndedByBusId.values
        .where((t) => !activeBusIds.contains(t.busId))
        .where(
          (t) =>
              q.isEmpty ||
              t.busNumber.toLowerCase().contains(q) ||
              t.routeName.toLowerCase().contains(q),
        )
        .toList(growable: false);
  }
  ActiveTripSummary? recentlyEndedForBus(String? busId) {
    if (busId == null || busId.isEmpty) return null;
    if (_activeTrips.any((t) => t.busId == busId)) return null;
    return _recentlyEndedByBusId[busId];
  }
  bool isBusRecentlyEnded(String busId) => recentlyEndedForBus(busId) != null;
  List<RiderNotificationItem> get notifications => _notifications;
  int get unreadNotificationCount => _notifications.where((n) => !n.isRead).length;
  ActiveTripSummary? get selectedTrip => _selectedTrip;
  bool get hasLiveStopTimeline => _streamedTimeline.isNotEmpty;
  List<GeoPointCoord> get routePolyline => _routePolyline;
  BusTelemetrySnapshot? get liveTelemetry => _liveTelemetry;
  String? get manualSelectedStopId => _manualSelectedStopId;

  /// Filters live active trips across the school by bus number or route name (§11, §13).
  List<ActiveTripSummary> get filteredActiveTrips {
    final q = _searchQuery.trim().toLowerCase();
    final trips = _activeTrips;
    if (q.isEmpty) return trips;
    return trips
        .where(
          (trip) =>
              trip.busNumber.toLowerCase().contains(q) ||
              trip.routeName.toLowerCase().contains(q),
        )
        .toList(growable: false);
  }

  /// Filters configured school buses & routes across the campus by bus, route, or stop name.
  List<CampusBusOverview> get filteredCampusBuses {
    final q = _searchQuery.trim().toLowerCase();
    final buses = _campusBuses;
    if (q.isEmpty) return buses;
    return buses
        .where(
          (bus) =>
              bus.busNumber.toLowerCase().contains(q) ||
              (bus.assignedRouteName ?? '').toLowerCase().contains(q) ||
              bus.stops.any((s) => s.name.toLowerCase().contains(q)),
        )
        .toList(growable: false);
  }

  /// Filters ALL active school routes across campus (assigned and unassigned) by route or stop name.
  List<RouteSummary> get filteredCampusRoutes {
    final q = _searchQuery.trim().toLowerCase();
    final routes = _campusRoutes;
    if (q.isEmpty) return routes;
    return routes
        .where(
          (route) =>
              route.name.toLowerCase().contains(q) ||
              route.stops.any((s) => s.name.toLowerCase().contains(q)),
        )
        .toList(growable: false);
  }

  /// Active stop timeline when inspecting a trip, or ordered stops before trip start (§14).
  List<StopProgressItem> get timeline {
    final trip = _selectedTrip;
    final assignedId = _resolvedAssignedStopId;

    List<StopProgressItem> base;
    if (_streamedTimeline.isNotEmpty) {
      if (trip != null &&
          _selectedTripRoute != null &&
          !_timelineMatchesRoute(_streamedTimeline, _selectedTripRoute!, trip.direction)) {
        base = _reconcileTimelineWithRoute(_streamedTimeline, _selectedTripRoute!, trip.direction);
      } else {
        base = _streamedTimeline;
      }
    } else if (trip != null && _selectedTripRoute != null) {
      base = BidirectionalTripEngine.buildInitialTimeline(
        canonicalStops: _selectedTripRoute!.stops,
        direction: trip.direction,
        assignedStopId: assignedId,
      );
    } else if (trip == null && (_selectedTripRoute ?? _assignedRoute) != null) {
      final previewRoute = _selectedTripRoute ?? _assignedRoute!;
      base = BidirectionalTripEngine.buildInitialTimeline(
        canonicalStops: previewRoute.stops,
        direction: TripDirection.homeToCollege,
        assignedStopId: assignedId,
      );
    } else {
      return const [];
    }

    if (assignedId == null) return base;
    return base
        .map(
          (item) => item.stop.stopId == assignedId
              ? item.copyWith(isAssignedStop: true)
              : item,
        )
        .toList(growable: false);
  }

  String? get _resolvedAssignedStopId {
    final p = _profile;
    final trip = _selectedTrip;
    if (p == null) return null;
    final direction = trip?.direction ?? TripDirection.homeToCollege;
    final candidateId = p.stopIdForDirection(direction);
    final candidateName = p.stopNameForDirection(direction);

    final stopsSource = _streamedTimeline.isNotEmpty
        ? _streamedTimeline.map((e) => e.stop).toList(growable: false)
        : (_selectedTripRoute?.stops ?? _assignedRoute?.stops ?? const <BusStopItem>[]);

    if (candidateId != null && stopsSource.any((s) => s.stopId == candidateId)) {
      return candidateId;
    }
    if (candidateName != null && candidateName.trim().isNotEmpty) {
      final lower = candidateName.trim().toLowerCase();
      for (final stop in stopsSource) {
        if (stop.name.trim().toLowerCase() == lower) {
          return stop.stopId;
        }
      }
    }
    return null;
  }

  String? get assignedStopId => _resolvedAssignedStopId;

  String? get highlightedStopId => _manualSelectedStopId ?? _resolvedAssignedStopId;

  StopProgressItem? get selectedStopDetail {
    final targetId = highlightedStopId;
    if (targetId == null) return null;
    for (final item in timeline) {
      if (item.stop.stopId == targetId) return item;
    }
    return null;
  }

  StopProgressItem? get nextStopItem {
    for (final item in timeline) {
      if (item.status == StopStatus.arriving ||
          item.status == StopStatus.upcoming ||
          item.status == StopStatus.destination) {
        return item;
      }
    }
    return null;
  }

  /// Live bus coordinates are displayed only during an active trip with valid,
  /// non-stale coordinates (§14, §15).
  bool get hasVisibleLiveBusPosition {
    final trip = _selectedTrip;
    if (trip == null || trip.health == TelemetryHealth.ended) return false;
    final tel = _liveTelemetry;
    if (tel != null) {
      if (!tel.hasValidCoordinates) return false;
      if (tel.health == TelemetryHealth.ended) return false;
      if (tel.isStaleAt(DateTime.now().toUtc(), staleTimeoutMs: AppConstants.clientGpsStaleTimeoutMs)) {
        return false;
      }
      return true;
    }
    return trip.hasInitialLocation;
  }

  /// Active bus coordinate + heading resolved from live telemetry or verified initial fix.
  ({double latitude, double longitude, double speedKmh, double heading})? get visibleBusPoint {
    if (!hasVisibleLiveBusPosition) return null;
    final tel = _liveTelemetry;
    if (tel != null && tel.hasValidCoordinates && tel.health != TelemetryHealth.ended) {
      return (
        latitude: tel.latitude,
        longitude: tel.longitude,
        speedKmh: tel.speedKmh,
        heading: tel.heading,
      );
    }
    final trip = _selectedTrip;
    if (trip != null && trip.hasInitialLocation) {
      return (
        latitude: trip.initialLatitude!,
        longitude: trip.initialLongitude!,
        speedKmh: trip.speedKmh,
        heading: 0.0,
      );
    }
    return null;
  }

  void syncUser(AppUser nextUser) {
    if (_user.id == nextUser.id && _user.role == nextUser.role && _user.schoolId == nextUser.schoolId) {
      _user = nextUser;
      return;
    }
    _user = nextUser;
    void _ = initialize();
  }

  Future<void> initialize() async {
    _isLoading = true;
    _loadError = null;
    _notify();

    try {
      final initialSchoolId = _user.schoolId ?? '';
      if (initialSchoolId.isNotEmpty) {
        _startWatchingSchoolTrips();
      }
      _startWatchingNotifications();
      if (_notificationRepository != null) {
        unawaited(_notificationRepository.registerFcmToken(_user.id));
      }

      if (_riderRepository != null) {
        final profileFuture = _riderRepository.fetchRiderProfile(_user);
        final campusFuture = initialSchoolId.isNotEmpty
            ? _riderRepository.fetchCampusOverview(initialSchoolId)
            : Future<List<CampusBusOverview>>.value(const []);
        final routesFuture = initialSchoolId.isNotEmpty
            ? _riderRepository.fetchCampusRoutes(initialSchoolId)
            : Future<List<RouteSummary>>.value(const []);

        final results = await Future.wait<Object?>([profileFuture, campusFuture, routesFuture]);
        if (_disposed) return;

        _profile = results[0] as RiderProfile?;
        final loadedSchoolId = _profile?.schoolId ?? initialSchoolId;
        var initialBuses = results[1] as List<CampusBusOverview>;
        var initialRoutes = results[2] as List<RouteSummary>;
        if (loadedSchoolId.isNotEmpty && loadedSchoolId != initialSchoolId) {
          _startWatchingSchoolTrips();
          final reloaded = await Future.wait<Object?>([
            _riderRepository.fetchCampusOverview(loadedSchoolId),
            _riderRepository.fetchCampusRoutes(loadedSchoolId),
          ]);
          if (_disposed) return;
          initialBuses = reloaded[0] as List<CampusBusOverview>;
          initialRoutes = reloaded[1] as List<RouteSummary>;
        } else if (loadedSchoolId.isNotEmpty) {
          _startWatchingSchoolTrips();
        }

        _applyFreshCampusData(freshBuses: initialBuses, freshRoutes: initialRoutes);

        final assignedRouteId = _profile?.assignedRouteId;
        if (_assignedRoute == null && assignedRouteId != null && assignedRouteId.isNotEmpty) {
          _assignedRoute = await _riderRepository.fetchRouteById(assignedRouteId);
          if (_disposed) return;
        }
      }
      if (_disposed) return;

      _isLoading = false;
      _notify();

      _startWatchingCampusBuses(_profile?.schoolId ?? initialSchoolId);
      unawaited(_refreshCampusFromBackendSilently(_profile?.schoolId ?? initialSchoolId));
      unawaited(_refreshActiveTripsFromBackendSilently(_profile?.schoolId ?? initialSchoolId));
      if (_selectedTrip == null && _assignedRoute != null && _routePolyline.isEmpty) {
        unawaited(_loadGeometryForRoute(_assignedRoute!, TripDirection.homeToCollege));
      }
    } catch (err) {
      if (_disposed) return;
      _isLoading = false;
      _loadError = err.toString().replaceFirst('Exception: ', '');
      _notify();
    }
  }

  void setSearchQuery(String query) {
    _searchQuery = query;
    _notify();
    final hasOnTripCampusBusMissing = _campusBuses.any(
      (b) =>
          (b.status ?? '').toLowerCase() == 'on_trip' &&
          !_activeTrips.any((t) => t.busId == b.busId),
    );
    if (hasOnTripCampusBusMissing) {
      final sid = _profile?.schoolId ?? _user.schoolId ?? '';
      if (sid.isNotEmpty) {
        unawaited(_refreshActiveTripsFromBackendSilently(sid));
      }
    }
  }

  /// Opens a trip for inspection and resets any previous manual stop selection (§12).
  Future<void> selectTrip(ActiveTripSummary trip) async {
    final isNewTrip = _selectedTrip?.tripId != trip.tripId;
    _selectedTrip = trip;
    if (isNewTrip) {
      _manualSelectedStopId = null;
      _liveTelemetry = null;
      _streamedTimeline = const [];
      _selectedTripRoute = null;
      _routePolyline = const [];
    }
    _notify();

    await _timelineSub?.cancel();
    await _telemetrySub?.cancel();
    if (_disposed) return;

    if (trip.encodedPolyline != null && trip.encodedPolyline!.isNotEmpty) {
      _routePolyline = RoutingGeometryService.decodePolyline(trip.encodedPolyline);
    }

    if (trip.routeId.isNotEmpty) {
      for (final route in _campusRoutes) {
        if (route.id == trip.routeId) {
          _selectedTripRoute = route;
          break;
        }
      }
      if (_selectedTripRoute == null) {
        for (final bus in _campusBuses) {
          if (bus.assignedRouteId == trip.routeId && bus.routeSummary != null) {
            _selectedTripRoute = bus.routeSummary;
            break;
          }
        }
      }
      if (_selectedTripRoute != null &&
          (_routePolyline.isEmpty || _selectedTripRoute!.version > trip.routeVersion)) {
        _routePolyline = _selectedTripRoute!
            .orderedStopsFor(trip.direction)
            .map((s) => GeoPointCoord(latitude: s.latitude, longitude: s.longitude))
            .toList(growable: false);
      }
    }
    _notify();

    // Subscribe to live timeline & telemetry streams immediately without waiting on route/OSRM HTTP calls.
    if (_tripRepository != null) {
      _timelineSub = _tripRepository.watchTripStopTimeline(trip.tripId).listen((items) {
        if (_disposed || _selectedTrip?.tripId != trip.tripId) return;
        _streamedTimeline = items;
        if (_routePolyline.isEmpty && items.length >= 2) {
          _routePolyline = items
              .map((s) => GeoPointCoord(latitude: s.stop.latitude, longitude: s.stop.longitude))
              .toList(growable: false);
        }
        _notify();
      });
    }

    if (_telemetryRepository != null && trip.busId.isNotEmpty) {
      _telemetrySub = _telemetryRepository.watchBusTelemetry(trip.busId).listen((snapshot) {
        if (_disposed || _selectedTrip?.busId != trip.busId) return;
        if (snapshot == null) return;
        final currentRec = _liveTelemetry?.recordedAt;
        final nextRec = snapshot.recordedAt;
        if (snapshot.health != TelemetryHealth.ended &&
            currentRec != null &&
            nextRec != null &&
            nextRec.isBefore(currentRec)) {
          return;
        }
        _liveTelemetry = snapshot;
        if (snapshot.health == TelemetryHealth.ended && _selectedTrip != null) {
          _stalenessTimer?.cancel();
          _stalenessTimer = null;
          _endedTripIds.add(_selectedTrip!.tripId);
          final endedTrip = _selectedTrip!.copyWith(
            health: TelemetryHealth.ended,
            clearUpcomingStop: true,
            speedKmh: 0.0,
          );
          _selectedTrip = endedTrip;
          _recentlyEndedByBusId[endedTrip.busId] = endedTrip;
          _activeTrips = _activeTrips
              .where((t) => t.tripId != endedTrip.tripId)
              .toList(growable: false);
        } else {
          _ensureStalenessTimer();
        }
        _notify();
      });
    }

    if (_selectedTripRoute == null && trip.routeId.isNotEmpty && _riderRepository != null) {
      final fetchedRoute = await _riderRepository.fetchRouteById(trip.routeId);
      if (!_disposed && _selectedTrip?.tripId == trip.tripId && fetchedRoute != null) {
        _selectedTripRoute = fetchedRoute;
        if (_routePolyline.isEmpty) {
          _routePolyline = fetchedRoute
              .orderedStopsFor(trip.direction)
              .map((s) => GeoPointCoord(latitude: s.latitude, longitude: s.longitude))
              .toList(growable: false);
        }
        _notify();
      }
    }

    if (!_disposed &&
        _selectedTrip?.tripId == trip.tripId &&
        _selectedTripRoute != null &&
        (_selectedTripRoute!.version > trip.routeVersion ||
            trip.encodedPolyline == null ||
            trip.encodedPolyline!.isEmpty)) {
      unawaited(
        _loadGeometryForRoute(
          _selectedTripRoute!,
          trip.direction,
          forceReload: _selectedTripRoute!.version > trip.routeVersion,
        ),
      );
    }
  }

  /// Previews a specific school bus and its configured route & stops before any trip starts.
  Future<void> previewCampusBusRoute(CampusBusOverview bus) async {
    for (final trip in _activeTrips) {
      if (trip.busId == bus.busId) {
        await selectTrip(trip);
        return;
      }
    }
    _stalenessTimer?.cancel();
    _stalenessTimer = null;
    await _timelineSub?.cancel();
    await _telemetrySub?.cancel();
    _selectedTrip = null;
    _previewedBus = bus;
    _manualSelectedStopId = null;
    _liveTelemetry = null;
    _streamedTimeline = const [];
    _selectedTripRoute = bus.routeSummary;
    _routePolyline = RoutingGeometryService.decodePolyline(bus.routeGeometry);
    _notify();
    if (bus.routeSummary != null) {
      unawaited(_loadGeometryForRoute(bus.routeSummary!, TripDirection.homeToCollege));
    }
  }

  /// Previews any school route (even if no bus is currently assigned to it).
  Future<void> previewRoute(RouteSummary route) async {
    for (final trip in _activeTrips) {
      if (trip.routeId == route.id) {
        await selectTrip(trip);
        return;
      }
    }
    CampusBusOverview? matchingBus;
    for (final bus in _campusBuses) {
      if (bus.assignedRouteId == route.id) {
        matchingBus = bus;
        break;
      }
    }
    _stalenessTimer?.cancel();
    _stalenessTimer = null;
    await _timelineSub?.cancel();
    await _telemetrySub?.cancel();
    _selectedTrip = null;
    _previewedBus = matchingBus;
    _manualSelectedStopId = null;
    _liveTelemetry = null;
    _streamedTimeline = const [];
    _selectedTripRoute = route;
    _routePolyline = route.stops
        .map((s) => GeoPointCoord(latitude: s.latitude, longitude: s.longitude))
        .toList(growable: false);
    _notify();
    unawaited(_loadGeometryForRoute(route, TripDirection.homeToCollege));
  }

  /// Previews the assigned route before any trip starts without fabricating a bus position (§14).
  Future<void> previewAssignedRouteBeforeTrip() async {
    _stalenessTimer?.cancel();
    _stalenessTimer = null;
    await _timelineSub?.cancel();
    await _telemetrySub?.cancel();
    _selectedTrip = null;
    _previewedBus = null;
    _selectedTripRoute = null;
    _manualSelectedStopId = null;
    _liveTelemetry = null;
    _streamedTimeline = const [];
    _routePolyline = const [];
    _notify();
    if (_assignedRoute != null) {
      unawaited(_loadGeometryForRoute(_assignedRoute!, TripDirection.homeToCollege));
    }
  }

  /// Selects a stop strictly for viewing; never modifies permanent assignments (§12).
  void selectStopManually(String? stopId) {
    _manualSelectedStopId = stopId;
    _notify();
    final hasOnTripCampusBusMissing = _campusBuses.any(
      (b) =>
          (b.status ?? '').toLowerCase() == 'on_trip' &&
          !_activeTrips.any((t) => t.busId == b.busId),
    );
    if (hasOnTripCampusBusMissing) {
      final sid = _profile?.schoolId ?? _user.schoolId ?? '';
      if (sid.isNotEmpty) {
        unawaited(_refreshActiveTripsFromBackendSilently(sid));
      }
    }
  }

  void clearManualStopSelection() {
    if (_manualSelectedStopId != null) {
      _manualSelectedStopId = null;
      _notify();
    }
  }

  Future<void> markNotificationRead(String notificationId) async {
    await _notificationRepository?.markAsRead(notificationId);
  }

  Future<void> markAllNotificationsRead() async {
    await _notificationRepository?.markAllAsRead(_user.id);
  }

  bool openTripById(String tripId) {
    for (final trip in _activeTrips) {
      if (trip.tripId == tripId) {
        void _ = selectTrip(trip);
        return true;
      }
    }
    return false;
  }

  void _ingestNotifications(List<RiderNotificationItem> items) {
    final freshCutoff = _sessionStartedUtc.subtract(const Duration(minutes: 2));
    for (final item in items) {
      final firstSeen = _seenAlertIds.add(item.id);
      if (!firstSeen) continue;
      final isFresh = !item.createdAt.toUtc().isBefore(freshCutoff);
      if (!item.isRead && isFresh && _notificationRepository != null) {
        final dedupKey = (item.tripId != null && item.tripId!.isNotEmpty)
            ? '${item.tripId}|${item.title}'
            : '${item.title}|${item.message}';
        unawaited(
          _notificationRepository.showLocalAlert(
            id: item.id,
            title: item.title,
            body: item.message,
            dedupKey: dedupKey,
          ),
        );
      }
    }
    _notifications = items;
    _notify();
  }

  void _startWatchingNotifications() {
    unawaited(_notificationsSub?.cancel());
    if (_notificationRepository == null) {
      _notifications = const [];
      return;
    }
    _notificationsSub = _notificationRepository.watchNotifications(_user.id).listen(
      (items) {
        if (_disposed) return;
        _ingestNotifications(items);
      },
      onError: (_) {},
    );
  }

  void _startWatchingSchoolTrips() {
    unawaited(_tripsSub?.cancel());
    final schoolId = _profile?.schoolId ?? _user.schoolId;
    if (_tripRepository == null || schoolId == null || schoolId.isEmpty) {
      _firestoreActiveTrips = const [];
      _reconcileActiveTrips();
      return;
    }

    _tripsSub = _tripRepository.watchSchoolActiveTrips(schoolId).listen(
      (trips) {
        if (_disposed) return;
        _firestoreActiveTrips = trips;
        _reconcileActiveTrips();
      },
      onError: (_) {},
    );
  }

  void _reconcileActiveTrips() {
    final byBus = <String, ActiveTripSummary>{};
    for (final t in _backendActiveTrips) {
      if (_endedTripIds.contains(t.tripId) || t.busId.isEmpty) continue;
      byBus[t.busId] = t;
    }
    for (final t in _firestoreActiveTrips) {
      if (_endedTripIds.contains(t.tripId) || t.busId.isEmpty) continue;
      byBus[t.busId] = t;
    }
    final filteredTrips = byBus.values.toList(growable: false)
      ..sort((a, b) {
        final aMs = a.startedAt?.millisecondsSinceEpoch ?? 0;
        final bMs = b.startedAt?.millisecondsSinceEpoch ?? 0;
        return bMs.compareTo(aMs);
      });

    final previousTrips = _activeTrips;
    final nextIds = filteredTrips.map((t) => t.tripId).toSet();
    final nextBusIds = filteredTrips.map((t) => t.busId).toSet();

    for (final prev in previousTrips) {
      if (!nextIds.contains(prev.tripId) && !nextBusIds.contains(prev.busId)) {
        _endedTripIds.add(prev.tripId);
        _recentlyEndedByBusId[prev.busId] = prev.copyWith(
          health: TelemetryHealth.ended,
          clearUpcomingStop: true,
          speedKmh: 0.0,
        );
      }
    }
    for (final t in filteredTrips) {
      _recentlyEndedByBusId.remove(t.busId);
    }

    _activeTrips = filteredTrips;
    if (_selectedTrip != null) {
      ActiveTripSummary? updatedSelected;
      ActiveTripSummary? replacementForSameBus;
      for (final t in filteredTrips) {
        if (t.tripId == _selectedTrip!.tripId) {
          updatedSelected = t;
          break;
        }
        if (t.busId == _selectedTrip!.busId) {
          replacementForSameBus = t;
        }
      }
      if (updatedSelected != null) {
        _selectedTrip = updatedSelected;
      } else if (_selectedTrip!.health == TelemetryHealth.ended &&
          replacementForSameBus != null) {
        // A fresh trip started for the same bus — promote View Trip automatically to Live.
        void _ = selectTrip(replacementForSameBus);
        return;
      } else {
        // Driver ended the trip — transition View Trip immediately without waiting for telemetry lag.
        _stalenessTimer?.cancel();
        _stalenessTimer = null;
        _endedTripIds.add(_selectedTrip!.tripId);
        final ended = _selectedTrip!.copyWith(
          health: TelemetryHealth.ended,
          clearUpcomingStop: true,
          speedKmh: 0.0,
        );
        _selectedTrip = ended;
        _recentlyEndedByBusId[ended.busId] = ended;
        if (_liveTelemetry != null && _liveTelemetry!.health != TelemetryHealth.ended) {
          _liveTelemetry = BusTelemetrySnapshot(
            busId: _liveTelemetry!.busId,
            latitude: _liveTelemetry!.latitude,
            longitude: _liveTelemetry!.longitude,
            speedKmh: 0.0,
            heading: _liveTelemetry!.heading,
            accuracyMeters: _liveTelemetry!.accuracyMeters,
            health: TelemetryHealth.ended,
            recordedAt: DateTime.now().toUtc(),
          );
        }
      }
    }
    _notify();
    if (filteredTrips.length != previousTrips.length ||
        !nextIds.containsAll(previousTrips.map((t) => t.tripId))) {
      unawaited(_refreshNotificationsSilently());
    }
  }

  Future<void> _refreshActiveTripsFromBackendSilently(String schoolId) async {
    final repo = _tripRepository;
    if (repo is! FirebaseTripRepository || schoolId.isEmpty) return;
    final items = await repo.fetchSchoolActiveTripsFromBackend(schoolId);
    if (_disposed || items == null) return;
    _backendActiveTrips = items;
    _reconcileActiveTrips();
  }

  Future<void> _refreshNotificationsSilently() async {
    final repo = _notificationRepository;
    if (repo is! FirebaseNotificationRepository) return;
    final items = await repo.fetchNotificationsFromBackend();
    if (_disposed || items.isEmpty) return;
    final merged = <String, RiderNotificationItem>{
      for (final n in _notifications) n.id: n,
      for (final n in items) n.id: n,
    }.values.toList(growable: false)
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    _ingestNotifications(merged);
    final hasOnTripCampusBusMissing = _campusBuses.any(
      (b) =>
          (b.status ?? '').toLowerCase() == 'on_trip' &&
          !_activeTrips.any((t) => t.busId == b.busId),
    );
    if (hasOnTripCampusBusMissing) {
      final sid = _profile?.schoolId ?? _user.schoolId ?? '';
      if (sid.isNotEmpty) {
        unawaited(_refreshActiveTripsFromBackendSilently(sid));
      }
    }
  }

  void _ensureStalenessTimer() {
    if (_stalenessTimer != null || _disposed) return;
    _stalenessTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (_disposed) return;
      final tel = _liveTelemetry;
      final trip = _selectedTrip;
      if (trip == null ||
          trip.health == TelemetryHealth.ended ||
          tel == null ||
          tel.health == TelemetryHealth.ended ||
          tel.recordedAt == null) {
        _stalenessTimer?.cancel();
        _stalenessTimer = null;
        return;
      }
      final ageMs = DateTime.now().toUtc().difference(tel.recordedAt!.toUtc()).inMilliseconds;
      if (ageMs > AppConstants.clientHeartbeatTimeoutMs) {
        final nextHealth = !tel.internetOnline && ageMs < AppConstants.clientGpsStaleTimeoutMs
            ? TelemetryHealth.offline
            : TelemetryHealth.interrupted;
        if (tel.health != nextHealth) {
          _liveTelemetry = BusTelemetrySnapshot(
            busId: tel.busId,
            latitude: tel.latitude,
            longitude: tel.longitude,
            speedKmh: 0.0,
            heading: tel.heading,
            accuracyMeters: tel.accuracyMeters,
            health: nextHealth,
            recordedAt: tel.recordedAt,
            queuedCount: tel.queuedCount,
            internetOnline: tel.internetOnline,
          );
          _notify();
        }
      }
    });
  }

  Future<void> _loadGeometryForRoute(
    RouteSummary route,
    TripDirection direction, {
    bool forceReload = false,
  }) async {
    final expectedSig = DirectionRouteGeometry.computeStopsSignature(route, direction);
    if (_routePolyline.isEmpty || forceReload) {
      final stopPoints = route
          .orderedStopsFor(direction)
          .map((s) => GeoPointCoord(latitude: s.latitude, longitude: s.longitude))
          .toList(growable: false);
      if (stopPoints.length >= 2) {
        _routePolyline = stopPoints;
        _notify();
      } else if (forceReload) {
        _routePolyline = const [];
        _notify();
      }
    }
    final geo = await _geometryService.fetchDirectionalGeometry(
      route: route,
      direction: direction,
    );
    if (_disposed) return;
    final activeRoute = _selectedTrip != null
        ? _selectedTripRoute
        : (_selectedTripRoute ?? _assignedRoute);
    final activeDir = _selectedTrip?.direction ?? TripDirection.homeToCollege;
    if (activeRoute != null &&
        DirectionRouteGeometry.computeStopsSignature(activeRoute, activeDir) != expectedSig) {
      return;
    }
    _routePolyline = geo.points;
    _notify();
    final hasOnTripCampusBusMissing = _campusBuses.any(
      (b) =>
          (b.status ?? '').toLowerCase() == 'on_trip' &&
          !_activeTrips.any((t) => t.busId == b.busId),
    );
    if (hasOnTripCampusBusMissing) {
      final sid = _profile?.schoolId ?? _user.schoolId ?? '';
      if (sid.isNotEmpty) {
        unawaited(_refreshActiveTripsFromBackendSilently(sid));
      }
    }
  }

  void _startWatchingCampusBuses(String schoolId) {
    final repo = _riderRepository;
    if (repo is! FirebaseRiderRepository || schoolId.isEmpty) return;
    unawaited(_campusSub?.cancel());
    unawaited(_routesSub?.cancel());
    _campusSub = repo.watchCampusOverview(schoolId).listen(
      (freshBuses) {
        if (_disposed) return;
        _applyFreshCampusData(freshBuses: freshBuses);
      },
      onError: (_) {},
    );
    _routesSub = repo.watchCampusRoutes(schoolId).listen(
      (freshRoutes) {
        if (_disposed) return;
        _applyFreshCampusData(freshRoutes: freshRoutes);
      },
      onError: (_) {},
    );
  }

  static bool _routesDiffer(RouteSummary? a, RouteSummary b) {
    if (a == null) return true;
    return DirectionRouteGeometry.computeStopsSignature(a, TripDirection.homeToCollege) !=
            DirectionRouteGeometry.computeStopsSignature(b, TripDirection.homeToCollege) ||
        a.name != b.name ||
        a.isActive != b.isActive;
  }

  static bool _timelineMatchesRoute(
    List<StopProgressItem> timeline,
    RouteSummary route,
    TripDirection direction,
  ) {
    final ordered = route.orderedStopsFor(direction);
    if (timeline.length != ordered.length) return false;
    for (var i = 0; i < timeline.length; i++) {
      final tStop = timeline[i].stop;
      final rStop = ordered[i];
      if (tStop.name.trim() != rStop.name.trim() ||
          (tStop.latitude - rStop.latitude).abs() > 1e-5 ||
          (tStop.longitude - rStop.longitude).abs() > 1e-5) {
        return false;
      }
    }
    return true;
  }

  static List<StopProgressItem> _reconcileTimelineWithRoute(
    List<StopProgressItem> existingTimeline,
    RouteSummary route,
    TripDirection direction,
  ) {
    final state = BidirectionalProgressState(
      direction: direction,
      timeline: existingTimeline,
    );
    return BidirectionalTripEngine.mergeUpdatedStops(
      state: state,
      canonicalStops: route.stops,
    ).timeline;
  }

  static RouteSummary _pickFresherRoute(RouteSummary? existing, RouteSummary candidate) {
    if (existing == null) return candidate;
    if (candidate.version > existing.version) return candidate;
    if (candidate.version < existing.version) return existing;
    if (candidate.stops.length >= existing.stops.length) return candidate;
    return existing;
  }

  static List<RouteSummary> _mergeRoutes(
    List<CampusBusOverview> buses,
    List<RouteSummary> directRoutes,
  ) {
    final byId = <String, RouteSummary>{};
    for (final bus in buses) {
      final summary = bus.routeSummary;
      if (summary != null && summary.id.isNotEmpty) {
        byId[summary.id] = _pickFresherRoute(byId[summary.id], summary);
      }
    }
    for (final route in directRoutes) {
      if (route.id.isNotEmpty && route.isActive) {
        byId[route.id] = _pickFresherRoute(byId[route.id], route);
      }
    }
    final list = byId.values.toList(growable: false)
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return list;
  }

  void _applyFreshCampusData({
    List<CampusBusOverview>? freshBuses,
    List<RouteSummary>? freshRoutes,
  }) {
    if (freshBuses != null) {
      _campusBuses = freshBuses;
    }
    if (freshRoutes != null || freshBuses != null) {
      _campusRoutes = _mergeRoutes(_campusBuses, freshRoutes ?? _campusRoutes);
    }
    final routesById = <String, RouteSummary>{
      for (final r in _campusRoutes) r.id: r,
    };
    if (_campusBuses.isNotEmpty && routesById.isNotEmpty) {
      _campusBuses = _campusBuses.map((bus) {
        final rid = bus.assignedRouteId;
        if (rid == null) return bus;
        final syncedRoute = routesById[rid];
        if (syncedRoute == null || syncedRoute.version < bus.routeVersion) {
          return bus;
        }
        return CampusBusOverview(
          busId: bus.busId,
          busNumber: bus.busNumber,
          schoolId: bus.schoolId,
          registrationNumber: bus.registrationNumber,
          status: bus.status,
          assignedRouteId: bus.assignedRouteId,
          assignedRouteName: syncedRoute.name,
          routeVersion: syncedRoute.version,
          routeGeometry: bus.routeGeometry,
          driverName: bus.driverName,
          stops: syncedRoute.stops,
        );
      }).toList(growable: false);
    }

    final assignedRouteId = _profile?.assignedRouteId;
    if (assignedRouteId != null && assignedRouteId.isNotEmpty) {
      final freshAssigned = routesById[assignedRouteId];
      if (freshAssigned != null) {
        final changed = _routesDiffer(_assignedRoute, freshAssigned);
        _assignedRoute = freshAssigned;
        if (_selectedTrip == null && _previewedBus == null && changed) {
          unawaited(_loadGeometryForRoute(freshAssigned, TripDirection.homeToCollege, forceReload: true));
        }
      }
    }
    for (final bus in _campusBuses) {
      if ((assignedRouteId != null && bus.assignedRouteId == assignedRouteId && bus.routeSummary != null) ||
          (_profile?.assignedBusId != null && bus.busId == _profile!.assignedBusId && bus.routeSummary != null)) {
        final candidate = bus.routeSummary!;
        final changed = _assignedRoute == null || candidate.version > _assignedRoute!.version;
        if (_assignedRoute == null || _routesDiffer(_assignedRoute, candidate) && candidate.version >= _assignedRoute!.version) {
          _assignedRoute = candidate;
        }
        if (_selectedTrip == null && _previewedBus == null && _assignedRoute != null && changed) {
          unawaited(_loadGeometryForRoute(_assignedRoute!, TripDirection.homeToCollege, forceReload: true));
        }
        break;
      }
    }
    if (_previewedBus != null) {
      for (final bus in _campusBuses) {
        if (bus.busId == _previewedBus!.busId) {
          _previewedBus = bus;
          final previewRoute = (bus.assignedRouteId != null ? routesById[bus.assignedRouteId] : null) ??
              bus.routeSummary;
          if (_selectedTrip == null && previewRoute != null && _routesDiffer(_selectedTripRoute, previewRoute)) {
            _selectedTripRoute = previewRoute;
            unawaited(_loadGeometryForRoute(previewRoute, TripDirection.homeToCollege, forceReload: true));
          }
          break;
        }
      }
    } else if (_selectedTrip == null && _selectedTripRoute != null) {
      final freshPreview = routesById[_selectedTripRoute!.id];
      if (freshPreview != null && _routesDiffer(_selectedTripRoute, freshPreview)) {
        _selectedTripRoute = freshPreview;
        unawaited(_loadGeometryForRoute(freshPreview, TripDirection.homeToCollege, forceReload: true));
      }
    }
    if (_selectedTrip != null) {
      final freshActiveRoute = routesById[_selectedTrip!.routeId];
      if (freshActiveRoute != null && _routesDiffer(_selectedTripRoute, freshActiveRoute)) {
        _selectedTripRoute = freshActiveRoute;
        if (_streamedTimeline.isNotEmpty) {
          _streamedTimeline = _reconcileTimelineWithRoute(
            _streamedTimeline,
            freshActiveRoute,
            _selectedTrip!.direction,
          );
        }
        unawaited(_loadGeometryForRoute(freshActiveRoute, _selectedTrip!.direction, forceReload: true));
      }
    }
    _notify();
    final hasOnTripCampusBusMissing = _campusBuses.any(
      (b) =>
          (b.status ?? '').toLowerCase() == 'on_trip' &&
          !_activeTrips.any((t) => t.busId == b.busId),
    );
    if (hasOnTripCampusBusMissing) {
      final sid = _profile?.schoolId ?? _user.schoolId ?? '';
      if (sid.isNotEmpty) {
        unawaited(_refreshActiveTripsFromBackendSilently(sid));
      }
    }
  }

  Future<void> _refreshCampusFromBackendSilently(String schoolId) async {
    final repo = _riderRepository;
    if (repo is! FirebaseRiderRepository || schoolId.isEmpty) return;
    try {
      final directory = await repo.refreshCampusDirectoryFromBackend(schoolId);
      if (_disposed || directory == null) return;
      _applyFreshCampusData(freshBuses: directory.buses, freshRoutes: directory.routes);
    } catch (_) {}
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _stalenessTimer?.cancel();
    _stalenessTimer = null;
    unawaited(_tripsSub?.cancel());
    unawaited(_timelineSub?.cancel());
    unawaited(_telemetrySub?.cancel());
    unawaited(_notificationsSub?.cancel());
    unawaited(_campusSub?.cancel());
    unawaited(_routesSub?.cancel());
    super.dispose();
  }
}
