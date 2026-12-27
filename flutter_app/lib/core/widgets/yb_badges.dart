import 'package:material_ui/material_ui.dart';
import '../models/domain_models.dart';
import '../theme/yb_colors.dart';
import '../theme/yb_spacing.dart';

enum YbBadgeTone { neutral, gold, success, warning, danger, info, forest }

class _ToneColors {
  const _ToneColors({required this.bg, required this.fg, required this.border});

  final Color bg;
  final Color fg;
  final Color border;
}

_ToneColors _resolveTone(YbBadgeTone tone) {
  switch (tone) {
    case YbBadgeTone.gold:
      return const _ToneColors(bg: YbColors.studioPaleGold, fg: YbColors.studioInk, border: YbColors.brand300);
    case YbBadgeTone.success:
      return const _ToneColors(bg: YbColors.studioLiveBg, fg: YbColors.studioLiveText, border: YbColors.successBorder);
    case YbBadgeTone.warning:
      return const _ToneColors(bg: YbColors.studioWarnBg, fg: YbColors.studioWarnText, border: YbColors.warningBorder);
    case YbBadgeTone.danger:
      return const _ToneColors(bg: YbColors.studioDangerBg, fg: YbColors.studioDangerText, border: YbColors.errorBorder);
    case YbBadgeTone.info:
      return const _ToneColors(bg: YbColors.infoBg, fg: YbColors.infoText, border: YbColors.infoBorder);
    case YbBadgeTone.forest:
      return const _ToneColors(bg: YbColors.studioHintBg, fg: YbColors.studioInk, border: YbColors.studioLine);
    case YbBadgeTone.neutral:
      return const _ToneColors(bg: YbColors.studioTile, fg: YbColors.studioSub, border: YbColors.studioLine);
  }
}

/// Compact pill status badge shared across trip cards, stop timelines, and telemetry bars.
class YbStatusPill extends StatelessWidget {
  const YbStatusPill({
    super.key,
    required this.label,
    this.tone = YbBadgeTone.neutral,
    this.icon,
    this.leadingDot = false,
  });

  final String label;
  final YbBadgeTone tone;
  final IconData? icon;
  final bool leadingDot;

  @override
  Widget build(BuildContext context) {
    final palette = _resolveTone(tone);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: palette.bg,
        borderRadius: BorderRadius.circular(YbSpacing.radiusPill),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (leadingDot) ...[
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: palette.fg, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
          ] else if (icon != null) ...[
            Icon(icon, size: 13, color: palette.fg),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: palette.fg,
              letterSpacing: 0.2,
            ),
          ),
        ],
      ),
    );
  }
}

/// Bidirectional trip direction pill (`HOME_TO_COLLEGE` / `COLLEGE_TO_HOME`).
class YbDirectionBadge extends StatelessWidget {
  const YbDirectionBadge({super.key, required this.direction});

  final TripDirection direction;

  @override
  Widget build(BuildContext context) {
    final isOutbound = direction == TripDirection.homeToCollege;
    return YbStatusPill(
      label: direction.label,
      tone: isOutbound ? YbBadgeTone.gold : YbBadgeTone.forest,
      icon: isOutbound ? Icons.east_rounded : Icons.west_rounded,
    );
  }
}

/// Per-stop progress badge matching `StopStatus` timeline semantics.
class YbStopStatusBadge extends StatelessWidget {
  const YbStopStatusBadge({super.key, required this.status});

  final StopStatus status;

  @override
  Widget build(BuildContext context) {
    final tone = switch (status) {
      StopStatus.upcoming => YbBadgeTone.neutral,
      StopStatus.arriving => YbBadgeTone.gold,
      StopStatus.atStop => YbBadgeTone.info,
      StopStatus.covered => YbBadgeTone.success,
      StopStatus.missed => YbBadgeTone.danger,
      StopStatus.destination => YbBadgeTone.forest,
    };
    return YbStatusPill(label: status.label, tone: tone);
  }
}

/// Maps [TelemetryHealth] to a unified pill badge.
class YbTelemetryBadge extends StatelessWidget {
  const YbTelemetryBadge({super.key, required this.health});

  final TelemetryHealth health;

  @override
  Widget build(BuildContext context) {
    final tone = switch (health) {
      TelemetryHealth.live => YbBadgeTone.success,
      TelemetryHealth.gpsLost => YbBadgeTone.warning,
      TelemetryHealth.offline => YbBadgeTone.warning,
      TelemetryHealth.interrupted => YbBadgeTone.danger,
      TelemetryHealth.ended => YbBadgeTone.neutral,
    };
    return YbStatusPill(label: health.label, tone: tone, leadingDot: true);
  }
}
