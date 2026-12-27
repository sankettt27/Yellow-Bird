import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/domain_models.dart';
import '../../core/services/firebase_notification_repository.dart';
import '../../core/services/firebase_rider_repository.dart';
import '../../core/services/firebase_telemetry_repository.dart';
import '../../core/services/firebase_trip_repository.dart';
import '../../core/services/service_contracts.dart';
import '../../core/theme/yb_colors.dart';
import '../../core/widgets/yb_widgets.dart';
import '../auth/auth_controller.dart';
import '../profile/profile_screen.dart';
import 'rider_alerts_tab.dart';
import 'rider_controller.dart';
import 'rider_home_tab.dart';
import 'view_trip_screen.dart';

/// Shared navigation shell for `STUDENT` and `STAFF` (§11, §13).
/// Both roles reuse the exact same active bus listing, search, View Trip map,
/// stop timeline, alerts, and manual stop selection, differing only by trusted role metadata.
class RiderShell extends StatefulWidget {
  const RiderShell({
    super.key,
    required this.user,
    required this.authController,
    this.riderRepository,
    this.tripRepository,
    this.telemetryRepository,
    this.notificationRepository,
    this.mapTileProvider,
  });

  final AppUser user;
  final AuthController authController;
  final RiderRepository? riderRepository;
  final TripRepository? tripRepository;
  final TelemetryRepository? telemetryRepository;
  final NotificationRepository? notificationRepository;
  final TileProvider? mapTileProvider;

  @override
  State<RiderShell> createState() => _RiderShellState();
}

class _RiderShellState extends State<RiderShell> {
  int _tabIndex = 0;
  late final RiderController _riderController;

  static const _destinations = [
    YbNavDestination(label: 'Home', icon: Icons.home_outlined),
    YbNavDestination(label: 'Tracking', icon: Icons.map_outlined),
    YbNavDestination(label: 'Alerts', icon: Icons.notifications_outlined),
    YbNavDestination(label: 'Profile', icon: Icons.person_outline_rounded),
  ];

  @override
  void initState() {
    super.initState();
    final hasFirebase = Firebase.apps.isNotEmpty;
    final riderRepo = widget.riderRepository ?? (hasFirebase ? FirebaseRiderRepository() : null);
    final tripRepo = widget.tripRepository ?? (hasFirebase ? FirebaseTripRepository() : null);
    final telemetryRepo =
        widget.telemetryRepository ?? (hasFirebase ? FirebaseTelemetryRepository() : null);
    final notifRepo =
        widget.notificationRepository ?? (hasFirebase ? FirebaseNotificationRepository() : null);

    _riderController = RiderController(
      user: widget.user,
      riderRepository: riderRepo,
      tripRepository: tripRepo,
      telemetryRepository: telemetryRepo,
      notificationRepository: notifRepo,
    );
    void _ = _riderController.initialize();
  }

  @override
  void didUpdateWidget(covariant RiderShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.user != widget.user) {
      _riderController.syncUser(widget.user);
    }
  }

  @override
  void dispose() {
    _riderController.dispose();
    super.dispose();
  }

  void _openTrip(ActiveTripSummary trip) {
    setState(() => _tabIndex = 1);
    void _ = _riderController.selectTrip(trip);
  }

  void _previewAssignedRoute() {
    setState(() => _tabIndex = 1);
    void _ = _riderController.previewAssignedRouteBeforeTrip();
  }

  void _openCampusBus(CampusBusOverview bus) {
    setState(() => _tabIndex = 1);
    void _ = _riderController.previewCampusBusRoute(bus);
  }

  void _openCampusRoute(RouteSummary route) {
    setState(() => _tabIndex = 1);
    void _ = _riderController.previewRoute(route);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _riderController,
      builder: (context, _) {
        final user = _riderController.user;
        final workspaceTitle =
            user.role == UserRole.staff ? 'Staff workspace' : 'Student workspace';

        return Scaffold(
          backgroundColor: YbColors.studioSurface,
          appBar: YbAppBar(
            workspaceTitle: workspaceTitle,
            user: user,
            onProfileTap: () => setState(() => _tabIndex = 3),
          ),
          body: SafeArea(
            child: switch (_tabIndex) {
              0 => RiderHomeTab(
                  controller: _riderController,
                  onSelectTrip: _openTrip,
                  onPreviewAssignedRoute: _previewAssignedRoute,
                  onSelectCampusBus: _openCampusBus,
                  onSelectRoute: _openCampusRoute,
                ),
              1 => ViewTripView(
                  controller: _riderController,
                  tileProvider: widget.mapTileProvider,
                ),
              2 => RiderAlertsTab(
                  controller: _riderController,
                  onOpenTripById: (tripId) {
                    if (_riderController.openTripById(tripId)) {
                      setState(() => _tabIndex = 1);
                    }
                  },
                ),
              _ => ProfileScreen(user: user, authController: widget.authController),
            },
          ),
          bottomNavigationBar: YbBottomNavBar(
            destinations: [
              _destinations[0],
              _destinations[1],
              YbNavDestination(
                label: _destinations[2].label,
                icon: _destinations[2].icon,
                badgeCount: _riderController.unreadNotificationCount,
              ),
              _destinations[3],
            ],
            currentIndex: _tabIndex,
            onSelect: (index) => setState(() => _tabIndex = index),
          ),
        );
      },
    );
  }
}
