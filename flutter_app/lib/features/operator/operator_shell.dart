import 'package:firebase_core/firebase_core.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/models/domain_models.dart';
import '../../core/services/firebase_operator_repository.dart';
import '../../core/services/firebase_trip_repository.dart';
import '../../core/services/location_capture_service.dart';
import '../../core/services/native_background_gps_bridge.dart';
import '../../core/services/service_contracts.dart';
import '../../core/theme/yb_colors.dart';
import '../../core/widgets/yb_widgets.dart';
import '../auth/auth_controller.dart';
import '../coordinator/live_route_builder_screen.dart';
import '../coordinator/route_builder_controller.dart';
import '../profile/profile_screen.dart';
import 'operator_bus_tab.dart';
import 'operator_controller.dart';
import 'operator_passengers_tab.dart';

/// Shared navigation shell for `BUS_COORDINATOR` and `DRIVER` (§6, §9).
/// Reuses identical tabs (`Bus`, `Passengers`, `Profile`), workspace loading,
/// and passenger manifest, while gating `Coordinator Tools` strictly to
/// `UserRole.busCoordinator` and daily trip execution strictly to `UserRole.driver`.
class OperatorShell extends StatefulWidget {
  const OperatorShell({
    super.key,
    required this.user,
    required this.authController,
    this.operatorRepository,
    this.tripRepository,
    this.backgroundGpsBridge,
    this.locationCaptureService,
    this.onOpenRouteBuilder,
  });

  final AppUser user;
  final AuthController authController;
  final OperatorRepository? operatorRepository;
  final TripRepository? tripRepository;
  final BackgroundGpsBridge? backgroundGpsBridge;
  final LocationCaptureService? locationCaptureService;
  final void Function(AppUser user, BusInfo bus)? onOpenRouteBuilder;

  @override
  State<OperatorShell> createState() => _OperatorShellState();
}

class _OperatorShellState extends State<OperatorShell> with WidgetsBindingObserver {
  int _tabIndex = 0;
  late final OperatorController _operatorController;
  OperatorRepository? _resolvedOpRepo;

  static const _destinations = [
    YbNavDestination(label: 'Bus', icon: Icons.directions_bus_outlined),
    YbNavDestination(label: 'Passengers', icon: Icons.groups_outlined),
    YbNavDestination(label: 'Profile', icon: Icons.person_outline_rounded),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final hasFirebase = Firebase.apps.isNotEmpty;
    _resolvedOpRepo =
        widget.operatorRepository ?? (hasFirebase ? FirebaseOperatorRepository() : null);
    final trRepo = widget.tripRepository ?? (hasFirebase ? FirebaseTripRepository() : null);
    final bgBridge =
        widget.backgroundGpsBridge ?? (hasFirebase ? MethodChannelBackgroundGpsBridge() : null);

    _operatorController = OperatorController(
      user: widget.user,
      operatorRepository: _resolvedOpRepo,
      tripRepository: trRepo,
      backgroundGpsBridge: bgBridge,
    );
    void _ = _operatorController.loadWorkspace();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      void _ = _operatorController.refreshTrackingReadiness();
    }
  }

  void _openLiveRouteBuilder(AppUser user, BusInfo bus) {
    if (user.role != UserRole.busCoordinator) return;
    if (widget.onOpenRouteBuilder != null) {
      widget.onOpenRouteBuilder!(user, bus);
      return;
    }
    final opRepo = _resolvedOpRepo;
    if (opRepo == null) return;
    final locationService =
        widget.locationCaptureService ?? const MethodChannelLocationCaptureService();
    final builderController = RouteBuilderController(
      coordinator: user,
      bus: bus,
      operatorRepository: opRepo,
      locationService: locationService,
      initialApprovedRoutes: _operatorController.authorizedRoutes,
      onApprovedRouteUpdated: (updated) {
        _operatorController.applyUpdatedRoute(updated);
      },
    );

    Navigator.of(context)
        .push<void>(
          MaterialPageRoute(
            fullscreenDialog: true,
            builder: (_) => LiveRouteBuilderScreen(controller: builderController),
          ),
        )
        .whenComplete(builderController.dispose);
  }

  @override
  void didUpdateWidget(covariant OperatorShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.user != widget.user) {
      _operatorController.syncUser(widget.user);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _operatorController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _operatorController,
      builder: (context, _) {
        final user = _operatorController.user;
        return Scaffold(
          backgroundColor: YbColors.studioSurface,
          appBar: YbAppBar(
            workspaceTitle: 'Operator workspace',
            user: user,
            onProfileTap: () => setState(() => _tabIndex = 2),
          ),
          body: SafeArea(
            child: switch (_tabIndex) {
              0 => OperatorBusTab(
                  controller: _operatorController,
                  onOpenRouteBuilder: _openLiveRouteBuilder,
                ),
              1 => OperatorPassengersTab(controller: _operatorController),
              _ => ProfileScreen(user: user, authController: widget.authController),
            },
          ),
          bottomNavigationBar: YbBottomNavBar(
            destinations: _destinations,
            currentIndex: _tabIndex,
            onSelect: (index) => setState(() => _tabIndex = index),
          ),
        );
      },
    );
  }
}
