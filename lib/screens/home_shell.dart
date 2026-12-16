import 'package:material_ui/material_ui.dart';
import '../l10n/app_localizations.dart';
import 'path_screen.dart';
import 'lab_screen.dart';
import '../community/community_hub_screen.dart';
import 'profile_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  // Not const: Profile is told when it is the visible tab, so it can refetch
  // XP, streak and badges every time the learner opens it (the tabs stay
  // alive in the IndexedStack, so they would otherwise keep their first load).
  List<Widget> get _screens => [
    PathScreen(active: _index == 0),
    const LabScreen(),
    const CommunityHubScreen(),
    ProfileScreen(active: _index == 3),
  ];

  List<NavigationDestination> _destinations(AppLocalizations l10n) => [
    NavigationDestination(
      icon: const Icon(Icons.route_outlined),
      selectedIcon: const Icon(Icons.route_rounded),
      label: l10n.navLearn,
    ),
    NavigationDestination(
      icon: const Icon(Icons.science_outlined),
      selectedIcon: const Icon(Icons.science_rounded),
      label: l10n.navLab,
    ),
    NavigationDestination(
      icon: const Icon(Icons.forum_outlined),
      selectedIcon: const Icon(Icons.forum_rounded),
      label: l10n.navCommunity,
    ),
    NavigationDestination(
      icon: const Icon(Icons.person_outline_rounded),
      selectedIcon: const Icon(Icons.person_rounded),
      label: l10n.navProfile,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: IndexedStack(index: _index, children: _screens),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        destinations: _destinations(AppLocalizations.of(context)),
        onDestinationSelected: (index) => setState(() => _index = index),
      ),
    );
  }
}
