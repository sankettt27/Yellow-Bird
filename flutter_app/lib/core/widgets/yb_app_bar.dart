import 'package:material_ui/material_ui.dart';
import '../models/domain_models.dart';
import '../theme/yb_colors.dart';

/// Top bar matching `MobileLayout.tsx` (`YbBrandMark`, workspace label, profile chip).
class YbAppBar extends StatelessWidget implements PreferredSizeWidget {
  const YbAppBar({
    super.key,
    required this.workspaceTitle,
    this.user,
    this.onProfileTap,
  });

  final String workspaceTitle;
  final AppUser? user;
  final VoidCallback? onProfileTap;

  @override
  Size get preferredSize => const Size.fromHeight(60);

  @override
  Widget build(BuildContext context) {
    final firstName = user?.fullName.trim().split(RegExp(r'\s+')).first ?? '';
    return Container(
      decoration: const BoxDecoration(
        color: YbColors.studioSurface,
        border: Border(bottom: BorderSide(color: YbColors.studioLine)),
      ),
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 60,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: YbColors.brand400,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.directions_bus_rounded,
                    color: YbColors.studioInk,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'SKH TRANSIT',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.6,
                          color: YbColors.studioInk,
                        ),
                      ),
                      Text(
                        workspaceTitle,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: YbColors.studioSub,
                        ),
                      ),
                    ],
                  ),
                ),
                if (user != null)
                  Semantics(
                    button: true,
                    label: 'Open profile and settings',
                    child: InkWell(
                      onTap: onProfileTap,
                      borderRadius: BorderRadius.circular(999),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 40),
                        padding: const EdgeInsets.fromLTRB(4, 4, 10, 4),
                        decoration: BoxDecoration(
                          color: YbColors.studioField,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: YbColors.studioLine),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircleAvatar(
                              radius: 16,
                              backgroundColor: YbColors.sagePill,
                              child: Text(
                                user!.initials,
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: YbColors.inkPrimary,
                                ),
                              ),
                            ),
                            if (firstName.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 96),
                                child: Text(
                                  firstName,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: YbColors.inkPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
