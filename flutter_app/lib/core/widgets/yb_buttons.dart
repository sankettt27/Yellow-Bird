import 'package:material_ui/material_ui.dart';
import '../theme/yb_colors.dart';
import '../theme/yb_spacing.dart';

/// Shared button variant helper with consistent 48dp+ touch targets and busy spinner.
class _YbBaseButton extends StatelessWidget {
  const _YbBaseButton({
    required this.label,
    required this.onPressed,
    required this.backgroundColor,
    required this.foregroundColor,
    this.icon,
    this.trailingIcon,
    this.isLoading = false,
    this.fullWidth = true,
  });

  final String label;
  final VoidCallback? onPressed;
  final Color backgroundColor;
  final Color foregroundColor;
  final IconData? icon;
  final IconData? trailingIcon;
  final bool isLoading;
  final bool fullWidth;

  @override
  Widget build(BuildContext context) {
    final effectiveOnPressed = isLoading ? null : onPressed;
    final child = isLoading
        ? SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2.2,
              valueColor: AlwaysStoppedAnimation<Color>(foregroundColor),
            ),
          )
        : Row(
            mainAxisSize: fullWidth ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 18, color: foregroundColor),
                const SizedBox(width: YbSpacing.sm),
              ],
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: foregroundColor,
                  ),
                ),
              ),
              if (trailingIcon != null) ...[
                const SizedBox(width: YbSpacing.sm),
                Icon(trailingIcon, size: 18, color: foregroundColor),
              ],
            ],
          );

    return SizedBox(
      width: fullWidth ? double.infinity : null,
      height: 52,
      child: Material(
        color: effectiveOnPressed == null
            ? backgroundColor.withValues(alpha: 0.48)
            : backgroundColor,
        borderRadius: BorderRadius.circular(13),
        child: InkWell(
          onTap: effectiveOnPressed,
          borderRadius: BorderRadius.circular(13),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: YbSpacing.lg),
            alignment: Alignment.center,
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Primary action button (`#F7C948` gold with `#162F2B` ink) used inside authenticated portals.
class YbPrimaryButton extends StatelessWidget {
  const YbPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.trailingIcon,
    this.isLoading = false,
    this.fullWidth = true,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final IconData? trailingIcon;
  final bool isLoading;
  final bool fullWidth;

  @override
  Widget build(BuildContext context) {
    return _YbBaseButton(
      label: label,
      onPressed: onPressed,
      backgroundColor: YbColors.brand400,
      foregroundColor: YbColors.studioInk,
      icon: icon,
      trailingIcon: trailingIcon,
      isLoading: isLoading,
      fullWidth: fullWidth,
    );
  }
}

/// Secondary muted-surface action button (`#EEF2EE` with `#162F2B` ink).
class YbSecondaryButton extends StatelessWidget {
  const YbSecondaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.isLoading = false,
    this.fullWidth = true,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool isLoading;
  final bool fullWidth;

  @override
  Widget build(BuildContext context) {
    return _YbBaseButton(
      label: label,
      onPressed: onPressed,
      backgroundColor: YbColors.studioButtonAlt,
      foregroundColor: YbColors.studioInk,
      icon: icon,
      isLoading: isLoading,
      fullWidth: fullWidth,
    );
  }
}

/// Destructive / End Trip button (`#FFF0EB` with `#983414` text).
class YbDestructiveButton extends StatelessWidget {
  const YbDestructiveButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.isLoading = false,
    this.fullWidth = true,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool isLoading;
  final bool fullWidth;

  @override
  Widget build(BuildContext context) {
    return _YbBaseButton(
      label: label,
      onPressed: onPressed,
      backgroundColor: YbColors.studioDangerBg,
      foregroundColor: YbColors.studioDangerText,
      icon: icon,
      isLoading: isLoading,
      fullWidth: fullWidth,
    );
  }
}
