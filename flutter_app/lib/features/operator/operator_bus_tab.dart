import 'package:material_ui/material_ui.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme/yb_colors.dart';
import '../../core/theme/yb_spacing.dart';
import '../../core/widgets/yb_widgets.dart';
import 'operator_controller.dart';
import 'operator_trip_panel.dart';

enum _OperatorBusView { desk, setup, vehicle, gps, timeline }

/// Shared primary `Bus` tab rendered for both `BUS_COORDINATOR` and `DRIVER`.
/// Groups setup, vehicle/route details, background GPS settings, and Coordinator
/// Live Route Builder into focused sub-views without clutter (§6, §9).
class OperatorBusTab extends StatefulWidget {
  const OperatorBusTab({
    super.key,
    required this.controller,
    this.onOpenRouteBuilder,
  });

  final OperatorController controller;
  final void Function(AppUser user, BusInfo bus)? onOpenRouteBuilder;

  @override
  State<OperatorBusTab> createState() => _OperatorBusTabState();
}

class _OperatorBusTabState extends State<OperatorBusTab> {
  _OperatorBusView _view = _OperatorBusView.desk;
  bool _wasOnTrip = false;
  bool _isRefreshingGps = false;
  String? _gpsRefreshNotice;
  bool _gpsRefreshAllReady = false;

  OperatorController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _wasOnTrip = controller.isOnTrip;
    controller.addListener(_onControllerUpdate);
  }

  @override
  void didUpdateWidget(covariant OperatorBusTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerUpdate);
      _wasOnTrip = widget.controller.isOnTrip;
      widget.controller.addListener(_onControllerUpdate);
    }
  }

  @override
  void dispose() {
    controller.removeListener(_onControllerUpdate);
    super.dispose();
  }

  void _onControllerUpdate() {
    final nowOnTrip = controller.isOnTrip;
    if (_wasOnTrip && !nowOnTrip && mounted) {
      setState(() => _view = _OperatorBusView.desk);
    }
    _wasOnTrip = nowOnTrip;
  }

  @override
  Widget build(BuildContext context) {
    final user = controller.user;
    final isCoordinator = controller.isCoordinator;
    final bus = controller.selectedBus ?? controller.workspace?.assignedBus;
    final route = controller.selectedRoute;

    if (controller.isLoading && controller.workspace == null) {
      return Padding(
        padding: YbSpacing.screenPadding,
        child: const YbStateView(
          kind: YbViewStateKind.loading,
          title: 'Loading Workspace',
          message: 'Fetching assigned bus and routes...',
        ),
      );
    }

    if (controller.loadError != null && controller.workspace == null) {
      return Padding(
        padding: YbSpacing.screenPadding,
        child: YbStateView(
          kind: YbViewStateKind.error,
          title: 'Unable to Load Workspace',
          message: controller.loadError!,
          actionLabel: 'Retry',
          onAction: controller.loadWorkspace,
        ),
      );
    }

    if (_view == _OperatorBusView.vehicle) {
      return _buildVehicleView(context, bus, route, controller.orderedStopsForSelection);
    }

    if (_view == _OperatorBusView.gps && controller.isDriver) {
      return _buildGpsView(context);
    }

    if (_view == _OperatorBusView.timeline) {
      return _buildTimelineView(context);
    }

    if (controller.isDriver && (controller.isOnTrip || _view == _OperatorBusView.setup) && bus != null) {
      return RefreshIndicator(
        onRefresh: controller.loadWorkspace,
        child: ListView(
          padding: YbSpacing.screenPadding,
          children: [
            OperatorTripPanel(
              controller: controller,
              onBackToDesk: controller.isOnTrip
                  ? null
                  : () => setState(() => _view = _OperatorBusView.desk),
              onOpenVehicle: () => setState(() => _view = _OperatorBusView.vehicle),
              onOpenTimeline: () => setState(() => _view = _OperatorBusView.timeline),
              onOpenGpsSettings: () => setState(() => _view = _OperatorBusView.gps),
            ),
          ],
        ),
      );
    }

    return _buildDeskView(context, user, isCoordinator, bus, route);
  }

  Widget _buildDeskView(
    BuildContext context,
    AppUser user,
    bool isCoordinator,
    BusInfo? bus,
    RouteSummary? route,
  ) {
    final orderedStops = controller.orderedStopsForSelection;
    final hasBlockingWarning =
        bus == null || (controller.isDriver && controller.isDeviceLocationOff);

    return RefreshIndicator(
      onRefresh: controller.loadWorkspace,
      child: ListView(
        padding: YbSpacing.screenPadding,
        children: [
          if (controller.isDriver && controller.isDeviceLocationOff) ...[
            YbTrackingStatusBanner(
              message: 'Device location is off. Turn it on before starting a trip.',
              isWarning: true,
              icon: Icons.location_off_rounded,
              actionLabel: 'Location',
              onAction: controller.openDeviceLocationSettings,
            ),
            const SizedBox(height: 12),
          ],
          Row(
            children: [
              Expanded(
                child: Text(
                  isCoordinator ? 'Route workspace' : 'Today’s trip',
                  style: const TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.8,
                    color: YbColors.studioInk,
                  ),
                ),
              ),
              YbStatusPill(
                label: isCoordinator ? 'COORDINATOR' : 'OFF DUTY',
                tone: isCoordinator ? YbBadgeTone.gold : YbBadgeTone.forest,
                leadingDot: true,
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (bus == null) ...[
            const Text(
              'No bus assigned',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: YbColors.studioInk,
              ),
            ),
            const SizedBox(height: 8),
            YbTrackingStatusBanner(
              message: isCoordinator
                  ? 'An Admin must assign your bus before you can capture stops.'
                  : 'Contact your school admin to assign an authorized vehicle.',
              isWarning: true,
              icon: Icons.directions_bus_outlined,
            ),
          ] else ...[
            YbBusSummaryHero(
              caption: isCoordinator ? 'ASSIGNED BUS' : 'SELECTED BUS',
              title: bus.busNumber,
              subtitle: route != null
                  ? '${route.name} • ${orderedStops.length} stops'
                  : (bus.routeName ?? 'No approved route selected yet'),
              statusBadge: YbStatusPill(
                label: (bus.status ?? 'active').toUpperCase(),
                tone: YbBadgeTone.success,
                leadingDot: true,
              ),
              showArtwork: !hasBlockingWarning,
              ctaLabel: isCoordinator ? 'Open Live Route Builder' : 'Set up trip',
              onCtaPressed: isCoordinator
                  ? () {
                      if (widget.onOpenRouteBuilder != null) {
                        widget.onOpenRouteBuilder!(user, bus);
                      } else {
                        _showBuilderPhaseNotice(context, bus);
                      }
                    }
                  : () => setState(() => _view = _OperatorBusView.setup),
            ),
            const SizedBox(height: 16),
            YbDestinationRow(
              title: 'Vehicle & route',
              subtitle: route != null
                  ? '${route.name} • ${orderedStops.length} stops'
                  : 'Vehicle details and stops',
              icon: Icons.directions_bus_outlined,
              showDivider: !isCoordinator,
              onTap: () => setState(() => _view = _OperatorBusView.vehicle),
            ),
            if (!isCoordinator)
              YbDestinationRow(
                title: 'Background GPS',
                subtitle: 'Location and battery settings',
                icon: Icons.gps_fixed_rounded,
                trailingBadge: (controller.permissionsStatus?.needsBackgroundSetup == true)
                    ? const YbStatusPill(label: 'Check', tone: YbBadgeTone.warning)
                    : null,
                showDivider: false,
                onTap: () => setState(() => _view = _OperatorBusView.gps),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildVehicleView(
    BuildContext context,
    BusInfo? bus,
    RouteSummary? route,
    List<BusStopItem> orderedStops,
  ) {
    final backTarget = controller.isOnTrip ? 'Active trip' : 'Bus';
    return ListView(
      padding: YbSpacing.screenPadding,
      children: [
        _BackHeaderRow(
          label: backTarget,
          onTap: () => setState(() => _view = _OperatorBusView.desk),
        ),
        const SizedBox(height: 8),
        Text(
          bus?.busNumber ?? 'Vehicle details',
          style: const TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.8,
            color: YbColors.studioInk,
          ),
        ),
        const SizedBox(height: 12),
        if (bus != null) ...[
          YbTrackingStatusBanner(
            message:
                '${(bus.status ?? 'active').toUpperCase()} • ${bus.registrationNumber ?? '—'}${bus.capacity != null ? ' • ${bus.capacity} seats' : ''}',
            icon: Icons.directions_bus_outlined,
          ),
          const SizedBox(height: 12),
          YbCard(
            child: Column(
              children: [
                YbInfoRow(label: 'Bus Number', value: bus.busNumber),
                YbInfoRow(label: 'Registration', value: bus.registrationNumber ?? '—'),
                YbInfoRow(label: 'Model', value: bus.model ?? '—'),
                YbInfoRow(
                  label: 'Capacity',
                  value: bus.capacity != null ? '${bus.capacity} seats' : '—',
                ),
                YbInfoRow(
                  label: 'Route',
                  value: route?.name ?? bus.routeName ?? 'Unassigned',
                  showDivider: false,
                ),
              ],
            ),
          ),
        ],
        if (orderedStops.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text(
            route?.name ?? 'Ordered Stops (${orderedStops.length})',
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: YbColors.studioInk,
            ),
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < orderedStops.length; i++)
            YbStopTimelineRailRow(
              item: StopProgressItem(
                stop: orderedStops[i],
                travelSequence: i + 1,
                status: i == orderedStops.length - 1
                    ? StopStatus.destination
                    : StopStatus.upcoming,
              ),
              isFirst: i == 0,
              isLast: i == orderedStops.length - 1,
            ),
        ],
      ],
    );
  }

  Future<void> _handleRefreshGps() async {
    if (_isRefreshingGps) return;
    setState(() => _isRefreshingGps = true);
    await controller.refreshTrackingReadiness();
    if (!mounted) return;
    final perms = controller.permissionsStatus;
    final locOn = !controller.isDeviceLocationOff;
    final bgOk = perms == null || (perms.fineLocation && perms.backgroundLocation);
    final batteryOk = perms == null || perms.batteryOptimizationIgnored;
    final allDone = locOn && bgOk && batteryOk;
    final now = DateTime.now();
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    final ss = now.second.toString().padLeft(2, '0');
    setState(() {
      _isRefreshingGps = false;
      _gpsRefreshAllReady = allDone;
      _gpsRefreshNotice = allDone
          ? 'Updated at $hh:$mm:$ss • Background GPS & permissions are Done.'
          : 'Updated at $hh:$mm:$ss • Complete remaining settings marked Update below.';
    });
  }

  Widget _buildGpsView(BuildContext context) {
    final perms = controller.permissionsStatus;
    final locationAccessReady =
        perms != null && perms.fineLocation && perms.backgroundLocation;
    final batteryReady = perms != null && perms.batteryOptimizationIgnored;
    final deviceLocOn = !controller.isDeviceLocationOff;
    final allDone = deviceLocOn && locationAccessReady && batteryReady;

    return ListView(
      padding: YbSpacing.screenPadding,
      children: [
        _BackHeaderRow(
          label: 'Bus',
          onTap: () => setState(() => _view = _OperatorBusView.desk),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            const Expanded(
              child: Text(
                'Background GPS',
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.8,
                  color: YbColors.studioInk,
                ),
              ),
            ),
            if (allDone)
              const YbStatusPill(
                label: 'Done',
                tone: YbBadgeTone.success,
                icon: Icons.check_circle_rounded,
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (!deviceLocOn)
          YbTrackingStatusBanner(
            message: 'Phone Location / GPS is OFF. Turn it ON before starting or continuing a trip.',
            isWarning: true,
            icon: Icons.location_off_rounded,
            actionLabel: 'Location',
            onAction: controller.openDeviceLocationSettings,
          )
        else
          YbTrackingStatusBanner(
            message: _gpsRefreshNotice ?? 'Device location is on.',
            isWarning: _gpsRefreshNotice != null && !_gpsRefreshAllReady,
            icon: allDone ? Icons.check_circle_rounded : Icons.location_on_outlined,
          ),
        const SizedBox(height: 16),
        const Text(
          'Location access',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: YbColors.studioInk,
          ),
        ),
        const SizedBox(height: 6),
        YbDestinationRow(
          title: perms == null
              ? 'Check location permissions'
              : (perms.fineLocation
                  ? (perms.backgroundLocation ? 'Allow all the time' : 'Precise (Foreground only)')
                  : 'Precise location required'),
          subtitle: 'Keeps GPS running when locked.',
          icon: locationAccessReady ? Icons.check_circle_outline_rounded : Icons.verified_user_outlined,
          trailingBadge: locationAccessReady
              ? const YbStatusPill(
                  label: 'Done',
                  tone: YbBadgeTone.success,
                  icon: Icons.check_circle_rounded,
                )
              : const YbStatusPill(
                  label: 'Update',
                  tone: YbBadgeTone.warning,
                  icon: Icons.warning_amber_rounded,
                ),
          onTap: perms == null
              ? _handleRefreshGps
              : (!perms.fineLocation
                  ? controller.requestPreciseLocation
                  : controller.requestBackgroundAlways),
        ),
        const SizedBox(height: 16),
        const Text(
          'Battery use',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: YbColors.studioInk,
          ),
        ),
        const SizedBox(height: 6),
        YbDestinationRow(
          title: batteryReady ? 'Unrestricted' : 'Optimized (Check setting)',
          subtitle: 'Set battery to Unrestricted so GPS stays active.',
          icon: batteryReady ? Icons.check_circle_outline_rounded : Icons.battery_saver_rounded,
          showDivider: false,
          trailingBadge: batteryReady
              ? const YbStatusPill(
                  label: 'Done',
                  tone: YbBadgeTone.success,
                  icon: Icons.check_circle_rounded,
                )
              : const YbStatusPill(
                  label: 'Settings',
                  tone: YbBadgeTone.warning,
                  icon: Icons.tune_rounded,
                ),
          onTap: controller.openBatterySettings,
        ),
        const SizedBox(height: 14),
        YbSecondaryButton(
          label: _isRefreshingGps ? 'Checking GPS status...' : 'Refresh GPS status',
          icon: Icons.refresh_rounded,
          isLoading: _isRefreshingGps,
          onPressed: _isRefreshingGps ? null : _handleRefreshGps,
        ),
      ],
    );
  }

  Widget _buildTimelineView(BuildContext context) {
    final timeline = controller.stopTimeline;
    final railStates = computeStopRailStates(
      timeline,
      isLiveTrip: controller.isOnTrip,
    );
    return ListView(
      padding: YbSpacing.screenPadding,
      children: [
        _BackHeaderRow(
          label: controller.isOnTrip ? 'Active trip' : 'Bus',
          onTap: () => setState(() => _view = _OperatorBusView.desk),
        ),
        const SizedBox(height: 8),
        const Text(
          'Stop timeline',
          style: TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.8,
            color: YbColors.studioInk,
          ),
        ),
        const SizedBox(height: 12),
        if (timeline.isEmpty)
          const YbStateView(
            kind: YbViewStateKind.empty,
            title: 'No Configured Stops',
            message: 'Select a route with stops to inspect progression.',
          )
        else
          for (var i = 0; i < timeline.length; i++)
            YbStopTimelineRailRow(
              item: timeline[i],
              isFirst: i == 0,
              isLast: i == timeline.length - 1,
              topLineActive: railStates[i].topLineActive,
              bottomLineActive: railStates[i].bottomLineActive,
              busAtNode: railStates[i].busAtNode,
              busOnIncomingSegment: railStates[i].busOnIncomingSegment,
            ),
      ],
    );
  }

  void _showBuilderPhaseNotice(BuildContext context, BusInfo bus) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: YbColors.studioSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Live Route Builder (${bus.busNumber})',
                style: Theme.of(sheetContext).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              const Text(
                'Coordinator route capture requires an active coordinator repository session.',
                style: TextStyle(fontSize: 13.5, color: YbColors.studioSub),
              ),
              const SizedBox(height: 16),
              YbPrimaryButton(
                label: 'Close',
                onPressed: () => Navigator.of(sheetContext).pop(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BackHeaderRow extends StatelessWidget {
  const _BackHeaderRow({required this.label, required this.onTap});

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
