import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'habits/day_review.dart';
import 'habits/habits_screen.dart';
import 'okr/goals_tab.dart';
import 'ui/theme.dart';
import 'ui/tokens.dart';

void main() {
  // sqflite and home_widget both reach for the binding, so make sure it is up
  // before anything touches them.
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MyApp());
}

/// The nightly review's entrypoint, run by Android's `ReviewActivity` in a
/// transparent window of its own. Named in Kotlin, so it must stay in this
/// library and keep its pragma.
@pragma('vm:entry-point')
void reviewMain() {
  WidgetsFlutterBinding.ensureInitialized();
  final day = reviewDayFrom(
      PlatformDispatcher.instance.defaultRouteName, DateTime.now());
  runApp(MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: buildAppTheme(),
    // The day travels in the platform's initial route, which the navigator
    // would otherwise try to push as a page.
    initialRoute: Navigator.defaultRouteName,
    home: DayReview(day: day, onClose: SystemNavigator.pop),
  ));
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'UdiStreaks',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      home: const RootNav(),
    );
  }
}

/// Bottom-nav shell. Habits is the home tab, being the highest-frequency
/// capture; OKR (intent + progress) is the other.
class RootNav extends StatefulWidget {
  const RootNav({super.key});

  @override
  State<RootNav> createState() => _RootNavState();
}

class _RootNavState extends State<RootNav> {
  int _index = 0;

  // The IndexedStack keeps every tab's State alive, so a write on one tab
  // never reaches its siblings' one-shot loads. Entering a tab reloads it.
  final _habitsKey = GlobalKey<HabitsScreenState>();
  final _goalsKey = GlobalKey<GoalsTabState>();

  late final _tabs = [
    HabitsScreen(key: _habitsKey, title: 'Never Miss Twice'),
    GoalsTab(key: _goalsKey),
  ];

  void _select(int i) {
    if (i == _index) return; // re-tapping the open tab: pull-to-refresh covers it
    setState(() => _index = i);
    switch (i) {
      case 0:
        _habitsKey.currentState?.reload();
      case 1:
        _goalsKey.currentState?.reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(index: _index, children: _tabs),
      // The hairline is here rather than in the theme because NavigationBar
      // takes no shape of its own.
      bottomNavigationBar: DecoratedBox(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: kHairline)),
        ),
        child: NavigationBar(
          selectedIndex: _index,
          onDestinationSelected: _select,
          destinations: const [
            NavigationDestination(
                icon: Icon(Icons.check_circle_outline),
                selectedIcon: Icon(Icons.check_circle),
                label: 'Habits'),
            NavigationDestination(
                icon: Icon(Icons.track_changes_outlined),
                selectedIcon: Icon(Icons.track_changes),
                label: 'OKR'),
          ],
        ),
      ),
    );
  }
}
