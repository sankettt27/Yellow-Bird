import 'package:material_ui/material_ui.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme/yb_colors.dart';
import '../../core/theme/yb_spacing.dart';
import '../../core/widgets/yb_widgets.dart';
import 'operator_controller.dart';

/// Shared `Passengers` manifest tab for `BUS_COORDINATOR` and `DRIVER`.
/// Preserves `DriverPassengersTab` roster cards and direction-aware stop emphasis.
class OperatorPassengersTab extends StatefulWidget {
  const OperatorPassengersTab({super.key, required this.controller});

  final OperatorController controller;

  @override
  State<OperatorPassengersTab> createState() => _OperatorPassengersTabState();
}

class _OperatorPassengersTabState extends State<OperatorPassengersTab> {
  String _search = '';

  String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) return 'ST';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return '${parts.first[0]}${parts[1][0]}'.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final bus = controller.selectedBus ?? controller.workspace?.assignedBus;
    final passengers = controller.passengers;
    final q = _search.trim().toLowerCase();
    final filtered = q.isEmpty
        ? passengers
        : passengers
            .where(
              (p) =>
                  p.studentName.toLowerCase().contains(q) ||
                  (p.pickupStopName ?? '').toLowerCase().contains(q) ||
                  (p.dropStopName ?? '').toLowerCase().contains(q) ||
                  (p.parentName ?? '').toLowerCase().contains(q),
            )
            .toList(growable: false);
    final direction = controller.activeTrip?.direction ?? controller.selectedDirection;

    return RefreshIndicator(
      onRefresh: controller.loadWorkspace,
      child: ListView(
        padding: YbSpacing.screenPadding,
        children: [
          YbSectionHeader(
            title: 'Riders',
            subtitle: bus?.busNumber,
            trailing: YbStatusPill(
              label: '${passengers.length} riders',
              tone: YbBadgeTone.gold,
            ),
          ),
          const SizedBox(height: YbSpacing.sm),
          if (passengers.isNotEmpty) ...[
            TextField(
              onChanged: (v) => setState(() => _search = v),
              decoration: InputDecoration(
                hintText: 'Search rider, stop, or contact',
                isDense: true,
                prefixIcon: const Icon(Icons.search_rounded, size: 18, color: YbColors.inkMuted),
                filled: true,
                fillColor: Colors.white,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(YbSpacing.radiusMd),
                  borderSide: const BorderSide(color: YbColors.borderWarm),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(YbSpacing.radiusMd),
                  borderSide: const BorderSide(color: YbColors.borderWarm),
                ),
              ),
            ),
            const SizedBox(height: YbSpacing.md),
          ],
          if (controller.isLoading && controller.workspace == null)
            const YbStateView(
              kind: YbViewStateKind.loading,
              title: 'Loading Riders',
              message: 'Fetching assigned riders and pickup/drop stops...',
            )
          else if (controller.loadError != null && controller.workspace == null)
            YbStateView(
              kind: YbViewStateKind.error,
              title: 'Unable to Load Riders',
              message: controller.loadError!,
              actionLabel: 'Retry',
              onAction: controller.loadWorkspace,
            )
          else if (bus == null)
            const YbStateView(
              kind: YbViewStateKind.empty,
              title: 'No Bus Assigned',
              message: 'Contact your admin to assign a bus.',
            )
          else if (passengers.isEmpty)
            const YbStateView(
              kind: YbViewStateKind.empty,
              title: 'No Assigned Riders',
              message: 'Assigned students and staff will appear here.',
            )
          else if (filtered.isEmpty)
            const YbStateView(
              kind: YbViewStateKind.empty,
              title: 'No Matching Riders',
              message: 'Try another student name, stop, or contact.',
            )
          else
            Column(
              children: filtered.map((passenger) {
                final primaryStop = direction == TripDirection.homeToCollege
                    ? (passenger.pickupStopName ?? passenger.dropStopName)
                    : (passenger.dropStopName ?? passenger.pickupStopName);
                final stopLabel = direction == TripDirection.homeToCollege ? 'Pickup Stop' : 'Drop Stop';

                return Padding(
                  padding: const EdgeInsets.only(bottom: YbSpacing.sm),
                  child: YbCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 38,
                              height: 38,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: YbColors.brand100,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                _initials(passenger.studentName),
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w800,
                                  color: YbColors.brand800,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    passenger.studentName,
                                    style: const TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w800,
                                      color: YbColors.inkPrimary,
                                    ),
                                  ),
                                  if (passenger.classBadge != null)
                                    Text(
                                      passenger.classBadge!,
                                      style: const TextStyle(fontSize: 11.5, color: YbColors.inkMuted),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Guardian / Contact',
                                    style: TextStyle(fontSize: 10.5, color: YbColors.inkMuted),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    passenger.parentName ?? '—',
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: YbColors.inkPrimary,
                                    ),
                                  ),
                                  if (passenger.parentPhone != null && passenger.parentPhone!.isNotEmpty)
                                    Text(
                                      passenger.parentPhone!,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        color: YbColors.successText,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  stopLabel,
                                  style: const TextStyle(fontSize: 10.5, color: YbColors.inkMuted),
                                ),
                                const SizedBox(height: 2),
                                YbStatusPill(
                                  label: primaryStop ?? 'Unassigned',
                                  tone: primaryStop != null ? YbBadgeTone.success : YbBadgeTone.neutral,
                                  icon: Icons.location_on_outlined,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(growable: false),
            ),
        ],
      ),
    );
  }
}
