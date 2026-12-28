import 'package:material_ui/material_ui.dart';
import '../models/domain_models.dart';
import '../theme/yb_colors.dart';
import '../theme/yb_spacing.dart';
import 'yb_badges.dart';
import 'yb_buttons.dart';

/// Compact compartment container grouping related subfeatures with an icon header,
/// optional subtitle, and right-aligned status widget.
class YbCompartmentCard extends StatelessWidget {
  const YbCompartmentCard({
    super.key,
    required this.title,
    required this.icon,
    required this.child,
    this.subtitle,
    this.trailing,
    this.backgroundColor = YbColors.surfaceCard,
    this.borderColor = YbColors.borderWarm,
    this.headerAccentColor = YbColors.brand100,
    this.headerIconColor = YbColors.brand800,
  });

  final String title;
  final String? subtitle;
  final IconData icon;
  final Widget child;
  final Widget? trailing;
  final Color backgroundColor;
  final Color borderColor;
  final Color headerAccentColor;
  final Color headerIconColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(YbSpacing.radiusLg),
        border: Border.all(color: borderColor),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0D35433B),
            blurRadius: 10,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 13, 14, 11),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: headerAccentColor,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon, size: 18, color: headerIconColor),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: YbColors.inkPrimary,
                        ),
                      ),
                      if (subtitle != null && subtitle!.isNotEmpty) ...[
                        const SizedBox(height: 1),
                        Text(
                          subtitle!,
                          style: const TextStyle(fontSize: 11.5, color: YbColors.inkMuted),
                        ),
                      ],
                    ],
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: 8),
                  trailing!,
                ],
              ],
            ),
          ),
          const Divider(height: 1, thickness: 0.8, color: YbColors.borderWarm),
          Padding(
            padding: const EdgeInsets.all(14),
            child: child,
          ),
        ],
      ),
    );
  }
}

/// Option definition for [YbSegmentedFilter].
class YbSegmentOption<T> {
  const YbSegmentOption({
    required this.value,
    required this.label,
    this.icon,
  });

  final T value;
  final String label;
  final IconData? icon;
}

/// Tactile pill segmented switch used to focus on one compartment/subfeature at a time.
class YbSegmentedFilter<T> extends StatelessWidget {
  const YbSegmentedFilter({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
  });

  final List<YbSegmentOption<T>> options;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: YbColors.studioSegBg,
        borderRadius: BorderRadius.circular(13),
      ),
      child: Row(
        children: options.map((opt) {
          final isSelected = opt.value == selected;
          return Expanded(
            child: Semantics(
              button: true,
              selected: isSelected,
              label: opt.label,
              child: InkWell(
                onTap: () => onChanged(opt.value),
                borderRadius: BorderRadius.circular(10),
                child: AnimatedContainer(
                  duration: reduceMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 150),
                  constraints: const BoxConstraints(minHeight: 42),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  decoration: BoxDecoration(
                    color: isSelected ? YbColors.studioSurface : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                    boxShadow: isSelected
                        ? const [
                            BoxShadow(
                              color: Color(0x26122C26),
                              blurRadius: 4,
                              offset: Offset(0, 1),
                            ),
                          ]
                        : null,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (opt.icon != null) ...[
                        Icon(
                          opt.icon,
                          size: 14,
                          color: isSelected ? YbColors.studioInk : YbColors.studioSub,
                        ),
                        const SizedBox(width: 5),
                      ],
                      Flexible(
                        child: Text(
                          opt.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                            color: isSelected ? YbColors.studioInk : YbColors.studioSub,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }).toList(growable: false),
      ),
    );
  }
}

/// Collapsible sub-compartment card that shows a clean summary bar when collapsed
/// and expands full structured details only on tap.
class YbExpandableCompartment extends StatefulWidget {
  const YbExpandableCompartment({
    super.key,
    required this.title,
    required this.summary,
    required this.icon,
    required this.child,
    this.trailing,
    this.initiallyExpanded = false,
  });

  final String title;
  final String summary;
  final IconData icon;
  final Widget child;
  final Widget? trailing;
  final bool initiallyExpanded;

  @override
  State<YbExpandableCompartment> createState() => _YbExpandableCompartmentState();
}

class _YbExpandableCompartmentState extends State<YbExpandableCompartment> {
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: YbColors.surfaceCard,
        borderRadius: BorderRadius.circular(YbSpacing.radiusLg),
        border: Border.all(color: YbColors.borderWarm),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0A35433B),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(YbSpacing.radiusLg),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: YbColors.sagePill,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(widget.icon, size: 18, color: YbColors.inkPrimary),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: YbColors.inkPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          widget.summary,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: YbColors.inkMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (widget.trailing != null) ...[
                    const SizedBox(width: 8),
                    widget.trailing!,
                  ],
                  const SizedBox(width: 6),
                  Icon(
                    _expanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                    color: YbColors.inkMuted,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            const Divider(height: 1, thickness: 0.8, color: YbColors.borderWarm),
            Padding(
              padding: const EdgeInsets.all(14),
              child: widget.child,
            ),
          ],
        ],
      ),
    );
  }
}

/// Visual vertical stop progression row with connected track line, state node icon,
/// assigned stop highlight, and optional actual arrival/departure caption.
const double kDefaultCollegeLatitude = 19.9355;
const double kDefaultCollegeLongitude = 73.5750;

bool isCollegeStopName(String? name) {
  final lower = (name ?? '').trim().toLowerCase();
  if (lower.isEmpty) return false;
  return lower.contains('college') ||
      lower.contains('sapkal') ||
      lower.contains('campus') ||
      lower.contains('skh');
}

/// Resolves the canonical college map coordinates from route stops, configured
/// school coordinates, or the Sapkal Knowledge Hub default location.
({double latitude, double longitude}) resolveCollegeCoordinates({
  double? schoolLatitude,
  double? schoolLongitude,
  Iterable<({String name, double latitude, double longitude})> stops = const [],
}) {
  for (final s in stops) {
    if (isCollegeStopName(s.name) && !(s.latitude == 0.0 && s.longitude == 0.0)) {
      return (latitude: s.latitude, longitude: s.longitude);
    }
  }
  if (schoolLatitude != null &&
      schoolLongitude != null &&
      !(schoolLatitude == 0.0 && schoolLongitude == 0.0)) {
    return (latitude: schoolLatitude, longitude: schoolLongitude);
  }
  return (latitude: kDefaultCollegeLatitude, longitude: kDefaultCollegeLongitude);
}

/// Circular college emblem marker (`assets/images/college-logo.png`) rendered
/// across all Flutter maps where the college campus is located.
class YbCollegeLogoMarker extends StatelessWidget {
  const YbCollegeLogoMarker({
    super.key,
    this.size = 40,
    this.isSelected = false,
  });

  final double size;
  final bool isSelected;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        border: Border.all(
          color: isSelected ? YbColors.brand500 : YbColors.studioLiveText,
          width: isSelected ? 3.0 : 2.2,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x40000000),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: ClipOval(
        child: Image.asset(
          'assets/images/college-logo.png',
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => const Icon(
            Icons.school_rounded,
            size: 20,
            color: YbColors.studioInk,
          ),
        ),
      ),
    );
  }
}

/// Per-row visual state along the vertical stop timeline rail so a live trip
/// shows a moving bus symbol and progressed path line from stop to stop.
class StopRailVisualState {
  const StopRailVisualState({
    this.topLineActive = false,
    this.bottomLineActive = false,
    this.busAtNode = false,
    this.busOnIncomingSegment = false,
  });

  final bool topLineActive;
  final bool bottomLineActive;
  final bool busAtNode;
  final bool busOnIncomingSegment;
}

/// Computes progressive line highlighting and the active bus position across
/// [timeline] stops (either paused at a stop or moving between two stops).
List<StopRailVisualState> computeStopRailStates(
  List<StopProgressItem> timeline, {
  required bool isLiveTrip,
}) {
  if (!isLiveTrip || timeline.isEmpty) {
    return List<StopRailVisualState>.filled(
      timeline.length,
      const StopRailVisualState(),
      growable: false,
    );
  }

  final n = timeline.length;
  final atStopIdx = timeline.indexWhere((e) => e.status == StopStatus.atStop);
  final lastPassedIdx = timeline.lastIndexWhere(
    (e) => e.status == StopStatus.covered || e.status == StopStatus.missed,
  );
  final arrivingIdx = timeline.indexWhere((e) => e.status == StopStatus.arriving);

  int? busNodeIdx;
  int? busIncomingIdx;
  int progressedStopBoundary = -1;

  if (atStopIdx >= 0) {
    busNodeIdx = atStopIdx;
    progressedStopBoundary = atStopIdx;
  } else if (lastPassedIdx >= n - 1) {
    busNodeIdx = n - 1;
    progressedStopBoundary = n - 1;
  } else if (lastPassedIdx >= 0) {
    final targetIdx = arrivingIdx > lastPassedIdx ? arrivingIdx : lastPassedIdx + 1;
    busIncomingIdx = targetIdx.clamp(1, n - 1);
    progressedStopBoundary = lastPassedIdx;
  } else if (arrivingIdx > 0) {
    busIncomingIdx = arrivingIdx;
    progressedStopBoundary = 0;
  } else {
    busNodeIdx = 0;
    progressedStopBoundary = 0;
  }

  return List<StopRailVisualState>.generate(
    n,
    (i) {
      final topActive = i > 0 &&
          (i <= progressedStopBoundary ||
              (busIncomingIdx != null && i <= busIncomingIdx));
      final bottomActive = i < n - 1 &&
          (i < progressedStopBoundary ||
              (busIncomingIdx != null && i < busIncomingIdx));
      return StopRailVisualState(
        topLineActive: topActive,
        bottomLineActive: bottomActive,
        busAtNode: busNodeIdx == i,
        busOnIncomingSegment: busIncomingIdx == i,
      );
    },
    growable: false,
  );
}

class _RailBusBadge extends StatelessWidget {
  const _RailBusBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 28,
      height: 28,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: YbColors.brand400,
        shape: BoxShape.circle,
        border: Border.all(color: YbColors.studioInk, width: 2),
        boxShadow: const [
          BoxShadow(
            color: Color(0x40926610),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Image.asset(
        'assets/images/bus-icon.png',
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => const Icon(
          Icons.directions_bus_rounded,
          size: 14,
          color: YbColors.studioInk,
        ),
      ),
    );
  }
}

class YbStopTimelineRailRow extends StatelessWidget {
  const YbStopTimelineRailRow({
    super.key,
    required this.item,
    required this.isFirst,
    required this.isLast,
    this.isHighlighted = false,
    this.timeSubtitle,
    this.onTap,
    this.topLineActive = false,
    this.bottomLineActive = false,
    this.busAtNode = false,
    this.busOnIncomingSegment = false,
  });

  final StopProgressItem item;
  final bool isFirst;
  final bool isLast;
  final bool isHighlighted;
  final String? timeSubtitle;
  final VoidCallback? onTap;
  final bool topLineActive;
  final bool bottomLineActive;
  final bool busAtNode;
  final bool busOnIncomingSegment;

  @override
  Widget build(BuildContext context) {
    final isCovered = item.status == StopStatus.covered;
    final isNext = item.status == StopStatus.atStop || item.status == StopStatus.arriving;
    final isMissed = item.status == StopStatus.missed;
    final isDestination = item.status == StopStatus.destination;

    final Color dotColor;
    final Color dotBorderColor;
    if (item.isAssignedStop) {
      dotColor = YbColors.studioAssignedText;
      dotBorderColor = Colors.white;
    } else if (isCovered) {
      dotColor = YbColors.studioLiveText;
      dotBorderColor = Colors.white;
    } else if (isNext) {
      dotColor = YbColors.brand400;
      dotBorderColor = Colors.white;
    } else if (isMissed) {
      dotColor = YbColors.studioDangerText;
      dotBorderColor = Colors.white;
    } else if (isDestination) {
      dotColor = YbColors.studioInk;
      dotBorderColor = Colors.white;
    } else {
      dotColor = const Color(0xFFC1CDC7);
      dotBorderColor = Colors.white;
    }

    const inactiveLineColor = Color(0xFFD7DFD7);
    const activeLineColor = YbColors.studioLiveText;
    const transitSegmentColor = YbColors.brand500;

    return Semantics(
      button: onTap != null,
      selected: isHighlighted,
      label: '${item.stop.name}, ${item.status.label}${item.isAssignedStop ? ', Your Stop' : ''}',
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 34,
              child: Column(
                children: [
                  Expanded(
                    flex: busOnIncomingSegment ? 3 : 1,
                    child: busOnIncomingSegment && !isFirst
                        ? Stack(
                            alignment: Alignment.center,
                            children: [
                              Column(
                                children: [
                                  Expanded(
                                    child: AnimatedContainer(
                                      duration: const Duration(milliseconds: 350),
                                      curve: Curves.easeOutCubic,
                                      width: 4,
                                      color: activeLineColor,
                                    ),
                                  ),
                                  Expanded(
                                    child: AnimatedContainer(
                                      duration: const Duration(milliseconds: 350),
                                      curve: Curves.easeOutCubic,
                                      width: 4,
                                      color: transitSegmentColor,
                                    ),
                                  ),
                                ],
                              ),
                              const _RailBusBadge(key: ValueKey('yb-rail-bus-moving')),
                            ],
                          )
                        : AnimatedContainer(
                            duration: const Duration(milliseconds: 350),
                            curve: Curves.easeOutCubic,
                            width: topLineActive ? 4 : 3,
                            color: isFirst
                                ? Colors.transparent
                                : (topLineActive ? activeLineColor : inactiveLineColor),
                          ),
                  ),
                  busAtNode
                      ? const _RailBusBadge(key: ValueKey('yb-rail-bus-at-stop'))
                      : AnimatedContainer(
                          duration: const Duration(milliseconds: 300),
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            color: dotColor,
                            shape: BoxShape.circle,
                            border: Border.all(color: dotBorderColor, width: 5),
                            boxShadow: isNext && !item.isAssignedStop
                                ? const [
                                    BoxShadow(
                                      color: Color(0xFF926610),
                                      spreadRadius: 2,
                                    ),
                                  ]
                                : null,
                          ),
                        ),
                  Expanded(
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 350),
                      curve: Curves.easeOutCubic,
                      width: bottomLineActive ? 4 : 3,
                      color: isLast
                          ? Colors.transparent
                          : (bottomLineActive ? activeLineColor : inactiveLineColor),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(
                  top: busOnIncomingSegment && !isFirst ? 22 : 0,
                  bottom: 6,
                ),
                child: InkWell(
                  onTap: onTap,
                  borderRadius: BorderRadius.circular(YbSpacing.radiusMd),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 58),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: item.isAssignedStop
                          ? YbColors.studioAssignedBg
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(YbSpacing.radiusMd),
                      border: isHighlighted && !item.isAssignedStop
                          ? Border.all(color: YbColors.studioLiveText, width: 2)
                          : null,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                item.stop.name,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: YbColors.studioInk,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                timeSubtitle != null && timeSubtitle!.isNotEmpty
                                    ? '${item.status.label} • $timeSubtitle'
                                    : item.status.label,
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: YbColors.studioSub,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (item.isAssignedStop)
                          const YbStatusPill(
                            label: 'Your Stop',
                            tone: YbBadgeTone.danger,
                          )
                        else
                          YbStopStatusBadge(status: item.status),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Custom vector hills-and-bus hero illustration matched to the reference studio frame.
class YbHeroArtwork extends StatelessWidget {
  const YbHeroArtwork({super.key, this.height = 96});

  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(painter: _YbHeroArtPainter()),
    );
  }
}

class _YbHeroArtPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 350.0;
    final sy = size.height / 100.0;
    canvas.save();
    canvas.scale(sx, sy);

    // Sun
    canvas.drawCircle(
      const Offset(279, 53),
      39,
      Paint()..color = const Color(0xFFFFDE78),
    );

    // Far hills
    final hillFar = Path()
      ..moveTo(0, 79)
      ..lineTo(64, 30)
      ..lineTo(105, 53)
      ..lineTo(179, 11)
      ..lineTo(240, 54)
      ..lineTo(286, 38)
      ..lineTo(350, 64)
      ..lineTo(350, 100)
      ..lineTo(0, 100)
      ..close();
    canvas.drawPath(hillFar, Paint()..color = const Color(0xFF416458));

    // Mid hills
    final hillMid = Path()
      ..moveTo(0, 55)
      ..lineTo(85, 79)
      ..lineTo(146, 57)
      ..lineTo(226, 83)
      ..lineTo(350, 38)
      ..lineTo(350, 100)
      ..lineTo(0, 100)
      ..close();
    canvas.drawPath(hillMid, Paint()..color = const Color(0xFF779780));

    // Foreground meadow
    final meadow = Path()
      ..moveTo(0, 76)
      ..quadraticBezierTo(106, 61, 171, 84)
      ..lineTo(350, 67)
      ..lineTo(350, 100)
      ..lineTo(0, 100)
      ..close();
    canvas.drawPath(meadow, Paint()..color = const Color(0xFFB8C9A0));

    // Road strip
    canvas.drawRect(
      const Rect.fromLTWH(0, 84, 350, 16),
      Paint()..color = const Color(0xFF263E36),
    );
    final dashPaint = Paint()
      ..color = YbColors.studioPaleGold
      ..strokeWidth = 2;
    for (double x = 0; x < 350; x += 40) {
      canvas.drawLine(Offset(x, 93), Offset(x + 21, 93), dashPaint);
    }

    // YellowBird school bus silhouette
    canvas.translate(83, 28);
    final busBody = Path()
      ..moveTo(0, 50)
      ..lineTo(0, 11)
      ..quadraticBezierTo(0, 3, 10, 3)
      ..lineTo(153, 3)
      ..quadraticBezierTo(164, 3, 166, 13)
      ..lineTo(172, 36)
      ..lineTo(172, 55)
      ..lineTo(0, 55)
      ..close();
    canvas.drawPath(busBody, Paint()..color = YbColors.brand400);

    final winPaint = Paint()..color = const Color(0xFF182E2A);
    canvas.drawRect(const Rect.fromLTWH(6, 10, 118, 22), winPaint);
    canvas.drawRect(const Rect.fromLTWH(130, 10, 13, 41), winPaint);
    final frontWin = Path()
      ..moveTo(149, 10)
      ..lineTo(160, 10)
      ..lineTo(166, 32)
      ..lineTo(149, 32)
      ..close();
    canvas.drawPath(frontWin, winPaint);

    final framePaint = Paint()
      ..color = YbColors.brand400
      ..strokeWidth = 3;
    for (final mx in const [25.0, 45.0, 65.0, 85.0, 105.0]) {
      canvas.drawLine(Offset(mx, 9), Offset(mx, 33), framePaint);
    }
    final beltPaint = Paint()
      ..color = const Color(0xFF202F29)
      ..strokeWidth = 3;
    canvas.drawLine(const Offset(0, 39), const Offset(128, 39), beltPaint);
    canvas.drawLine(const Offset(145, 39), const Offset(172, 39), beltPaint);
    canvas.drawLine(
      const Offset(166, 46),
      const Offset(172, 46),
      Paint()
        ..color = Colors.white
        ..strokeWidth = 4,
    );

    final tirePaint = Paint()
      ..color = const Color(0xFF101F1C)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6;
    final hubPaint = Paint()..color = const Color(0xFFB6BFB5);
    for (final cx in const [27.0, 142.0]) {
      canvas.drawCircle(Offset(cx, 55), 8, hubPaint);
      canvas.drawCircle(Offset(cx, 55), 8, tirePaint);
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Dark forest hero card (`BusSummary`) presenting assigned or active vehicle summary,
/// optional metrics footer or artwork, and primary gold action CTA.
class YbBusSummaryHero extends StatelessWidget {
  const YbBusSummaryHero({
    super.key,
    required this.caption,
    required this.title,
    this.subtitle,
    this.statusBadge,
    this.ctaLabel,
    this.ctaIcon,
    this.onCtaPressed,
    this.showArtwork = true,
    this.statsFooter,
  });

  final String caption;
  final String title;
  final String? subtitle;
  final Widget? statusBadge;
  final String? ctaLabel;
  final IconData? ctaIcon;
  final VoidCallback? onCtaPressed;
  final bool showArtwork;
  final Widget? statsFooter;

  @override
  Widget build(BuildContext context) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: YbColors.studioInk,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        caption.toUpperCase(),
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.45,
                          color: YbColors.brand400,
                        ),
                      ),
                    ),
                    ?statusBadge,
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.6,
                    color: Colors.white,
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    subtitle!,
                    style: const TextStyle(
                      fontSize: 13.5,
                      color: Color(0xFFD5E3DF),
                    ),
                  ),
                ],
                if (statsFooter != null)
                  Container(
                    margin: const EdgeInsets.only(top: 16),
                    padding: const EdgeInsets.only(top: 14, bottom: 18),
                    decoration: const BoxDecoration(
                      border: Border(top: BorderSide(color: Color(0x3BFFFFFF))),
                    ),
                    child: statsFooter,
                  ) else if (ctaLabel != null) ...[
                  const SizedBox(height: 14),
                  YbPrimaryButton(
                    label: ctaLabel!,
                    trailingIcon: ctaIcon ?? Icons.arrow_forward_rounded,
                    onPressed: onCtaPressed,
                  ),
                  SizedBox(height: showArtwork ? 8 : 18),
                ] else ...[
                  SizedBox(height: showArtwork ? 8 : 18),
                ],
              ],
            ),
          ),
          if (showArtwork && statsFooter == null) const YbHeroArtwork(height: 92),
        ],
      ),
    );
  }
}

/// Hairline-separated destination row (`DestinationRow`) with 42x42 icon tile
/// or bus number badge, wrapping text, selected state, and trailing cue.
class YbDestinationRow extends StatelessWidget {
  const YbDestinationRow({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.busBadgeText,
    this.selected = false,
    this.disabled = false,
    this.trailingTag,
    this.trailingBadge,
    this.showDivider = true,
    this.onTap,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final String? busBadgeText;
  final bool selected;
  final bool disabled;
  final String? trailingTag;
  final Widget? trailingBadge;
  final bool showDivider;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final effectiveOnTap = disabled ? null : onTap;
    return Semantics(
      button: effectiveOnTap != null,
      selected: selected,
      enabled: !disabled,
      label: subtitle != null && subtitle!.isNotEmpty ? '$title, $subtitle' : title,
      child: Opacity(
        opacity: disabled ? 0.48 : 1.0,
        child: Material(
          color: selected ? YbColors.studioPaleGold : Colors.transparent,
          borderRadius: selected ? BorderRadius.circular(10) : BorderRadius.zero,
          child: InkWell(
            onTap: effectiveOnTap,
            borderRadius: selected ? BorderRadius.circular(10) : BorderRadius.zero,
            child: Container(
              constraints: const BoxConstraints(minHeight: 65),
              padding: EdgeInsets.symmetric(
                horizontal: selected ? 10 : 2,
                vertical: 12,
              ),
              decoration: BoxDecoration(
                border: showDivider && !selected
                    ? const Border(bottom: BorderSide(color: YbColors.studioLine))
                    : null,
              ),
              child: Row(
                children: [
                  if (busBadgeText != null)
                    Container(
                      constraints: const BoxConstraints(minWidth: 48, minHeight: 42),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      decoration: BoxDecoration(
                        color: YbColors.studioPaleGold,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        busBadgeText!,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: YbColors.studioInk,
                        ),
                      ),
                    )
                  else
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: YbColors.studioTile,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        icon ?? Icons.directions_bus_outlined,
                        size: 20,
                        color: YbColors.studioInk,
                      ),
                    ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: YbColors.studioInk,
                          ),
                        ),
                        if (subtitle != null && subtitle!.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            subtitle!,
                            style: const TextStyle(
                              fontSize: 13,
                              color: YbColors.studioSub,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (trailingTag != null && trailingTag!.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Text(
                      trailingTag!,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: YbColors.studioAssignedText,
                      ),
                    ),
                  ],
                  if (trailingBadge != null) ...[
                    const SizedBox(width: 8),
                    trailingBadge!,
                  ],
                  const SizedBox(width: 6),
                  Icon(
                    selected ? Icons.check_rounded : Icons.chevron_right_rounded,
                    size: 20,
                    color: selected ? YbColors.studioInk : YbColors.studioSub,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Calm status hint or visible exception banner (`TrackingStatus`).
class YbTrackingStatusBanner extends StatelessWidget {
  const YbTrackingStatusBanner({
    super.key,
    required this.message,
    this.title,
    this.isWarning = false,
    this.icon,
    this.actionLabel,
    this.onAction,
  });

  final String? title;
  final String message;
  final bool isWarning;
  final IconData? icon;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final bg = isWarning ? YbColors.studioWarnBg : YbColors.studioHintBg;
    final fg = isWarning ? YbColors.studioWarnText : YbColors.studioHintText;
    return Semantics(
      liveRegion: isWarning,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            if (icon != null) ...[
              Icon(icon, size: 18, color: fg),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (title != null && title!.isNotEmpty) ...[
                    Text(
                      title!,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: fg,
                      ),
                    ),
                    const SizedBox(height: 2),
                  ],
                  Text(
                    message,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      height: 1.35,
                      color: fg,
                    ),
                  ),
                ],
              ),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(width: 8),
              TextButton(
                onPressed: onAction,
                style: TextButton.styleFrom(
                  foregroundColor: fg,
                  minimumSize: const Size(48, 40),
                ),
                child: Text(
                  actionLabel!,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
