import 'package:material_ui/material_ui.dart';
import '../theme/yb_colors.dart';
import '../theme/yb_spacing.dart';
import 'yb_buttons.dart';
import 'yb_cards.dart';

enum YbViewStateKind { loading, empty, error, offline }

/// Unified state presentation for loading, empty, error, and offline scenarios (§18).
class YbStateView extends StatelessWidget {
  const YbStateView({
    super.key,
    required this.kind,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final YbViewStateKind kind;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final (icon, iconColor, iconBg) = switch (kind) {
      YbViewStateKind.loading => (Icons.sync_rounded, YbColors.brand700, YbColors.brand100),
      YbViewStateKind.empty => (Icons.directions_bus_outlined, YbColors.inkMuted, YbColors.sagePill),
      YbViewStateKind.error => (Icons.error_outline_rounded, YbColors.errorText, YbColors.errorBg),
      YbViewStateKind.offline => (Icons.wifi_off_rounded, YbColors.warningText, YbColors.warningBg),
    };

    return YbCard(
      padding: const EdgeInsets.all(YbSpacing.xxl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(color: iconBg, shape: BoxShape.circle),
            child: kind == YbViewStateKind.loading
                ? const Padding(
                    padding: EdgeInsets.all(14),
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      valueColor: AlwaysStoppedAnimation<Color>(YbColors.brand700),
                    ),
                  )
                : Icon(icon, size: 26, color: iconColor),
          ),
          const SizedBox(height: YbSpacing.md),
          Text(
            title,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: YbColors.inkMuted),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: YbSpacing.lg),
            YbPrimaryButton(
              label: actionLabel!,
              onPressed: onAction,
              fullWidth: false,
            ),
          ],
        ],
      ),
    );
  }
}
