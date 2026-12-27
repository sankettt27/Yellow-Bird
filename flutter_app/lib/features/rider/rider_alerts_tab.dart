import 'package:material_ui/material_ui.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme/yb_colors.dart';
import '../../core/theme/yb_spacing.dart';
import '../../core/widgets/yb_widgets.dart';
import 'rider_controller.dart';

/// Shared `Alerts` tab for `STUDENT` and `STAFF` displaying verified trip &
/// operational notifications (`trip_started`, `bus_near_stop`, `trip_ended`, etc.)
/// with All / Unread filtering and mark-read actions (`ParentAlertsPage.tsx` parity).
class RiderAlertsTab extends StatefulWidget {
  const RiderAlertsTab({
    super.key,
    required this.controller,
    this.onOpenTripById,
  });

  final RiderController controller;
  final ValueChanged<String>? onOpenTripById;

  @override
  State<RiderAlertsTab> createState() => _RiderAlertsTabState();
}

class _RiderAlertsTabState extends State<RiderAlertsTab> {
  bool _unreadOnly = false;

  @override
  Widget build(BuildContext context) {
    final all = widget.controller.notifications;
    final visible = _unreadOnly
        ? all.where((n) => !n.isRead).toList(growable: false)
        : all;
    final hasUnread = all.any((n) => !n.isRead);

    return ListView(
      padding: YbSpacing.screenPadding,
      children: [
        YbSectionHeader(
          title: 'Trip Alerts',
          trailing: hasUnread
              ? TextButton.icon(
                  onPressed: widget.controller.markAllNotificationsRead,
                  icon: const Icon(Icons.done_all_rounded, size: 17),
                  label: const Text('Mark all read'),
                )
              : null,
        ),
        const SizedBox(height: YbSpacing.sm),
        YbSegmentedFilter<bool>(
          selected: _unreadOnly,
          onChanged: (next) => setState(() => _unreadOnly = next),
          options: [
            YbSegmentOption(value: false, label: 'All (${all.length})'),
            YbSegmentOption(
              value: true,
              label: 'Unread (${widget.controller.unreadNotificationCount})',
            ),
          ],
        ),
        const SizedBox(height: YbSpacing.md),
        if (visible.isEmpty)
          YbStateView(
            kind: YbViewStateKind.empty,
            title: _unreadOnly ? 'No Unread Alerts' : 'No Alerts Yet',
            message: _unreadOnly ? 'All caught up.' : 'Trip alerts appear here.',
          )
        else
          Column(
            children: visible.map((item) {
              return Padding(
                padding: const EdgeInsets.only(bottom: YbSpacing.sm),
                child: _AlertCard(
                  item: item,
                  onTap: () {
                    if (!item.isRead) {
                      void _ = widget.controller.markNotificationRead(item.id);
                    }
                    if (item.tripId != null &&
                        item.tripId!.isNotEmpty &&
                        widget.onOpenTripById != null) {
                      widget.onOpenTripById!(item.tripId!);
                    }
                  },
                ),
              );
            }).toList(growable: false),
          ),
      ],
    );
  }
}

class _AlertCard extends StatelessWidget {
  const _AlertCard({required this.item, required this.onTap});

  final RiderNotificationItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (icon, iconColor, iconBg) = switch (item.type) {
      'trip_started' => (Icons.navigation_rounded, YbColors.successText, YbColors.successBg),
      'trip_ended' => (Icons.check_circle_outline_rounded, YbColors.inkPrimary, YbColors.sagePill),
      'bus_near_stop' => (Icons.directions_bus_rounded, YbColors.warningText, YbColors.warningBg),
      'bus_delayed' || 'emergency' => (Icons.warning_amber_rounded, YbColors.errorText, YbColors.errorBg),
      _ => (Icons.notifications_none_rounded, YbColors.infoText, YbColors.infoBg),
    };

    return YbCard(
      onTap: onTap,
      backgroundColor: item.isRead ? YbColors.surfaceCard : YbColors.brand50,
      borderColor: item.isRead ? YbColors.borderWarm : YbColors.brand300,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: iconBg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: iconColor, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        item.title,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: YbColors.inkPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _timeAgo(item.createdAt),
                      style: const TextStyle(fontSize: 11, color: YbColors.inkMuted),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  item.message,
                  style: const TextStyle(fontSize: 12.5, color: YbColors.inkSecondary),
                ),
                if (!item.isRead) ...[
                  const SizedBox(height: 6),
                  const YbStatusPill(label: 'Unread', tone: YbBadgeTone.gold),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _timeAgo(DateTime dt) {
    final diff = DateTime.now().toUtc().difference(dt.toUtc());
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }
}
