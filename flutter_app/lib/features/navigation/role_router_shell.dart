import 'package:material_ui/material_ui.dart';
import '../../core/models/domain_models.dart';
import '../../core/services/location_capture_service.dart';
import '../../core/services/service_contracts.dart';
import '../../core/theme/yb_colors.dart';
import '../../core/theme/yb_spacing.dart';
import '../../core/widgets/yb_widgets.dart';
import '../auth/auth_controller.dart';
import '../operator/operator_shell.dart';
import '../rider/rider_shell.dart';

/// Trusted role-based router enforcing strict isolation between
/// Admin Web/Desktop, Operator (Coordinator/Driver), and Rider (Student/Staff).
class RoleRouterShell extends StatelessWidget {
  const RoleRouterShell({
    super.key,
    required this.user,
    required this.authController,
    this.operatorRepository,
    this.tripRepository,
    this.backgroundGpsBridge,
    this.locationCaptureService,
    this.riderRepository,
    this.telemetryRepository,
    this.notificationRepository,
  });

  final AppUser user;
  final AuthController authController;
  final OperatorRepository? operatorRepository;
  final TripRepository? tripRepository;
  final BackgroundGpsBridge? backgroundGpsBridge;
  final LocationCaptureService? locationCaptureService;
  final RiderRepository? riderRepository;
  final TelemetryRepository? telemetryRepository;
  final NotificationRepository? notificationRepository;

  @override
  Widget build(BuildContext context) {
    switch (user.role) {
      case UserRole.busCoordinator:
      case UserRole.driver:
        return OperatorShell(
          user: user,
          authController: authController,
          operatorRepository: operatorRepository,
          tripRepository: tripRepository,
          backgroundGpsBridge: backgroundGpsBridge,
          locationCaptureService: locationCaptureService,
        );
      case UserRole.student:
      case UserRole.staff:
        return RiderShell(
          user: user,
          authController: authController,
          riderRepository: riderRepository,
          tripRepository: tripRepository,
          telemetryRepository: telemetryRepository,
          notificationRepository: notificationRepository,
        );
      case UserRole.admin:
        return _AdminPortalRequiredView(authController: authController);
    }
  }
}

class _AdminPortalRequiredView extends StatelessWidget {
  const _AdminPortalRequiredView({required this.authController});

  final AuthController authController;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: YbColors.surfaceWarm,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: YbSpacing.screenPadding,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: YbCard(
                padding: const EdgeInsets.all(YbSpacing.xxl),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 60,
                      height: 60,
                      decoration: BoxDecoration(
                        color: YbColors.brand100,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: const Icon(
                        Icons.admin_panel_settings_outlined,
                        size: 30,
                        color: YbColors.inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Admin Portal Required',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'This mobile app is for Bus Coordinators, Drivers, Students, and Staff only. Please use the SKH Transit Admin Portal.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13.5, color: YbColors.inkMuted),
                    ),
                    const SizedBox(height: 20),
                    YbPrimaryButton(
                      label: 'Return to Login',
                      icon: Icons.logout_rounded,
                      onPressed: () => authController.signOut(),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
