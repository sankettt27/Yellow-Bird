import 'package:material_ui/material_ui.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme/yb_colors.dart';
import '../../core/theme/yb_spacing.dart';
import '../../core/widgets/yb_widgets.dart';
import 'rider_controller.dart';

enum _RiderHomeSection { all, liveOnly, routesOnly }

/// Shared Home tab for `STUDENT` and `STAFF` displaying assigned bus summary
/// (when available), campus search, and dedicated Live vs Campus Routes views (§11, §13).
class RiderHomeTab extends StatefulWidget {
  const RiderHomeTab({
    super.key,
    required this.controller,
    required this.onSelectTrip,
    this.onPreviewAssignedRoute,
    this.onSelectCampusBus,
    this.onSelectRoute,
  });

  final RiderController controller;
  final ValueChanged<ActiveTripSummary> onSelectTrip;
  final VoidCallback? onPreviewAssignedRoute;
  final ValueChanged<CampusBusOverview>? onSelectCampusBus;
  final ValueChanged<RouteSummary>? onSelectRoute;

  @override
  State<RiderHomeTab> createState() => _RiderHomeTabState();
}

class _RiderHomeTabState extends State<RiderHomeTab> {
  final TextEditingController _searchController = TextEditingController();
  _RiderHomeSection _section = _RiderHomeSection.all;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  ActiveTripSummary? _findAssignedLiveTrip(RiderController controller) {
    final profile = controller.profile;
    final assignedBusId = profile?.assignedBusId;
    final assignedBusNumber = profile?.assignedBusNumber;
    final assignedRouteId = profile?.assignedRouteId;
    if (assignedBusId == null && assignedBusNumber == null && assignedRouteId == null) {
      return null;
    }
    for (final trip in controller.activeTrips) {
      if ((assignedBusId != null && trip.busId == assignedBusId) ||
          (assignedBusNumber != null && trip.busNumber == assignedBusNumber) ||
          (assignedRouteId != null && trip.routeId == assignedRouteId)) {
        return trip;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final profile = controller.profile;
    final filteredTrips = controller.filteredActiveTrips;
    final filteredBuses = controller.filteredCampusBuses;
    final filteredRoutes = controller.filteredCampusRoutes;
    final isSearching = controller.searchQuery.trim().isNotEmpty;
    final totalRoutesCount = controller.campusRoutes.isNotEmpty
        ? controller.campusRoutes.length
        : controller.campusBuses.length;
    final assignedLiveTrip = _findAssignedLiveTrip(controller);

    final hasAssignment =
        profile != null &&
        (profile.assignedBusId != null ||
            profile.assignedBusNumber != null ||
            controller.assignedRoute != null);

    return RefreshIndicator(
      onRefresh: controller.initialize,
      child: ListView(
        padding: YbSpacing.screenPadding,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Campus buses',
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.8,
                    color: YbColors.studioInk,
                  ),
                ),
              ),
              YbStatusPill(
                label: controller.user.role.displayLabel.toUpperCase(),
                tone: YbBadgeTone.forest,
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (hasAssignment) ...[
            _buildAssignedHero(
              context: context,
              profile: profile,
              assignedRoute: controller.assignedRoute,
              liveTrip: assignedLiveTrip,
            ),
            const SizedBox(height: 14),
          ],
          _buildSearchField(controller),
          const SizedBox(height: 10),
          YbSegmentedFilter<_RiderHomeSection>(
            selected: _section,
            onChanged: (next) => setState(() => _section = next),
            options: [
              const YbSegmentOption(value: _RiderHomeSection.all, label: 'All'),
              YbSegmentOption(
                value: _RiderHomeSection.liveOnly,
                label: 'Live (${controller.activeTrips.length})',
              ),
              YbSegmentOption(
                value: _RiderHomeSection.routesOnly,
                label: 'Routes ($totalRoutesCount)',
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_section == _RiderHomeSection.all && !isSearching)
            _buildOverviewSummary(context, controller, totalRoutesCount)
          else if (_section == _RiderHomeSection.all && isSearching)
            _buildSearchResults(context, controller, filteredTrips, filteredBuses, filteredRoutes)
          else if (_section == _RiderHomeSection.liveOnly)
            _buildLiveCollection(context, controller, filteredTrips)
          else
            _buildRoutesCollection(context, controller, filteredBuses, filteredRoutes),
        ],
      ),
    );
  }

  Widget _buildAssignedHero({
    required BuildContext context,
    required RiderProfile profile,
    required RouteSummary? assignedRoute,
    required ActiveTripSummary? liveTrip,
  }) {
    final endedTrip = liveTrip == null ? widget.controller.recentlyEndedForBus(profile.assignedBusId) : null;
    final busNum = liveTrip?.busNumber ?? endedTrip?.busNumber ?? profile.assignedBusNumber ?? 'Assigned bus';
    final routeName = liveTrip?.routeName ?? endedTrip?.routeName ?? assignedRoute?.name ?? 'Configured route';
    final title = '$busNum · $routeName';
    final stopName = profile.pickupStopName ?? profile.dropStopName;
    final subtitle = endedTrip != null
        ? 'Trip ended'
        : (stopName != null ? 'Your stop · $stopName' : null);

    final Widget badge;
    if (liveTrip != null) {
      final isPaused =
          liveTrip.health == TelemetryHealth.interrupted ||
          liveTrip.health == TelemetryHealth.offline;
      badge = isPaused
          ? const YbStatusPill(
              label: 'GPS paused',
              tone: YbBadgeTone.warning,
              icon: Icons.gps_off_rounded,
            )
          : const YbStatusPill(
              label: 'Live',
              tone: YbBadgeTone.success,
              leadingDot: true,
            );
    } else if (endedTrip != null) {
      badge = const YbStatusPill(label: 'Ended', tone: YbBadgeTone.neutral);
    } else {
      badge = const YbStatusPill(label: 'Route preview', tone: YbBadgeTone.neutral);
    }

    return YbBusSummaryHero(
      caption: 'YOUR BUS',
      title: title,
      subtitle: subtitle,
      statusBadge: badge,
      ctaLabel: liveTrip != null ? 'Track bus' : 'View assigned route',
      onCtaPressed: liveTrip != null
          ? () => widget.onSelectTrip(liveTrip)
          : (assignedRoute != null ? widget.onPreviewAssignedRoute : null),
    );
  }

  Widget _buildSearchField(RiderController controller) {
    return Container(
      decoration: BoxDecoration(
        color: YbColors.studioField,
        borderRadius: BorderRadius.circular(13),
      ),
      child: TextField(
        controller: _searchController,
        onChanged: controller.setSearchQuery,
        decoration: InputDecoration(
          hintText: 'Search bus number or route name',
          hintStyle: const TextStyle(color: YbColors.studioSub, fontSize: 14.5),
          prefixIcon: const Icon(Icons.search_rounded, color: YbColors.studioInk, size: 21),
          suffixIcon: controller.searchQuery.isNotEmpty
              ? IconButton(
                  tooltip: 'Clear search',
                  icon: const Icon(Icons.close_rounded, size: 18, color: YbColors.studioInk),
                  onPressed: () {
                    _searchController.clear();
                    controller.setSearchQuery('');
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
    );
  }

  Widget _buildOverviewSummary(
    BuildContext context,
    RiderController controller,
    int totalRoutesCount,
  ) {
    if (controller.isLoading &&
        controller.activeTrips.isEmpty &&
        controller.campusBuses.isEmpty &&
        controller.campusRoutes.isEmpty) {
      return const YbStateView(
        kind: YbViewStateKind.loading,
        title: 'Loading Buses',
        message: 'Checking active trips and routes...',
      );
    }
    if (controller.loadError != null &&
        controller.activeTrips.isEmpty &&
        controller.campusBuses.isEmpty &&
        controller.campusRoutes.isEmpty) {
      return YbStateView(
        kind: YbViewStateKind.error,
        title: 'Unable to Load Buses',
        message: controller.loadError!,
        actionLabel: 'Retry',
        onAction: controller.initialize,
      );
    }

    final liveCount = controller.activeTrips.length;
    final endedCount = controller.recentlyEndedTrips.length;
    final liveSubtitle = liveCount > 0
        ? '$liveCount live'
        : (endedCount > 0 ? '$endedCount recently ended' : 'None active');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        YbDestinationRow(
          title: 'Live buses',
          subtitle: liveSubtitle,
          icon: Icons.directions_bus_rounded,
          trailingBadge: liveCount > 0
              ? YbStatusPill(label: '$liveCount live', tone: YbBadgeTone.success, leadingDot: true)
              : (endedCount > 0
                  ? const YbStatusPill(label: 'Ended', tone: YbBadgeTone.neutral)
                  : null),
          onTap: () => setState(() => _section = _RiderHomeSection.liveOnly),
        ),
        YbDestinationRow(
          title: 'Campus routes',
          subtitle: '$totalRoutesCount routes · ${controller.campusBuses.length} buses',
          icon: Icons.alt_route_rounded,
          showDivider: false,
          onTap: () => setState(() => _section = _RiderHomeSection.routesOnly),
        ),
      ],
    );
  }

  Widget _buildSearchResults(
    BuildContext context,
    RiderController controller,
    List<ActiveTripSummary> filteredTrips,
    List<CampusBusOverview> filteredBuses,
    List<RouteSummary> filteredRoutes,
  ) {
    if (filteredTrips.isEmpty && filteredBuses.isEmpty && filteredRoutes.isEmpty) {
      return const YbStateView(
        kind: YbViewStateKind.empty,
        title: 'No Matching Buses',
        message: 'Try a different bus number or route name.',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (filteredTrips.isNotEmpty) ...[
          _sectionTitle('Active Campus Buses', '${filteredTrips.length} live'),
          ..._buildTripRows(controller, filteredTrips),
          if (filteredBuses.isNotEmpty || filteredRoutes.isNotEmpty) const SizedBox(height: 16),
        ],
        if (filteredBuses.isNotEmpty) ...[
          _sectionTitle('Campus Buses & Routes', '${filteredBuses.length} buses'),
          ..._buildCampusBusRows(controller, filteredBuses),
          if (filteredRoutes.isNotEmpty) const SizedBox(height: 16),
        ],
        if (filteredRoutes.isNotEmpty) ...[
          _sectionTitle('All Campus Routes', '${filteredRoutes.length} routes', isNeutral: true),
          ..._buildRouteRows(controller, filteredRoutes),
        ],
      ],
    );
  }

  Widget _buildLiveCollection(
    BuildContext context,
    RiderController controller,
    List<ActiveTripSummary> filteredTrips,
  ) {
    final endedTrips = controller.recentlyEndedTrips;
    if (controller.isLoading && controller.activeTrips.isEmpty) {
      return const YbStateView(
        kind: YbViewStateKind.loading,
        title: 'Loading Active Buses',
        message: 'Checking currently active trips across Sapkal Knowledge Hub...',
      );
    }
    if (controller.loadError != null && controller.activeTrips.isEmpty) {
      return YbStateView(
        kind: YbViewStateKind.error,
        title: 'Unable to Load Buses',
        message: controller.loadError!,
        actionLabel: 'Retry',
        onAction: controller.initialize,
      );
    }
    if (filteredTrips.isEmpty && endedTrips.isEmpty) {
      return YbStateView(
        kind: YbViewStateKind.empty,
        title: controller.searchQuery.trim().isNotEmpty
            ? 'No Matching Active Buses'
            : 'No Active Trips Right Now',
        message: controller.searchQuery.trim().isNotEmpty
            ? 'Try another bus number or route name.'
            : 'Buses appear here as soon as a driver starts a daily trip.',
        actionLabel:
            controller.assignedRoute != null && widget.onPreviewAssignedRoute != null
                ? 'View Assigned Route Stops'
                : null,
        onAction: controller.assignedRoute != null ? widget.onPreviewAssignedRoute : null,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (filteredTrips.isNotEmpty) ...[
          _sectionTitle('Live Buses', '${controller.activeTrips.length} live'),
          ..._buildTripRows(controller, filteredTrips),
        ],
        if (endedTrips.isNotEmpty) ...[
          if (filteredTrips.isNotEmpty) const SizedBox(height: 14),
          _sectionTitle('Ended', '${endedTrips.length} ended', isNeutral: true),
          for (var i = 0; i < endedTrips.length; i++)
            YbDestinationRow(
              key: ValueKey<String>('ended_trip_row_${endedTrips[i].tripId}'),
              busBadgeText: endedTrips[i].busNumber,
              title: endedTrips[i].routeName,
              subtitle: '${endedTrips[i].direction.label} • Trip ended',
              trailingBadge: const YbStatusPill(label: 'Ended', tone: YbBadgeTone.neutral),
              showDivider: i < endedTrips.length - 1,
              onTap: () => widget.onSelectTrip(endedTrips[i]),
            ),
        ],
      ],
    );
  }

  Widget _buildRoutesCollection(
    BuildContext context,
    RiderController controller,
    List<CampusBusOverview> filteredBuses,
    List<RouteSummary> filteredRoutes,
  ) {
    if (controller.isLoading &&
        controller.campusBuses.isEmpty &&
        controller.campusRoutes.isEmpty) {
      return const YbStateView(
        kind: YbViewStateKind.loading,
        title: 'Loading Campus Routes',
        message: 'Fetching routes and buses...',
      );
    }
    if (controller.loadError != null &&
        controller.campusBuses.isEmpty &&
        controller.campusRoutes.isEmpty) {
      return YbStateView(
        kind: YbViewStateKind.error,
        title: 'Unable to Load Routes',
        message: controller.loadError!,
        actionLabel: 'Retry',
        onAction: controller.initialize,
      );
    }
    if (filteredBuses.isEmpty && filteredRoutes.isEmpty) {
      return const YbStateView(
        kind: YbViewStateKind.empty,
        title: 'No Matching Routes',
        message: 'Try another bus number, route name, or stop name.',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (filteredBuses.isNotEmpty) ...[
          _sectionTitle('Campus Buses & Routes', '${filteredBuses.length} buses'),
          ..._buildCampusBusRows(controller, filteredBuses),
          if (filteredRoutes.isNotEmpty) const SizedBox(height: 16),
        ],
        if (filteredRoutes.isNotEmpty) ...[
          _sectionTitle('All Campus Routes', '${filteredRoutes.length} routes', isNeutral: true),
          ..._buildRouteRows(controller, filteredRoutes),
        ],
      ],
    );
  }

  List<Widget> _buildRouteRows(
    RiderController controller,
    List<RouteSummary> routes,
  ) {
    final assignedRouteId = controller.profile?.assignedRouteId;
    return [
      for (var i = 0; i < routes.length; i++)
        Builder(
          key: ValueKey<String>('route_directory_row_${routes[i].id}'),
          builder: (context) {
            final route = routes[i];
            ActiveTripSummary? liveTrip;
            for (final t in controller.activeTrips) {
              if (t.routeId == route.id) {
                liveTrip = t;
                break;
              }
            }
            final assignedBusNames = controller.campusBuses
                .where((b) => b.assignedRouteId == route.id)
                .map((b) => b.busNumber)
                .toList(growable: false);
            final subtitle = assignedBusNames.isNotEmpty
                ? '${route.stops.length} stops · ${assignedBusNames.join(', ')}'
                : '${route.stops.length} stops';
            return YbDestinationRow(
              icon: Icons.alt_route_rounded,
              title: route.name,
              subtitle: subtitle,
              trailingTag: assignedRouteId != null && assignedRouteId == route.id ? 'Yours' : null,
              trailingBadge: liveTrip != null
                  ? const YbStatusPill(label: 'Live', tone: YbBadgeTone.success, leadingDot: true)
                  : YbStatusPill(label: 'v${route.version}', tone: YbBadgeTone.neutral),
              showDivider: i < routes.length - 1,
              onTap: () {
                if (liveTrip != null) {
                  widget.onSelectTrip(liveTrip);
                } else {
                  widget.onSelectRoute?.call(route);
                }
              },
            );
          },
        ),
    ];
  }

  Widget _sectionTitle(String title, String trailingLabel, {bool isNeutral = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
                color: YbColors.studioInk,
              ),
            ),
          ),
          YbStatusPill(
            label: trailingLabel,
            tone: isNeutral ? YbBadgeTone.neutral : YbBadgeTone.success,
          ),
        ],
      ),
    );
  }

  List<Widget> _buildTripRows(
    RiderController controller,
    List<ActiveTripSummary> trips,
  ) {
    final assignedBusId = controller.profile?.assignedBusId;
    final assignedRouteId = controller.profile?.assignedRouteId;
    return [
      for (var i = 0; i < trips.length; i++)
        YbDestinationRow(
          key: ValueKey<String>('trip_row_${trips[i].tripId}'),
          busBadgeText: trips[i].busNumber,
          title: trips[i].routeName,
          subtitle:
              '${trips[i].direction.label} • ${trips[i].upcomingStopName != null ? 'Next · ${trips[i].upcomingStopName}' : 'In progress'}',
          trailingTag: ((assignedBusId != null && assignedBusId == trips[i].busId) ||
                  (assignedRouteId != null && assignedRouteId == trips[i].routeId))
              ? 'Yours'
              : null,
          showDivider: i < trips.length - 1,
          onTap: () => widget.onSelectTrip(trips[i]),
        ),
    ];
  }

  List<Widget> _buildCampusBusRows(
    RiderController controller,
    List<CampusBusOverview> buses,
  ) {
    final assignedBusId = controller.profile?.assignedBusId;
    return [
      for (var i = 0; i < buses.length; i++)
        Builder(
          key: ValueKey<String>('campus_row_${buses[i].busId}'),
          builder: (context) {
            final bus = buses[i];
            ActiveTripSummary? liveTrip;
            for (final t in controller.activeTrips) {
              if (t.busId == bus.busId) {
                liveTrip = t;
                break;
              }
            }
            final endedTrip = liveTrip == null ? controller.recentlyEndedForBus(bus.busId) : null;
            final routeName = (bus.assignedRouteName != null && bus.assignedRouteName!.trim().isNotEmpty)
                ? bus.assignedRouteName!
                : 'No route assigned';
            final badge = liveTrip != null
                ? ((liveTrip.health == TelemetryHealth.interrupted ||
                        liveTrip.health == TelemetryHealth.offline)
                    ? const YbStatusPill(label: 'GPS paused', tone: YbBadgeTone.warning)
                    : const YbStatusPill(label: 'Live', tone: YbBadgeTone.success, leadingDot: true))
                : (endedTrip != null
                    ? const YbStatusPill(label: 'Ended', tone: YbBadgeTone.neutral)
                    : (!bus.isVehicleActive
                        ? const YbStatusPill(label: 'Inactive', tone: YbBadgeTone.neutral)
                        : const YbStatusPill(label: 'Ready', tone: YbBadgeTone.neutral)));
            return YbDestinationRow(
              busBadgeText: bus.busNumber,
              title: routeName,
              subtitle: '${bus.stops.length} stops',
              trailingTag: assignedBusId != null && assignedBusId == bus.busId ? 'Yours' : null,
              trailingBadge: badge,
              showDivider: i < buses.length - 1,
              onTap: (bus.stops.isNotEmpty || liveTrip != null)
                  ? () {
                      if (liveTrip != null) {
                        widget.onSelectTrip(liveTrip);
                      } else {
                        widget.onSelectCampusBus?.call(bus);
                      }
                    }
                  : null,
            );
          },
        ),
    ];
  }
}
