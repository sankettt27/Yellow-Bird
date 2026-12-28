/// Five trusted YellowBird application roles resolved server-side after authentication.
enum UserRole {
  admin('admin', 'Administrator'),
  busCoordinator('bus_coordinator', 'Bus Coordinator'),
  driver('driver', 'Driver'),
  student('student', 'Student'),
  staff('staff', 'Staff');

  const UserRole(this.wireValue, this.displayLabel);

  final String wireValue;
  final String displayLabel;

  bool get isOperator => this == UserRole.driver || this == UserRole.busCoordinator;
  bool get isRider => this == UserRole.student || this == UserRole.staff;
  bool get isMobileSupported => isOperator || isRider;

  /// Resolves backend/Firestore role strings into trusted [UserRole].
  /// Legacy `super_admin` and `school_admin` map to [UserRole.admin].
  static UserRole? fromWire(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'super_admin':
      case 'school_admin':
      case 'admin':
        return UserRole.admin;
      case 'bus_coordinator':
        return UserRole.busCoordinator;
      case 'driver':
        return UserRole.driver;
      case 'student':
      case 'parent':
        return UserRole.student;
      case 'staff':
        return UserRole.staff;
      default:
        return null;
    }
  }
}

/// Direction of travel for bidirectional routes. Canonical route stops are stored once
/// in ascending `HOME_TO_COLLEGE` sequence and traversed in reverse for `COLLEGE_TO_HOME`.
enum TripDirection {
  homeToCollege('HOME_TO_COLLEGE', 'Home to College'),
  collegeToHome('COLLEGE_TO_HOME', 'College to Home');

  const TripDirection(this.wireValue, this.label);

  final String wireValue;
  final String label;

  static TripDirection fromWire(String? raw) {
    switch (raw?.trim().toUpperCase()) {
      case 'COLLEGE_TO_HOME':
      case 'DROP':
      case 'EVENING':
        return TripDirection.collegeToHome;
      case 'HOME_TO_COLLEGE':
      case 'PICKUP':
      case 'MORNING':
      default:
        return TripDirection.homeToCollege;
    }
  }

  /// Human-readable directional summary formatted as `Start -> End`.
  String get shortArrowLabel =>
      this == TripDirection.homeToCollege ? 'Home -> College' : 'College -> Home';
}

/// Authoritative per-stop progress states shown in the View Trip timeline.
enum StopStatus {
  upcoming('UPCOMING', 'Upcoming'),
  arriving('ARRIVING', 'Arriving'),
  atStop('AT_STOP', 'At Stop'),
  covered('COVERED', 'Covered'),
  missed('MISSED', 'Missed'),
  destination('DESTINATION', 'College');

  const StopStatus(this.wireValue, this.label);

  final String wireValue;
  final String label;
}

/// Live GPS / connection health computed from heartbeat and fix timestamps.
enum TelemetryHealth {
  live('Live'),
  gpsLost('GPS Lost'),
  offline('Offline'),
  interrupted('Interrupted'),
  ended('Ended');

  const TelemetryHealth(this.label);

  final String label;
}

class AppUser {
  const AppUser({
    required this.id,
    required this.email,
    required this.fullName,
    required this.role,
    this.schoolId,
    this.phone,
    this.isActive = true,
  });

  final String id;
  final String email;
  final String fullName;
  final UserRole role;
  final String? schoolId;
  final String? phone;
  final bool isActive;

  String get initials {
    final parts = fullName.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) return 'YB';
    if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
    return '${parts.first[0]}${parts[1][0]}'.toUpperCase();
  }
}

class BusInfo {
  const BusInfo({
    required this.id,
    required this.busNumber,
    this.schoolId,
    this.registrationNumber,
    this.model,
    this.assignedRouteId,
    this.routeName,
    this.capacity,
    this.status,
  });

  final String id;
  final String busNumber;
  final String? schoolId;
  final String? registrationNumber;
  final String? model;
  final String? assignedRouteId;
  final String? routeName;
  final int? capacity;
  final String? status;
}

class BusStopItem {
  const BusStopItem({
    required this.stopId,
    required this.name,
    required this.latitude,
    required this.longitude,
    required this.sequenceOrder,
    this.landmark,
  });

  final String stopId;
  final String name;
  final double latitude;
  final double longitude;
  final int sequenceOrder;
  final String? landmark;
}

class StopProgressItem {
  const StopProgressItem({
    required this.stop,
    required this.travelSequence,
    required this.status,
    this.actualArrivalAt,
    this.actualDepartureAt,
    this.isAssignedStop = false,
  });

  final BusStopItem stop;
  final int travelSequence;
  final StopStatus status;
  final DateTime? actualArrivalAt;
  final DateTime? actualDepartureAt;
  final bool isAssignedStop;

  StopProgressItem copyWith({
    BusStopItem? stop,
    int? travelSequence,
    StopStatus? status,
    DateTime? actualArrivalAt,
    DateTime? actualDepartureAt,
    bool? isAssignedStop,
  }) {
    return StopProgressItem(
      stop: stop ?? this.stop,
      travelSequence: travelSequence ?? this.travelSequence,
      status: status ?? this.status,
      actualArrivalAt: actualArrivalAt ?? this.actualArrivalAt,
      actualDepartureAt: actualDepartureAt ?? this.actualDepartureAt,
      isAssignedStop: isAssignedStop ?? this.isAssignedStop,
    );
  }
}

class RouteSummary {
  const RouteSummary({
    required this.id,
    required this.name,
    required this.version,
    required this.stops,
    this.routeNumber,
    this.isActive = true,
  });

  final String id;
  final String name;
  final int version;
  final List<BusStopItem> stops;
  final String? routeNumber;
  final bool isActive;

  /// Returns an ordered view of canonical stops for [direction] without
  /// mutating the underlying [stops] list (§10).
  List<BusStopItem> orderedStopsFor(TripDirection direction) {
    final sorted = [...stops]..sort((a, b) => a.sequenceOrder.compareTo(b.sequenceOrder));
    if (direction == TripDirection.collegeToHome) {
      return sorted.reversed.toList(growable: false);
    }
    return List.unmodifiable(sorted);
  }

  String endpointSummary(TripDirection direction) {
    final ordered = orderedStopsFor(direction);
    if (ordered.isEmpty) return name;
    if (ordered.length == 1) return ordered.first.name;
    return '${ordered.first.name} -> ${ordered.last.name}';
  }
}

class ActiveTripSummary {
  const ActiveTripSummary({
    required this.tripId,
    required this.busId,
    required this.busNumber,
    required this.routeId,
    required this.routeName,
    required this.direction,
    required this.health,
    this.routeVersion = 1,
    this.schoolId,
    this.driverId,
    this.driverUserId,
    this.encodedPolyline,
    this.startedAt,
    this.pingsCount = 0,
    this.currentStopName,
    this.upcomingStopName,
    this.driverName,
    this.lastFixAt,
    this.speedKmh = 0.0,
    this.initialLatitude,
    this.initialLongitude,
  });

  final String tripId;
  final String busId;
  final String busNumber;
  final String routeId;
  final String routeName;
  final TripDirection direction;
  final TelemetryHealth health;
  final int routeVersion;
  final String? schoolId;
  final String? driverId;
  final String? driverUserId;
  final String? encodedPolyline;
  final DateTime? startedAt;
  final int pingsCount;
  final String? currentStopName;
  final String? upcomingStopName;
  final String? driverName;
  final DateTime? lastFixAt;
  final double speedKmh;
  final double? initialLatitude;
  final double? initialLongitude;

  bool isOwnedByDriver({required String userId, String? profileDriverId}) {
    if (driverUserId != null && driverUserId!.isNotEmpty) {
      return driverUserId == userId;
    }
    if (driverId != null &&
        driverId!.isNotEmpty &&
        profileDriverId != null &&
        profileDriverId.isNotEmpty) {
      return driverId == profileDriverId;
    }
    return false;
  }

  bool get hasInitialLocation =>
      initialLatitude != null &&
      initialLongitude != null &&
      !(initialLatitude == 0.0 && initialLongitude == 0.0);

  ActiveTripSummary copyWith({
    TelemetryHealth? health,
    String? currentStopName,
    String? upcomingStopName,
    bool clearUpcomingStop = false,
    double? speedKmh,
    DateTime? lastFixAt,
  }) {
    return ActiveTripSummary(
      tripId: tripId,
      busId: busId,
      busNumber: busNumber,
      routeId: routeId,
      routeName: routeName,
      direction: direction,
      health: health ?? this.health,
      routeVersion: routeVersion,
      schoolId: schoolId,
      driverId: driverId,
      driverUserId: driverUserId,
      encodedPolyline: encodedPolyline,
      startedAt: startedAt,
      pingsCount: pingsCount,
      currentStopName: currentStopName ?? this.currentStopName,
      upcomingStopName: clearUpcomingStop ? null : (upcomingStopName ?? this.upcomingStopName),
      driverName: driverName,
      lastFixAt: lastFixAt ?? this.lastFixAt,
      speedKmh: speedKmh ?? this.speedKmh,
      initialLatitude: initialLatitude,
      initialLongitude: initialLongitude,
    );
  }
}

class GeoPointCoord {
  const GeoPointCoord({
    required this.latitude,
    required this.longitude,
  });

  final double latitude;
  final double longitude;
}

class DirectionRouteGeometry {
  const DirectionRouteGeometry({
    required this.routeId,
    required this.routeVersion,
    required this.direction,
    required this.points,
    this.encodedPolyline,
    this.totalDistanceKm = 0.0,
    this.totalDurationMinutes = 0.0,
    this.isRoadGeometry = false,
    this.stopsSignature = '',
  });

  final String routeId;
  final int routeVersion;
  final TripDirection direction;
  final List<GeoPointCoord> points;
  final String? encodedPolyline;
  final double totalDistanceKm;
  final double totalDurationMinutes;
  final bool isRoadGeometry;
  final String stopsSignature;

  static String computeStopsSignature(RouteSummary route, TripDirection direction) {
    final ordered = route.orderedStopsFor(direction);
    final buffer = StringBuffer('${route.id}:${route.version}:${direction.wireValue}:${ordered.length}:');
    for (final s in ordered) {
      buffer.write(
        '${s.stopId}|${s.name.trim()}|${s.latitude.toStringAsFixed(5)},${s.longitude.toStringAsFixed(5)};',
      );
    }
    return buffer.toString();
  }
}

class BusTelemetrySnapshot {
  const BusTelemetrySnapshot({
    required this.busId,
    required this.latitude,
    required this.longitude,
    required this.speedKmh,
    required this.heading,
    required this.accuracyMeters,
    required this.health,
    this.recordedAt,
    this.queuedCount = 0,
    this.internetOnline = true,
  });

  final String busId;
  final double latitude;
  final double longitude;
  final double speedKmh;
  final double heading;
  final double accuracyMeters;
  final TelemetryHealth health;
  final DateTime? recordedAt;
  final int queuedCount;
  final bool internetOnline;

  bool get hasValidCoordinates => !(latitude == 0.0 && longitude == 0.0);

  bool isStaleAt(DateTime nowUtc, {int staleTimeoutMs = 120000}) {
    if (recordedAt == null) return true;
    return nowUtc.difference(recordedAt!.toUtc()).inMilliseconds > staleTimeoutMs;
  }
}

class RouteDraftStop {
  const RouteDraftStop({
    required this.localId,
    required this.name,
    required this.latitude,
    required this.longitude,
    this.stopId,
    this.suggestedLandmark,
  });

  final String localId;
  final String name;
  final double latitude;
  final double longitude;
  final String? stopId;
  final String? suggestedLandmark;
}

class OperatorProfileInfo {
  const OperatorProfileInfo({
    required this.id,
    required this.userId,
    this.assignedBusId,
    this.licenseNumber,
    this.status = 'available',
    this.emergencyContact,
  });

  final String id;
  final String userId;
  final String? assignedBusId;
  final String? licenseNumber;
  final String status;
  final String? emergencyContact;
}

class PassengerManifestItem {
  const PassengerManifestItem({
    required this.studentId,
    required this.studentName,
    this.className,
    this.section,
    this.rollNumber,
    this.pickupStopName,
    this.dropStopName,
    this.parentUserId,
    this.parentName,
    this.parentPhone,
    this.parentEmail,
  });

  final String studentId;
  final String studentName;
  final String? className;
  final String? section;
  final String? rollNumber;
  final String? pickupStopName;
  final String? dropStopName;
  final String? parentUserId;
  final String? parentName;
  final String? parentPhone;
  final String? parentEmail;

  String? get classBadge {
    if (className == null || className!.trim().isEmpty) return null;
    final cleanSection = section?.trim();
    return cleanSection != null && cleanSection.isNotEmpty
        ? 'Class ${className!.trim()}-$cleanSection'
        : 'Class ${className!.trim()}';
  }
}

class OperatorWorkspace {
  const OperatorWorkspace({
    required this.profile,
    this.assignedBus,
    this.authorizedBuses = const [],
    this.authorizedRoutes = const [],
    this.passengers = const [],
    this.parentUserIds = const [],
  });

  final OperatorProfileInfo profile;
  final BusInfo? assignedBus;
  final List<BusInfo> authorizedBuses;
  final List<RouteSummary> authorizedRoutes;
  final List<PassengerManifestItem> passengers;
  final List<String> parentUserIds;
}

class RiderProfile {
  const RiderProfile({
    required this.userId,
    required this.role,
    required this.fullName,
    this.schoolId,
    this.assignedBusId,
    this.assignedBusNumber,
    this.assignedRouteId,
    this.assignedRouteName,
    this.pickupStopId,
    this.pickupStopName,
    this.dropStopId,
    this.dropStopName,
    this.departmentOrClass,
    this.schoolName,
    this.schoolLatitude,
    this.schoolLongitude,
  });

  final String userId;
  final UserRole role;
  final String fullName;
  final String? schoolId;
  final String? assignedBusId;
  final String? assignedBusNumber;
  final String? assignedRouteId;
  final String? assignedRouteName;
  final String? pickupStopId;
  final String? pickupStopName;
  final String? dropStopId;
  final String? dropStopName;
  final String? departmentOrClass;
  final String? schoolName;
  final double? schoolLatitude;
  final double? schoolLongitude;

  RiderProfile withSchoolLocation({
    String? schoolName,
    double? schoolLatitude,
    double? schoolLongitude,
  }) {
    return RiderProfile(
      userId: userId,
      role: role,
      fullName: fullName,
      schoolId: schoolId,
      assignedBusId: assignedBusId,
      assignedBusNumber: assignedBusNumber,
      assignedRouteId: assignedRouteId,
      assignedRouteName: assignedRouteName,
      pickupStopId: pickupStopId,
      pickupStopName: pickupStopName,
      dropStopId: dropStopId,
      dropStopName: dropStopName,
      departmentOrClass: departmentOrClass,
      schoolName: schoolName ?? this.schoolName,
      schoolLatitude: schoolLatitude ?? this.schoolLatitude,
      schoolLongitude: schoolLongitude ?? this.schoolLongitude,
    );
  }

  String? stopIdForDirection(TripDirection direction) {
    if (direction == TripDirection.collegeToHome) {
      return dropStopId ?? pickupStopId;
    }
    return pickupStopId;
  }

  String? stopNameForDirection(TripDirection direction) {
    if (direction == TripDirection.collegeToHome) {
      return dropStopName ?? pickupStopName;
    }
    return pickupStopName;
  }
}

class PreTripLocationFix {
  const PreTripLocationFix({
    required this.latitude,
    required this.longitude,
    required this.accuracyMeters,
    required this.capturedAt,
    this.speedKmh = 0.0,
    this.heading = 0.0,
  });

  final double latitude;
  final double longitude;
  final double accuracyMeters;
  final DateTime capturedAt;
  final double speedKmh;
  final double heading;

  bool get hasValidCoordinates => !(latitude == 0.0 && longitude == 0.0);
}

class TrackingPermissionsStatus {
  const TrackingPermissionsStatus({
    this.fineLocation = false,
    this.coarseLocation = false,
    this.backgroundLocation = false,
    this.notifications = false,
    this.batteryOptimizationIgnored = false,
    this.locationServicesEnabled = true,
    this.gpsProviderEnabled = true,
    this.sdkInt = 0,
  });

  final bool fineLocation;
  final bool coarseLocation;
  final bool backgroundLocation;
  final bool notifications;
  final bool batteryOptimizationIgnored;
  final bool locationServicesEnabled;
  final bool gpsProviderEnabled;
  final int sdkInt;

  bool get hasAnyLocation => fineLocation || coarseLocation;
  bool get isApproximateOnly => !fineLocation && coarseLocation;
  bool get isLocationReadyForTrip => hasAnyLocation && locationServicesEnabled;
  bool get needsBackgroundSetup =>
      !fineLocation || !backgroundLocation || !batteryOptimizationIgnored || !locationServicesEnabled;
}

class NativeTrackingServiceStatus {
  const NativeTrackingServiceStatus({
    this.isRunning = false,
    this.isTracking = false,
    this.interruptedWasActive = false,
    this.busId = '',
    this.tripId = '',
    this.queuedCount = 0,
    this.gpsStatus = 'idle',
    this.internetOnline = true,
    this.locationEnabled = true,
    this.latitude = 0.0,
    this.longitude = 0.0,
    this.speedKmh = 0.0,
    this.accuracyMeters = 0.0,
    this.heading = 0.0,
    this.lastGpsAtMs = 0,
    this.lastHeartbeatAtMs = 0,
  });

  final bool isRunning;
  final bool isTracking;
  final bool interruptedWasActive;
  final String busId;
  final String tripId;
  final int queuedCount;
  final String gpsStatus;
  final bool internetOnline;
  final bool locationEnabled;
  final double latitude;
  final double longitude;
  final double speedKmh;
  final double accuracyMeters;
  final double heading;
  final int lastGpsAtMs;
  final int lastHeartbeatAtMs;

  bool get hasValidCoordinates => !(latitude == 0.0 && longitude == 0.0);
  bool get isGpsDisabled => !locationEnabled || gpsStatus == 'gps_disabled';
  bool get isPermissionDenied => gpsStatus == 'permission_denied';
}

class RiderNotificationItem {
  const RiderNotificationItem({
    required this.id,
    required this.userId,
    required this.title,
    required this.message,
    required this.type,
    required this.createdAt,
    this.isRead = false,
    this.tripId,
    this.busId,
  });

  final String id;
  final String userId;
  final String title;
  final String message;
  final String type;
  final DateTime createdAt;
  final bool isRead;
  final String? tripId;
  final String? busId;
}

class CampusBusOverview {
  const CampusBusOverview({
    required this.busId,
    required this.busNumber,
    this.schoolId,
    this.registrationNumber,
    this.status,
    this.assignedRouteId,
    this.assignedRouteName,
    this.routeVersion = 1,
    this.routeGeometry,
    this.driverName,
    this.stops = const [],
  });

  final String busId;
  final String busNumber;
  final String? schoolId;
  final String? registrationNumber;
  final String? status;
  final String? assignedRouteId;
  final String? assignedRouteName;
  final int routeVersion;
  final String? routeGeometry;
  final String? driverName;
  final List<BusStopItem> stops;

  bool get isVehicleActive {
    final s = status?.trim().toLowerCase();
    return s == null || s.isEmpty || s == 'active' || s == 'on_trip';
  }

  RouteSummary? get routeSummary => (assignedRouteId != null && assignedRouteId!.isNotEmpty)
      ? RouteSummary(
          id: assignedRouteId!,
          name: (assignedRouteName != null && assignedRouteName!.trim().isNotEmpty)
              ? assignedRouteName!
              : 'Assigned Route',
          version: routeVersion,
          stops: stops,
        )
      : null;
}
