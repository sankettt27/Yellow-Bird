import 'package:material_ui/material_ui.dart';
import '../theme/yb_colors.dart';
import '../theme/yb_spacing.dart';

/// Search bar used by Student/Staff portals to filter active buses by bus number or route name.
class YbSearchField extends StatelessWidget {
  const YbSearchField({
    super.key,
    required this.controller,
    this.hintText = 'Search bus number or route name…',
    this.onChanged,
    this.onClear,
  });

  final TextEditingController controller;
  final String hintText;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      onChanged: onChanged,
      textInputAction: TextInputAction.search,
      style: const TextStyle(fontSize: 14, color: YbColors.inkPrimary, fontWeight: FontWeight.w500),
      decoration: InputDecoration(
        hintText: hintText,
        prefixIcon: const Icon(Icons.search_rounded, color: YbColors.inkMuted, size: 20),
        suffixIcon: controller.text.isNotEmpty
            ? IconButton(
                tooltip: 'Clear search',
                onPressed: () {
                  controller.clear();
                  onClear?.call();
                  onChanged?.call('');
                },
                icon: const Icon(Icons.close_rounded, color: YbColors.inkMuted, size: 18),
              )
            : null,
        filled: true,
        fillColor: YbColors.surfaceCard,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(YbSpacing.radiusPill),
          borderSide: const BorderSide(color: YbColors.borderWarm),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(YbSpacing.radiusPill),
          borderSide: const BorderSide(color: YbColors.borderWarm),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(YbSpacing.radiusPill),
          borderSide: const BorderSide(color: YbColors.brand600, width: 1.6),
        ),
      ),
    );
  }
}
