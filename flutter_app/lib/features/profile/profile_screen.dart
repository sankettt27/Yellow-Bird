import 'package:material_ui/material_ui.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme/yb_colors.dart';
import '../../core/theme/yb_spacing.dart';
import '../../core/widgets/yb_widgets.dart';
import '../auth/auth_controller.dart';
import 'about_screen.dart';

/// Shared profile and session management tab across Operator and Rider portals.
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({
    super.key,
    required this.user,
    required this.authController,
  });

  final AppUser user;
  final AuthController authController;

  Future<void> _confirmSignOut(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          'Sign Out',
          style: TextStyle(fontWeight: FontWeight.w800, color: YbColors.inkPrimary),
        ),
        content: const Text(
          'Sign out of your SKH Transit account on this device?',
          style: TextStyle(color: YbColors.inkSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel', style: TextStyle(color: YbColors.inkMuted)),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text(
              'Sign Out',
              style: TextStyle(color: YbColors.errorText, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await authController.signOut();
    }
  }

  @override
  Widget build(BuildContext context) {
    final roleTone = user.role.isOperator ? YbBadgeTone.gold : YbBadgeTone.forest;

    return ListView(
      padding: YbSpacing.screenPadding,
      children: [
        YbCard(
          child: Row(
            children: [
              CircleAvatar(
                radius: 28,
                backgroundColor: YbColors.sagePill,
                child: Text(
                  user.initials,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: YbColors.inkPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      user.fullName,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        YbStatusPill(label: user.role.displayLabel, tone: roleTone),
                        const YbStatusPill(
                          label: 'Session Active',
                          tone: YbBadgeTone.success,
                          leadingDot: true,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: YbSpacing.md),
        YbCompartmentCard(
          title: 'Account',
          icon: Icons.badge_outlined,
          child: Column(
            children: [
              YbInfoRow(label: 'Email', value: user.email, icon: Icons.mail_outline_rounded),
              YbInfoRow(label: 'Phone', value: user.phone ?? '—', icon: Icons.phone_outlined),
              YbInfoRow(
                label: 'Role',
                value: user.role.displayLabel,
                icon: Icons.verified_user_outlined,
                showDivider: false,
              ),
            ],
          ),
        ),
        const SizedBox(height: YbSpacing.xl),
        YbDestructiveButton(
          label: 'Sign Out',
          icon: Icons.logout_rounded,
          onPressed: () => _confirmSignOut(context),
        ),
        const SizedBox(height: YbSpacing.xxl),
        Center(
          child: Semantics(
            button: true,
            label: 'About SKH Transit project and team',
            child: InkWell(
              key: const ValueKey<String>('profile_about_btn'),
              onTap: () {
                Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(builder: (_) => const AboutScreen()),
                );
              },
              borderRadius: BorderRadius.circular(YbSpacing.radiusPill),
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                decoration: BoxDecoration(
                  color: YbColors.studioField,
                  borderRadius: BorderRadius.circular(YbSpacing.radiusPill),
                  border: Border.all(color: YbColors.studioLine),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.info_outline_rounded, size: 18, color: YbColors.studioInk),
                    SizedBox(width: 8),
                    Text(
                      'About',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: YbColors.studioInk,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: YbSpacing.lg),
      ],
    );
  }
}
