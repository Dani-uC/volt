import 'package:material_ui/material_ui.dart';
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

  static const List<NavigationDestination> _destinations = [
    NavigationDestination(
      icon: Icon(Icons.route_outlined),
      selectedIcon: Icon(Icons.route_rounded),
      label: 'Learn',
    ),
    NavigationDestination(
      icon: Icon(Icons.science_outlined),
      selectedIcon: Icon(Icons.science_rounded),
      label: 'Lab',
    ),
    NavigationDestination(
      icon: Icon(Icons.forum_outlined),
      selectedIcon: Icon(Icons.forum_rounded),
      label: 'Community',
    ),
    NavigationDestination(
      icon: Icon(Icons.person_outline_rounded),
      selectedIcon: Icon(Icons.person_rounded),
      label: 'Profile',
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
        destinations: _destinations,
        onDestinationSelected: (index) => setState(() => _index = index),
      ),
    );
  }
}
