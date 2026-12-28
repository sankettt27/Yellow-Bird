import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/domain_models.dart';
import '../../core/theme/yb_colors.dart';
import '../../core/theme/yb_spacing.dart';
import '../../core/widgets/yb_widgets.dart';
import 'rider_controller.dart';

enum _TripDetailView { map, stops }

/// Shared `View Trip` screen for `STUDENT` and `STAFF` (§12, §13, §14).
/// Groups the route map and stop timeline under clean `Map` and `Stops` segments
/// while preserving the selected trip, map camera, and subscriptions across view switches.
class ViewTripView extends StatefulWidget {
  const ViewTripView({
    super.key,
    required this.controller,
    this.tileProvider,
  });

  final RiderController controller;
  final TileProvider? tileProvider;

  @override
  State<ViewTripView> createState() => _ViewTripViewState();
}

class _ViewTripViewState extends State<ViewTripView> {
  final MapController _mapController = MapController();
  bool _mapReady = false;
  _TripDetailView _activeView = _TripDetailView.map;

  RiderController get _controller => widget.controller;

  LatLng _initialCenter() {
    final busPoint = _controller.visibleBusPoint;
    if (busPoint != null) {
      return LatLng(busPoint.latitude, busPoint.longitude);
    }
    final timeline = _controller.timeline;
    if (timeline.isNotEmpty) {
      return LatLng(timeline.first.stop.latitude, timeline.first.stop.longitude);
    }
    if (_controller.routePolyline.isNotEmpty) {
      return LatLng(
        _controller.routePolyline.first.latitude,
        _controller.routePolyline.first.longitude,
      );
    }
    return const LatLng(19.9975, 73.7898);
  }

  void _centerOnTarget() {
    if (!_mapReady) return;
    final busPoint = _controller.visibleBusPoint;
    if (busPoint != null) {
      _mapController.move(LatLng(busPoint.latitude, busPoint.longitude), 15.5);
      return;
    }
    final selected = _controller.selectedStopDetail;
    if (selected != null) {
      _mapController.move(LatLng(selected.stop.latitude, selected.stop.longitude), 15.5);
      return;
    }
    _mapController.move(_initialCenter(), 13.5);
  }

  @override
  Widget build(BuildContext context) {
    final trip = _controller.selectedTrip;
    final timeline = _controller.timeline;
    final hasAnyRoute = trip != null || timeline.isNotEmpty;

    if (!hasAnyRoute) {
      return const Padding(
        padding: YbSpacing.screenPadding,
        child: YbStateView(
          kind: YbViewStateKind.empty,
          title: 'No Trip Selected',
          message: 'Select a bus on Home to view its route.',
        ),
      );
    }

    final showBus = _controller.hasVisibleLiveBusPosition;
    final telemetry = _controller.liveTelemetry;
    final title = trip != null
        ? 'Bus ${trip.busNumber}'
        : (_controller.previewedBus != null
            ? 'Bus ${_controller.previewedBus!.busNumber}'
            : (_controller.assignedRoute?.name ?? 'Route preview'));
    final subtitle = trip != null
        ? '${trip.routeName} • ${trip.direction.label}'
        : (_controller.previewedBus?.assignedRouteName ??
            _controller.assignedRoute?.name ??
            'Route preview');

    return Padding(
      padding: YbSpacing.screenPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.8,
                        color: YbColors.studioInk,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 13.5,
                        color: YbColors.studioSub,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _buildHeaderTelemetryBadge(trip, showBus, telemetry),
            ],
          ),
          const SizedBox(height: 12),
          YbSegmentedFilter<_TripDetailView>(
            selected: _activeView,
            onChanged: (next) => setState(() => _activeView = next),
            options: [
              const YbSegmentOption(value: _TripDetailView.map, label: 'Map'),
              YbSegmentOption(
                value: _TripDetailView.stops,
                label: 'Stops (${timeline.length})',
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: IndexedStack(
              index: _activeView == _TripDetailView.map ? 0 : 1,
              children: [
                _buildMapTab(context, trip, timeline, showBus, telemetry),
                _buildStopsTab(context, timeline),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeaderTelemetryBadge(
    ActiveTripSummary? trip,
    bool showBus,
    BusTelemetrySnapshot? telemetry,
  ) {
    if (trip == null) {
      return const YbStatusPill(label: 'Route preview', tone: YbBadgeTone.neutral);
    }
    if (trip.health == TelemetryHealth.ended || telemetry?.health == TelemetryHealth.ended) {
      return const YbStatusPill(
        label: 'Ended',
        tone: YbBadgeTone.neutral,
        icon: Icons.flag_outlined,
      );
    }
    if (showBus) {
      final speed = telemetry?.speedKmh ?? trip.speedKmh;
      return YbStatusPill(
        label: '${speed.toStringAsFixed(0)} km/h • Live',
        tone: YbBadgeTone.success,
        leadingDot: true,
      );
    }
    if (telemetry != null && telemetry.health != TelemetryHealth.ended) {
      return const YbStatusPill(
        label: 'GPS paused',
        tone: YbBadgeTone.warning,
        icon: Icons.gps_off_rounded,
      );
    }
    return YbTelemetryBadge(health: telemetry?.health ?? trip.health);
  }

  Widget _buildMapTab(
    BuildContext context,
    ActiveTripSummary? trip,
    List<StopProgressItem> timeline,
    bool showBus,
    BusTelemetrySnapshot? telemetry,
  ) {
    final polylinePoints = _controller.routePolyline.isNotEmpty
        ? _controller.routePolyline
            .map((p) => LatLng(p.latitude, p.longitude))
            .toList(growable: false)
        : timeline
            .map((item) => LatLng(item.stop.latitude, item.stop.longitude))
            .toList(growable: false);

    final busPoint = _controller.visibleBusPoint;
    final isEnded = trip?.health == TelemetryHealth.ended || telemetry?.health == TelemetryHealth.ended;
    final nextStopId = _controller.nextStopItem?.stop.stopId;
    final highlightedStopId = _controller.highlightedStopId;
    final collegeCoords = resolveCollegeCoordinates(
      schoolLatitude: _controller.profile?.schoolLatitude,
      schoolLongitude: _controller.profile?.schoolLongitude,
      stops: timeline.map(
        (t) => (name: t.stop.name, latitude: t.stop.latitude, longitude: t.stop.longitude),
      ),
    );
    final collegeStopIdx = timeline.indexWhere((t) => isCollegeStopName(t.stop.name));
    final assignedItem = timeline.cast<StopProgressItem?>().firstWhere(
          (i) => i != null && i.isAssignedStop,
          orElse: () => null,
        );

    return ListView(
      children: [
        if (trip != null && !isEnded && !showBus) ...[
          const YbTrackingStatusBanner(
            message: 'GPS paused — waiting for live signal.',
            isWarning: true,
            icon: Icons.gps_off_rounded,
          ),
          const SizedBox(height: 12),
        ],
        ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: SizedBox(
            height: 220,
            child: Stack(
              children: [
                FlutterMap(
                  mapController: _mapController,
                  options: MapOptions(
                    initialCenter: _initialCenter(),
                    initialZoom: 13.5,
                    onMapReady: () => _mapReady = true,
                  ),
                  children: [
                    TileLayer(
                      urlTemplate: 'https://mt1.google.com/vt/lyrs=m&x={x}&y={y}&z={z}',
                      userAgentPackageName: 'com.yellowbird.app',
                      tileProvider: widget.tileProvider,
                    ),
                    if (polylinePoints.length >= 2)
                      PolylineLayer(
                        polylines: [
                          Polyline(
                            points: polylinePoints,
                            strokeWidth: 5.0,
                            color: YbColors.studioInk,
                          ),
                        ],
                      ),
                    MarkerLayer(
                      markers: [
                        for (var i = 0; i < timeline.length; i++)
                          if (i != collegeStopIdx)
                            _buildStopMarker(
                              item: timeline[i],
                              isFirst: i == 0,
                              isLast: i == timeline.length - 1,
                              isSelected: timeline[i].stop.stopId == highlightedStopId,
                              isNext: timeline[i].stop.stopId == nextStopId,
                            ),
                        Marker(
                          point: LatLng(collegeCoords.latitude, collegeCoords.longitude),
                          width: (collegeStopIdx >= 0 &&
                                  timeline[collegeStopIdx].stop.stopId == highlightedStopId)
                              ? 48
                              : 42,
                          height: (collegeStopIdx >= 0 &&
                                  timeline[collegeStopIdx].stop.stopId == highlightedStopId)
                              ? 48
                              : 42,
                          child: GestureDetector(
                            onTap: collegeStopIdx >= 0
                                ? () => _controller.selectStopManually(
                                      timeline[collegeStopIdx].stop.stopId,
                                    )
                                : null,
                            child: YbCollegeLogoMarker(
                              key: const ValueKey<String>('college_logo_map_marker'),
                              size: (collegeStopIdx >= 0 &&
                                      timeline[collegeStopIdx].stop.stopId == highlightedStopId)
                                  ? 44
                                  : 38,
                              isSelected: collegeStopIdx >= 0 &&
                                  timeline[collegeStopIdx].stop.stopId == highlightedStopId,
                            ),
                          ),
                        ),
                        if (showBus && busPoint != null && trip != null)
                          Marker(
                            point: LatLng(busPoint.latitude, busPoint.longitude),
                            width: 92,
                            height: 74,
                            child: _BusLocationMarker(
                              key: const ValueKey<String>('live_bus_symbol_marker'),
                              busNumber: trip.busNumber,
                              heading: busPoint.heading,
                              isMoving: busPoint.speedKmh > 1.0,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
                Positioned(
                  top: 10,
                  right: 10,
                  child: Material(
                    color: Colors.white,
                    shape: const CircleBorder(),
                    elevation: 3,
                    child: IconButton(
                      tooltip: 'Recenter map',
                      icon: const Icon(Icons.my_location_rounded, color: YbColors.studioInk, size: 20),
                      onPressed: _centerOnTarget,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        const Wrap(
          spacing: 12,
          runSpacing: 4,
          children: [
            _BusLegendItem(label: 'Bus'),
            _MapLegendDot(color: YbColors.studioInk, label: 'Start'),
            _MapLegendDot(color: YbColors.brand400, label: 'Next'),
            _MapLegendDot(color: YbColors.studioAssignedText, label: 'Your Stop'),
            _CollegeLegendItem(label: 'College'),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          isEnded
              ? 'Trip status'
              : (trip == null
                  ? 'First stop'
                  : ((_controller.hasLiveStopTimeline
                              ? _controller.nextStopItem?.stop.name
                              : trip.upcomingStopName ?? _controller.nextStopItem?.stop.name) !=
                          null
                      ? 'Next stop'
                      : 'Current stop')),
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: YbColors.studioSub,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          isEnded
              ? 'Ended • Bus is inactive'
              : (trip == null
                  ? (timeline.isNotEmpty ? timeline.first.stop.name : '—')
                  : ((_controller.hasLiveStopTimeline
                          ? (_controller.nextStopItem?.stop.name ?? trip.upcomingStopName)
                          : (trip.upcomingStopName ?? _controller.nextStopItem?.stop.name)) ??
                      trip.currentStopName ??
                      (timeline.isNotEmpty ? timeline.last.stop.name : '—'))),
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.5,
            color: YbColors.studioInk,
          ),
        ),
        if (assignedItem != null) ...[
          const SizedBox(height: 12),
          YbTrackingStatusBanner(
            message: 'Your Stop: ${assignedItem.stop.name}',
            icon: Icons.location_on_outlined,
          ),
        ],
      ],
    );
  }

  Widget _buildStopsTab(BuildContext context, List<StopProgressItem> timeline) {
    final selectedDetail = _controller.selectedStopDetail;
    final isManual =
        selectedDetail != null && _controller.manualSelectedStopId == selectedDetail.stop.stopId;
    final trip = _controller.selectedTrip;
    final isLiveTrip = trip != null && trip.health != TelemetryHealth.ended;
    final railStates = computeStopRailStates(timeline, isLiveTrip: isLiveTrip);

    return ListView(
      children: [
        if (selectedDetail != null) ...[
          YbTrackingStatusBanner(
            message: isManual
                ? 'Selected Stop (View Only): ${selectedDetail.stop.name}'
                : 'Assigned Stop: ${selectedDetail.stop.name}',
            icon: isManual ? Icons.visibility_outlined : Icons.location_on_outlined,
            actionLabel: isManual ? 'Reset' : null,
            onAction: isManual ? _controller.clearManualStopSelection : null,
          ),
          const SizedBox(height: 12),
        ],
        if (timeline.isEmpty)
          const Text(
            'Stop progression will appear once the trip initializes.',
            style: TextStyle(fontSize: 13.5, color: YbColors.studioSub),
          )
        else
          Column(
            children: [
              for (var i = 0; i < timeline.length; i++)
                YbStopTimelineRailRow(
                  item: timeline[i],
                  isFirst: i == 0,
                  isLast: i == timeline.length - 1,
                  isHighlighted: _controller.highlightedStopId == timeline[i].stop.stopId,
                  timeSubtitle: _formatActualTimes(timeline[i]),
                  topLineActive: railStates[i].topLineActive,
                  bottomLineActive: railStates[i].bottomLineActive,
                  busAtNode: railStates[i].busAtNode,
                  busOnIncomingSegment: railStates[i].busOnIncomingSegment,
                  onTap: () => _controller.selectStopManually(timeline[i].stop.stopId),
                ),
            ],
          ),
      ],
    );
  }

  Marker _buildStopMarker({
    required StopProgressItem item,
    required bool isFirst,
    required bool isLast,
    required bool isSelected,
    required bool isNext,
  }) {
    final Color fill;
    if (item.isAssignedStop || isSelected) {
      fill = YbColors.studioAssignedText;
    } else if (isLast) {
      fill = YbColors.brand600;
    } else if (isFirst) {
      fill = YbColors.studioInk;
    } else if (isNext) {
      fill = YbColors.brand400;
    } else {
      fill = Colors.white;
    }

    final fg = (fill == Colors.white || fill == YbColors.brand400)
        ? YbColors.studioInk
        : Colors.white;

    return Marker(
      point: LatLng(item.stop.latitude, item.stop.longitude),
      width: isSelected ? 36 : 30,
      height: isSelected ? 36 : 30,
      child: GestureDetector(
        onTap: () => _controller.selectStopManually(item.stop.stopId),
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: fill,
            shape: BoxShape.circle,
            border: Border.all(
              color: isSelected ? YbColors.brand400 : YbColors.studioInk,
              width: isSelected ? 3 : 1.5,
            ),
          ),
          child: Text(
            '${item.travelSequence}',
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: fg),
          ),
        ),
      ),
    );
  }

  String _formatActualTimes(StopProgressItem item) {
    final parts = <String>[];
    if (item.actualArrivalAt != null) {
      parts.add('Arrived ${_fmtClock(item.actualArrivalAt!)}');
    }
    if (item.actualDepartureAt != null) {
      parts.add('Departed ${_fmtClock(item.actualDepartureAt!)}');
    }
    return parts.join(' • ');
  }

  String _fmtClock(DateTime dt) {
    final local = dt.toLocal();
    return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  }
}

class _BusLocationMarker extends StatelessWidget {
  const _BusLocationMarker({
    super.key,
    required this.busNumber,
    required this.heading,
    required this.isMoving,
  });

  final String busNumber;
  final double heading;
  final bool isMoving;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Live bus $busNumber location',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: YbColors.brand400.withValues(alpha: 0.28),
                  shape: BoxShape.circle,
                ),
              ),
              if (isMoving)
                Transform.rotate(
                  angle: heading * math.pi / 180.0,
                  child: const SizedBox(
                    width: 44,
                    height: 44,
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: Icon(
                        Icons.navigation_rounded,
                        size: 13,
                        color: YbColors.studioInk,
                      ),
                    ),
                  ),
                ),
              Container(
                width: 38,
                height: 38,
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: YbColors.brand400,
                  shape: BoxShape.circle,
                  border: Border.all(color: YbColors.studioInk, width: 2.2),
                  boxShadow: const [
                    BoxShadow(color: Color(0x40000000), blurRadius: 6, offset: Offset(0, 2)),
                  ],
                ),
                child: Image.asset(
                  'assets/images/bus-icon.png',
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => const Icon(
                    Icons.directions_bus_rounded,
                    color: YbColors.studioInk,
                    size: 18,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: YbColors.studioInk,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.white, width: 1),
            ),
            child: Text(
              busNumber,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w800,
                color: YbColors.brand400,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BusLegendItem extends StatelessWidget {
  const _BusLegendItem({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 16,
          height: 16,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: YbColors.brand400,
            shape: BoxShape.circle,
            border: Border.all(color: YbColors.studioInk, width: 1.2),
          ),
          child: Image.asset(
            'assets/images/bus-icon.png',
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => const Icon(
              Icons.directions_bus_rounded,
              size: 10,
              color: YbColors.studioInk,
            ),
          ),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: YbColors.studioInk),
        ),
      ],
    );
  }
}

class _CollegeLegendItem extends StatelessWidget {
  const _CollegeLegendItem({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const YbCollegeLogoMarker(size: 16),
        const SizedBox(width: 4),
        Text(
          label,
          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: YbColors.studioInk),
        ),
      ],
    );
  }
}

class _MapLegendDot extends StatelessWidget {
  const _MapLegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: YbColors.studioSub),
        ),
      ],
    );
  }
}
