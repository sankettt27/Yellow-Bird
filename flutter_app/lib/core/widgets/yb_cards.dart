import 'package:material_ui/material_ui.dart';
import '../theme/yb_colors.dart';
import '../theme/yb_spacing.dart';

/// Standard elevated warm-bordered YellowBird container card.
class YbCard extends StatelessWidget {
  const YbCard({
    super.key,
    required this.child,
    this.padding = YbSpacing.cardPadding,
    this.onTap,
    this.backgroundColor = YbColors.surfaceCard,
    this.borderColor = YbColors.borderWarm,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final Color backgroundColor;
  final Color borderColor;

  @override
  Widget build(BuildContext context) {
    final decoration = BoxDecoration(
      color: backgroundColor,
      borderRadius: BorderRadius.circular(YbSpacing.radiusLg),
      border: Border.all(color: borderColor),
      boxShadow: const [
        BoxShadow(
          color: Color(0x0F35433B),
          blurRadius: 10,
          offset: Offset(0, 2),
        ),
      ],
    );

    if (onTap == null) {
      return Container(decoration: decoration, padding: padding, child: child);
    }
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(YbSpacing.radiusLg),
        child: Container(decoration: decoration, padding: padding, child: child),
      ),
    );
  }
}

/// Key-value metadata row matching `DriverBusTab` / `ParentTripPanel`.
class YbInfoRow extends StatelessWidget {
  const YbInfoRow({
    super.key,
    required this.label,
    required this.value,
    this.icon,
    this.showDivider = true,
  });

  final String label;
  final String value;
  final IconData? icon;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 11),
      decoration: showDivider
          ? const BoxDecoration(
              border: Border(bottom: BorderSide(color: YbColors.borderWarm, width: 0.8)),
            )
          : null,
      child: Row(
        children: [
          if (icon != null) ...[
            Icon(icon, size: 16, color: YbColors.inkMuted),
            const SizedBox(width: 8),
          ],
          Text(
            label,
            style: const TextStyle(fontSize: 13, color: YbColors.inkMuted, fontWeight: FontWeight.w500),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value.isEmpty ? '—' : value,
              textAlign: TextAlign.end,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                color: YbColors.inkPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Consistent section heading with optional right-aligned action link.
class YbSectionHeader extends StatelessWidget {
  const YbSectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(subtitle!, style: Theme.of(context).textTheme.bodySmall),
              ],
            ],
          ),
        ),
        ?trailing,
      ],
    );
  }
}
