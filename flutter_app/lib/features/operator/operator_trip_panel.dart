import 'dart:async';

import 'package:material_ui/material_ui.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme/yb_colors.dart';
import '../../core/widgets/yb_widgets.dart';
import 'operator_controller.dart';

enum _SetupPickerMode { summary, pickBus, pickRoute }

/// Driver daily trip setup, searchable bus/route pickers, pre-trip confirmation,
/// active duty timer, and End Trip workflow. Never rendered for `BUS_COORDINATOR`.
class OperatorTripPanel extends StatelessWidget {
  const OperatorTripPanel({
    super.key,
    required this.controller,
    this.onBackToDesk,
    this.onOpenVehicle,
    this.onOpenTimeline,
    this.onOpenGpsSettings,
  });

  final OperatorController controller;
  final VoidCallback? onBackToDesk;
  final VoidCallback? onOpenVehicle;
  final VoidCallback? onOpenTimeline;
  final VoidCallback? onOpenGpsSettings;

  @override
  Widget build(BuildContext context) {
    final activeTrip = controller.activeTrip;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (controller.interruptedTripDetected) ...[
          YbTrackingStatusBanner(
            title: 'Tracking Was Interrupted',
            message:
                'SKH Transit was closed while active. Reopening resumed background tracking.',
            isWarning: true,
            icon: Icons.warning_amber_rounded,
            actionLabel: 'Dismiss',
            onAction: controller.dismissInterruptedNotice,
          ),
          const SizedBox(height: 12),
        ],
        if (activeTrip != null)
          _ActiveTripView(
            controller: controller,
            trip: activeTrip,
            onOpenVehicle: onOpenVehicle,
            onOpenTimeline: onOpenTimeline,
            onOpenGpsSettings: onOpenGpsSettings,
          )
        else
          _PreTripSetupView(
            controller: controller,
            onBackToDesk: onBackToDesk,
          ),
      ],
    );
  }
}

class _PreTripSetupView extends StatefulWidget {
  const _PreTripSetupView({
    required this.controller,
    this.onBackToDesk,
  });

  final OperatorController controller;
  final VoidCallback? onBackToDesk;

  @override
  State<_PreTripSetupView> createState() => _PreTripSetupViewState();
}

class _PreTripSetupViewState extends State<_PreTripSetupView> {
  final TextEditingController _busSearchController = TextEditingController();
  final TextEditingController _routeSearchController = TextEditingController();
  _SetupPickerMode _mode = _SetupPickerMode.summary;

  OperatorController get controller => widget.controller;

  @override
  void dispose() {
    _busSearchController.dispose();
    _routeSearchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_mode == _SetupPickerMode.pickBus) {
      return _buildBusPicker(context);
    }
    if (_mode == _SetupPickerMode.pickRoute) {
      return _buildRoutePicker(context);
    }
    return _buildSummarySetup(context);
  }

  Widget _buildSummarySetup(BuildContext context) {
    final selectedBus = controller.selectedBus;
    final selectedRoute = controller.selectedRoute;
    final direction = controller.selectedDirection;
    final validationError = controller.preTripValidationError;
    final isLocationOff = controller.isDeviceLocationOff;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.onBackToDesk != null)
          _PanelBackLink(label: 'Bus', onTap: widget.onBackToDesk!),
        const SizedBox(height: 6),
        Row(
          children: [
            const Expanded(
              child: Text(
                'Trip setup',
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.8,
                  color: YbColors.studioInk,
                ),
              ),
            ),
            if (controller.isSyncingAssignment)
              const YbStatusPill(label: 'Syncing...', tone: YbBadgeTone.info),
          ],
        ),
        const SizedBox(height: 10),
        if (isLocationOff) ...[
          YbTrackingStatusBanner(
            message: 'Device location is off. Turn it on before starting a trip.',
            isWarning: true,
            icon: Icons.location_off_rounded,
            actionLabel: 'Location',
            onAction: controller.openDeviceLocationSettings,
          ),
          const SizedBox(height: 12),
        ],
        YbDestinationRow(
          title: selectedBus != null ? 'Bus ${selectedBus.busNumber}' : 'Select active bus',
          subtitle: selectedBus != null
              ? 'Active vehicle${selectedBus.registrationNumber != null ? ' • ${selectedBus.registrationNumber}' : ''}'
              : 'Tap to choose an authorized active bus',
          icon: Icons.directions_bus_outlined,
          onTap: controller.isSyncingAssignment
              ? null
              : () => setState(() => _mode = _SetupPickerMode.pickBus),
        ),
        YbDestinationRow(
          title: selectedRoute?.name ?? 'Select route',
          subtitle: selectedRoute != null
              ? (controller.activeGeometry != null && controller.activeGeometry!.totalDistanceKm > 0
                  ? '${selectedRoute.stops.length} stops • ${controller.activeGeometry!.totalDistanceKm.toStringAsFixed(1)} km'
                  : '${selectedRoute.stops.length} stops')
              : 'No approved route selected',
          icon: Icons.alt_route_rounded,
          onTap: controller.isSyncingAssignment
              ? null
              : () => setState(() => _mode = _SetupPickerMode.pickRoute),
        ),
        if (controller.assignmentNotice != null) ...[
          const SizedBox(height: 10),
          YbTrackingStatusBanner(
            message: controller.assignmentNotice!,
            icon: Icons.check_circle_outline_rounded,
          ),
        ],
        const SizedBox(height: 18),
        const Text(
          'Direction',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: YbColors.studioInk,
          ),
        ),
        const SizedBox(height: 6),
        YbDestinationRow(
          title: TripDirection.homeToCollege.label,
          subtitle: selectedRoute?.endpointSummary(TripDirection.homeToCollege) ?? 'Home -> College',
          icon: Icons.arrow_forward_rounded,
          selected: direction == TripDirection.homeToCollege,
          onTap: () => controller.selectDirection(TripDirection.homeToCollege),
        ),
        YbDestinationRow(
          title: TripDirection.collegeToHome.label,
          subtitle: selectedRoute?.endpointSummary(TripDirection.collegeToHome) ?? 'College -> Home',
          icon: Icons.arrow_back_rounded,
          selected: direction == TripDirection.collegeToHome,
          showDivider: false,
          onTap: () => controller.selectDirection(TripDirection.collegeToHome),
        ),
        if (controller.actionError != null) ...[
          const SizedBox(height: 10),
          YbTrackingStatusBanner(
            message: controller.actionError!,
            isWarning: true,
            icon: Icons.error_outline_rounded,
          ),
        ],
        if (validationError != null) ...[
          const SizedBox(height: 10),
          YbTrackingStatusBanner(
            message: validationError,
            isWarning: true,
            icon: Icons.info_outline_rounded,
          ),
        ],
        const SizedBox(height: 16),
        YbPrimaryButton(
          label: 'Start trip',
          trailingIcon: Icons.arrow_forward_rounded,
          isLoading: controller.isMutatingTrip,
          onPressed: controller.canStartTrip ? () => _handleStartPressed(context) : null,
        ),
      ],
    );
  }

  Widget _buildBusPicker(BuildContext context) {
    final allBuses = controller.authorizedBuses;
    final buses = controller.filteredAuthorizedBuses;
    final selectedBus = controller.selectedBus;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _PanelBackLink(
          label: 'Trip setup',
          onTap: () => setState(() => _mode = _SetupPickerMode.summary),
        ),
        const SizedBox(height: 6),
        const Text(
          'Select Active Bus',
          style: TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.8,
            color: YbColors.studioInk,
          ),
        ),
        const SizedBox(height: 12),
        Container(
          decoration: BoxDecoration(
            color: YbColors.studioField,
            borderRadius: BorderRadius.circular(13),
          ),
          child: TextField(
            key: const ValueKey<String>('driver_bus_search_input'),
            controller: _busSearchController,
            onChanged: controller.setBusSearchQuery,
            decoration: InputDecoration(
              hintText: 'Number or registration',
              prefixIcon: const Icon(Icons.search_rounded, size: 20, color: YbColors.studioInk),
              suffixIcon: controller.busSearchQuery.isNotEmpty
                  ? IconButton(
                      tooltip: 'Clear bus search',
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () {
                        _busSearchController.clear();
                        controller.setBusSearchQuery('');
                      },
                    )
                  : null,
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
            ),
          ),
        ),
        const SizedBox(height: 10),
        if (allBuses.isEmpty)
          const YbTrackingStatusBanner(
            message: 'No active buses are available right now.',
            isWarning: true,
          )
        else if (buses.isEmpty)
          const YbTrackingStatusBanner(
            message: 'No active buses match your search.',
          )
        else
          Column(
            children: [
              for (var i = 0; i < buses.length; i++)
                YbDestinationRow(
                  busBadgeText: buses[i].busNumber,
                  title: 'Bus ${buses[i].busNumber}',
                  subtitle: buses[i].registrationNumber ?? buses[i].routeName ?? 'Active vehicle',
                  selected: buses[i].id == selectedBus?.id,
                  disabled: controller.isSyncingAssignment,
                  showDivider: i < buses.length - 1,
                  onTap: controller.isSyncingAssignment
                      ? null
                      : () async {
                          await controller.selectBus(buses[i].id);
                          if (mounted) {
                            setState(() => _mode = _SetupPickerMode.summary);
                          }
                        },
                ),
            ],
          ),
      ],
    );
  }

  Widget _buildRoutePicker(BuildContext context) {
    final allRoutes = controller.authorizedRoutes;
    final routes = controller.filteredAuthorizedRoutes;
    final selectedRoute = controller.selectedRoute;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _PanelBackLink(
          label: 'Trip setup',
          onTap: () => setState(() => _mode = _SetupPickerMode.summary),
        ),
        const SizedBox(height: 6),
        const Text(
          'Select Route',
          style: TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.8,
            color: YbColors.studioInk,
          ),
        ),
        const SizedBox(height: 12),
        if (allRoutes.isNotEmpty) ...[
          Container(
            decoration: BoxDecoration(
              color: YbColors.studioField,
              borderRadius: BorderRadius.circular(13),
            ),
            child: TextField(
              key: const ValueKey<String>('driver_route_search_input'),
              controller: _routeSearchController,
              onChanged: controller.setRouteSearchQuery,
              decoration: InputDecoration(
                hintText: 'Route name or stop',
                prefixIcon: const Icon(Icons.search_rounded, size: 20, color: YbColors.studioInk),
                suffixIcon: controller.routeSearchQuery.isNotEmpty
                    ? IconButton(
                        tooltip: 'Clear route search',
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () {
                          _routeSearchController.clear();
                          controller.setRouteSearchQuery('');
                        },
                      )
                    : null,
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (allRoutes.isEmpty)
          const YbTrackingStatusBanner(
            message: 'No approved active route assigned yet. Contact your Admin or Coordinator.',
            isWarning: true,
          )
        else if (routes.isEmpty)
          const YbTrackingStatusBanner(
            message: 'No routes match your search.',
          )
        else
          Column(
            children: [
              for (var i = 0; i < routes.length; i++)
                Builder(
                  builder: (context) {
                    final route = routes[i];
                    final conflict = controller.activeTripConflictForRoute(route.id);
                    final isLocked = conflict != null;
                    return YbDestinationRow(
                      title: route.name,
                      subtitle: isLocked
                          ? 'Active trip • Bus ${conflict.busNumber}'
                          : 'Approved • ${route.stops.length} stops • v${route.version}',
                      icon: isLocked ? Icons.lock_clock_rounded : Icons.alt_route_rounded,
                      selected: route.id == selectedRoute?.id,
                      disabled: controller.isSyncingAssignment || isLocked,
                      trailingBadge: isLocked
                          ? const YbStatusPill(label: 'In trip', tone: YbBadgeTone.warning)
                          : null,
                      showDivider: i < routes.length - 1,
                      onTap: (controller.isSyncingAssignment || isLocked)
                          ? null
                          : () async {
                              await controller.selectRoute(route.id);
                              if (mounted) {
                                setState(() => _mode = _SetupPickerMode.summary);
                              }
                            },
                    );
                  },
                ),
            ],
          ),
      ],
    );
  }

  Future<void> _handleStartPressed(BuildContext context) async {
    final gate = await controller.prepareAndValidateStartPermissionsWithDetails();
    if (!context.mounted) return;
    if (gate == StartPermissionGateResult.locationServicesDisabled) {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text(
            'Turn On Device Location',
            style: TextStyle(fontWeight: FontWeight.w800, color: YbColors.studioInk),
          ),
          content: const Text(
            'Phone Location / GPS is currently OFF. SKH Transit cannot track the bus or start a trip until you turn on Location.',
            style: TextStyle(color: YbColors.studioSub),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                void _ = controller.openDeviceLocationSettings();
              },
              child: const Text('Turn On Location'),
            ),
          ],
        ),
      );
      return;
    }
    if (gate == StartPermissionGateResult.missingPermission) {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text(
            'Location Access Required',
            style: TextStyle(fontWeight: FontWeight.w800, color: YbColors.studioInk),
          ),
          content: const Text(
            'Please allow Precise Location in Settings so SKH Transit can transmit live bus GPS coordinates.',
            style: TextStyle(color: YbColors.studioSub),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                void _ = controller.openLocationSettings();
              },
              child: const Text('Open Settings'),
            ),
          ],
        ),
      );
      return;
    }
    await _showStartTripReview(context);
  }

  Future<void> _showStartTripReview(BuildContext context) async {
    final bus = controller.selectedBus;
    final route = controller.selectedRoute;
    if (bus == null || route == null) return;

    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: YbColors.studioSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: YbColors.studioLine,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'CONFIRM TRIP',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.4,
                    color: YbColors.brand700,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Ready to start your trip?',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: YbColors.studioInk,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Review bus, route, and direction.',
                  style: TextStyle(fontSize: 13, color: YbColors.studioSub),
                ),
                const SizedBox(height: 14),
                YbBusSummaryHero(
                  caption: 'Bus ${bus.busNumber}',
                  title: route.name,
                  subtitle:
                      '${controller.selectedDirection.label} • ${route.endpointSummary(controller.selectedDirection)}',
                  showArtwork: false,
                ),
                const SizedBox(height: 16),
                YbPrimaryButton(
                  label: 'Confirm & Start',
                  onPressed: () => Navigator.of(sheetContext).pop(true),
                ),
                const SizedBox(height: 10),
                YbSecondaryButton(
                  label: 'Cancel',
                  onPressed: () => Navigator.of(sheetContext).pop(false),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (confirmed == true) {
      await controller.startTrip();
    }
  }
}

class _ActiveTripView extends StatelessWidget {
  const _ActiveTripView({
    required this.controller,
    required this.trip,
    this.onOpenVehicle,
    this.onOpenTimeline,
    this.onOpenGpsSettings,
  });

  final OperatorController controller;
  final ActiveTripSummary trip;
  final VoidCallback? onOpenVehicle;
  final VoidCallback? onOpenTimeline;
  final VoidCallback? onOpenGpsSettings;

  @override
  Widget build(BuildContext context) {
    final nextTitle = controller.upcomingStopName ??
        (controller.currentStopName != null
            ? 'At ${controller.currentStopName}'
            : (controller.liveAccuracyMeters > 0
                ? 'GPS ±${controller.liveAccuracyMeters.round()} m'
                : 'Acquiring GPS...'));
    final passedCount =
        controller.stopTimeline.where((s) => s.status == StopStatus.covered).length;
    final totalStops = controller.stopTimeline.length;
    final remainingCount = (totalStops - passedCount).clamp(0, totalStops);

    final String? statusTitle;
    final String statusText;
    final bool statusWarn;
    final IconData statusIcon;
    String? actionLabel;
    VoidCallback? onAction;

    if (controller.isDeviceLocationOff) {
      statusTitle = 'Phone Location Turned OFF';
      statusText = 'Turn on Location to resume live GPS.';
      statusWarn = true;
      statusIcon = Icons.location_off_rounded;
      actionLabel = 'Location';
      onAction = controller.openDeviceLocationSettings;
    } else if (controller.gpsState == 'gps_lost') {
      statusTitle = null;
      statusText = 'GPS signal lost — waiting to reconnect.';
      statusWarn = true;
      statusIcon = Icons.gps_off_rounded;
      actionLabel = 'Settings';
      onAction = onOpenGpsSettings ?? controller.openLocationSettings;
    } else if (!controller.internetOnline || controller.queuedCount > 0) {
      statusTitle = null;
      statusText = controller.internetOnline
          ? 'Syncing (${controller.queuedCount})'
          : 'Offline (${controller.queuedCount} queued)';
      statusWarn = true;
      statusIcon = Icons.cloud_off_rounded;
    } else {
      statusTitle = null;
      statusText = controller.bgServiceActive
          ? 'Background Service Active ("SKH Transit – Bus Tracking Active")'
          : 'GPS active • Foreground tracking standby';
      statusWarn = false;
      statusIcon = Icons.gps_fixed_rounded;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Bus ${trip.busNumber}',
                style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.8,
                  color: YbColors.studioInk,
                ),
              ),
            ),
            const YbStatusPill(
              label: 'ON TRIP',
              tone: YbBadgeTone.success,
              leadingDot: true,
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          '${trip.routeName} • ${trip.direction.label}',
          style: const TextStyle(fontSize: 13.5, color: YbColors.studioSub),
        ),
        const SizedBox(height: 14),
        YbBusSummaryHero(
          caption: 'NEXT STOP',
          title: nextTitle,
          subtitle: controller.currentStopName != null
              ? 'Current: ${controller.currentStopName}'
              : null,
          showArtwork: false,
          statsFooter: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _HeroStatCell(
                label: 'Speed',
                value: controller.gpsState == 'gps_lost' && !controller.isDeviceLocationOff
                    ? '—'
                    : '${controller.liveSpeedKmh.toStringAsFixed(0)} km/h',
              ),
              _HeroStatCell(
                label: 'Duration',
                child: _TripDurationText(startedAt: trip.startedAt),
              ),
              _HeroStatCell(
                label: 'Pings',
                value: '${controller.pingsCount}',
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        YbTrackingStatusBanner(
          title: statusTitle,
          message: statusText,
          isWarning: statusWarn,
          icon: statusIcon,
          actionLabel: actionLabel,
          onAction: onAction,
        ),
        if (controller.permissionsStatus?.needsBackgroundSetup == true &&
            !controller.isDeviceLocationOff) ...[
          const SizedBox(height: 10),
          YbTrackingStatusBanner(
            title: controller.permissionsStatus!.batteryOptimizationIgnored
                ? 'Background Location Setup'
                : 'Disable Battery Optimization',
            message: controller.permissionsStatus!.batteryOptimizationIgnored
                ? 'Allow all the time location access so background GPS stays active.'
                : 'Set battery to Unrestricted so GPS stays active.',
            isWarning: true,
            icon: Icons.battery_saver_rounded,
            actionLabel: 'Settings',
            onAction: controller.openBatterySettings,
          ),
        ],
        const SizedBox(height: 8),
        YbDestinationRow(
          title: 'Stop timeline',
          subtitle: '$passedCount passed • $remainingCount remaining',
          icon: Icons.alt_route_rounded,
          onTap: onOpenTimeline,
        ),
        YbDestinationRow(
          title: 'Vehicle & route',
          subtitle: 'Bus ${trip.busNumber}',
          icon: Icons.directions_bus_outlined,
          showDivider: false,
          onTap: onOpenVehicle,
        ),
        if (controller.actionError != null) ...[
          const SizedBox(height: 10),
          YbTrackingStatusBanner(
            message: controller.actionError!,
            isWarning: true,
            icon: Icons.error_outline_rounded,
          ),
        ],
        const SizedBox(height: 18),
        YbDestructiveButton(
          label: 'End Trip',
          icon: Icons.stop_circle_outlined,
          isLoading: controller.isMutatingTrip,
          onPressed: controller.isMutatingTrip ? null : () => _confirmEndTrip(context),
        ),
      ],
    );
  }

  Future<void> _confirmEndTrip(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          'End Current Trip?',
          style: TextStyle(fontWeight: FontWeight.w800, color: YbColors.studioInk),
        ),
        content: Text(
          'End trip for ${trip.busNumber} on ${trip.routeName} (${trip.direction.label})?',
          style: const TextStyle(color: YbColors.studioSub),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Keep Driving', style: TextStyle(color: YbColors.studioSub)),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text(
              'Yes, End Trip',
              style: TextStyle(color: YbColors.studioDangerText, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await controller.endTrip();
    }
  }
}

class _HeroStatCell extends StatelessWidget {
  const _HeroStatCell({required this.label, this.value, this.child});

  final String label;
  final String? value;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 12.5,
            color: Color(0xFFD5E3DF),
          ),
        ),
        const SizedBox(height: 2),
        child ??
            Text(
              value ?? '—',
              style: const TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
      ],
    );
  }
}

class _PanelBackLink extends StatelessWidget {
  const _PanelBackLink({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.only(right: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.chevron_left_rounded, size: 22, color: YbColors.studioLiveText),
              const SizedBox(width: 2),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: YbColors.studioLiveText,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TripDurationText extends StatefulWidget {
  const _TripDurationText({this.startedAt});

  final DateTime? startedAt;

  @override
  State<_TripDurationText> createState() => _TripDurationTextState();
}

class _TripDurationTextState extends State<_TripDurationText> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final start = widget.startedAt?.toUtc() ?? DateTime.now().toUtc();
    final elapsed = DateTime.now().toUtc().difference(start);
    final safeSecs = elapsed.inSeconds < 0 ? 0 : elapsed.inSeconds;
    final hours = (safeSecs ~/ 3600).toString().padLeft(2, '0');
    final mins = ((safeSecs % 3600) ~/ 60).toString().padLeft(2, '0');
    final secs = (safeSecs % 60).toString().padLeft(2, '0');
    return Text(
      hours == '00' ? '$mins:$secs' : '$hours:$mins:$secs',
      style: const TextStyle(
        fontSize: 19,
        fontWeight: FontWeight.w800,
        color: Colors.white,
      ),
    );
  }
}
