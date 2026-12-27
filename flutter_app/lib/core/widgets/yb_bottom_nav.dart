import 'package:material_ui/material_ui.dart';
import '../theme/yb_colors.dart';

class YbNavDestination {
  const YbNavDestination({
    required this.label,
    required this.icon,
    this.badgeCount = 0,
  });

  final String label;
  final IconData icon;
  final int badgeCount;
}

/// Bottom navigation bar matching YellowBird's active top gold indicator bar
/// and rounded tinted active icon container.
class YbBottomNavBar extends StatelessWidget {
  const YbBottomNavBar({
    super.key,
    required this.destinations,
    required this.currentIndex,
    required this.onSelect,
  });

  final List<YbNavDestination> destinations;
  final int currentIndex;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return Container(
      decoration: const BoxDecoration(
        color: YbColors.studioSurface,
        border: Border(top: BorderSide(color: YbColors.studioLine)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 70,
          child: Row(
            children: List.generate(destinations.length, (index) {
              final item = destinations[index];
              final isActive = index == currentIndex;
              return Expanded(
                child: Semantics(
                  button: true,
                  selected: isActive,
                  label: item.label,
                  child: InkWell(
                    onTap: () => onSelect(index),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        AnimatedContainer(
                          duration: reduceMotion
                              ? Duration.zero
                              : const Duration(milliseconds: 150),
                          width: 56,
                          height: 29,
                          decoration: BoxDecoration(
                            color: isActive ? YbColors.brand400 : Colors.transparent,
                            borderRadius: BorderRadius.circular(40),
                          ),
                          child: Stack(
                            alignment: Alignment.center,
                            clipBehavior: Clip.none,
                            children: [
                              Icon(
                                item.icon,
                                size: 20,
                                color: isActive ? YbColors.studioInk : YbColors.studioSub,
                              ),
                              if (item.badgeCount > 0)
                                Positioned(
                                  right: 11,
                                  top: 3,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                    constraints: const BoxConstraints(minWidth: 15, minHeight: 15),
                                    decoration: BoxDecoration(
                                      color: YbColors.studioDangerText,
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    alignment: Alignment.center,
                                    child: Text(
                                      item.badgeCount > 99 ? '99+' : '${item.badgeCount}',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 9,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          item.label,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: isActive ? FontWeight.w700 : FontWeight.w600,
                            color: isActive ? YbColors.studioInk : YbColors.studioSub,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }
}
