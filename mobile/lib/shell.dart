import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'features/together/activity.dart';
import 'seuil.dart';

/// Navigation principale : Accueil, Explorer, Assistant IA, Planning, Profil.
/// Barre en bas de l'écran (utilisation à une main), libellés toujours visibles.
class AppShell extends ConsumerWidget {
  final StatefulNavigationShell shell;
  const AppShell({super.key, required this.shell});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(seuilProvider)) {
      final large = MediaQuery.textScalerOf(context).scale(14) >= 21;
      return Scaffold(
        body: shell,
        bottomNavigationBar: NavigationBar(
          selectedIndex: shell.currentIndex,
          onDestinationSelected: (index) => shell.goBranch(index, initialLocation: index == shell.currentIndex),
          destinations: [
            NavigationDestination(icon: const Icon(Icons.home_outlined), selectedIcon: const Icon(Icons.home_rounded), label: large ? 'Accueil' : 'Aujourd’hui'),
            const NavigationDestination(icon: Icon(Icons.calendar_today_outlined), selectedIcon: Icon(Icons.calendar_month_rounded), label: 'Sorties'),
            const NavigationDestination(icon: Icon(Icons.person_outline_rounded), selectedIcon: Icon(Icons.person_rounded), label: 'Moi'),
          ],
        ),
      );
    }
    // Messages Together non lus : la carte Together est sur l'Accueil, le compteur doit donc se voir depuis les autres onglets.
    final unread = ref.watch(togetherActivityProvider.select((a) => a?.unreadMessages ?? 0));
    Widget home(IconData icon) => unread == 0 ? Icon(icon) : Badge(
      label: Text(unread > 99 ? '99+' : '$unread', semanticsLabel: '$unread ${unread > 1 ? 'messages non lus' : 'message non lu'} dans Together'),
      child: Icon(icon),
    );
    return Scaffold(
      body: shell,
      extendBody: false,
      bottomNavigationBar: NavigationBar(
        selectedIndex: shell.currentIndex,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        onDestinationSelected: (i) => shell.goBranch(i, initialLocation: i == shell.currentIndex),
        destinations: [
          NavigationDestination(icon: home(Icons.home_outlined), selectedIcon: home(Icons.home_rounded), label: 'Accueil'),
          const NavigationDestination(icon: Icon(Icons.explore_outlined), selectedIcon: Icon(Icons.explore_rounded), label: 'Explorer'),
          const NavigationDestination(icon: Icon(Icons.auto_awesome_outlined), selectedIcon: Icon(Icons.auto_awesome_rounded), label: 'Copilot'),
          const NavigationDestination(icon: Icon(Icons.calendar_month_outlined), selectedIcon: Icon(Icons.calendar_month_rounded), label: 'Planning'),
          const NavigationDestination(icon: Icon(Icons.person_outline_rounded), selectedIcon: Icon(Icons.person_rounded), label: 'Profil'),
        ],
      ),
    );
  }
}
