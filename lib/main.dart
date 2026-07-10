import 'package:flutter/material.dart';

import 'screens/history.dart';
import 'screens/home.dart';
import 'screens/settings.dart';
import 'screens/statistics.dart';
import 'theme/app_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const DieselDuselApp());
}

class DieselDuselApp extends StatelessWidget {
  const DieselDuselApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'DieselDusel',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: ThemeMode.dark,
      home: const MainShell(),
    );
  }
}

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _currentIndex = 0;
  int _dataRevision = 0;

  void _notifyDataChanged() {
    if (!mounted) return;
    setState(() => _dataRevision++);
  }

  List<Widget> get _pages => [
    HomeScreen(
      revision: _dataRevision,
      isActive: _currentIndex == 0,
      onDataChanged: _notifyDataChanged,
    ),
    HistoryScreen(revision: _dataRevision, onDataChanged: _notifyDataChanged),
    StatisticsScreen(revision: _dataRevision),
    SettingsScreen(
      isActive: _currentIndex == 3,
      onDataChanged: _notifyDataChanged,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _currentIndex == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _currentIndex != 0) {
          setState(() => _currentIndex = 0);
        }
      },
      child: Scaffold(
        body: IndexedStack(index: _currentIndex, children: _pages),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _currentIndex,
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          onDestinationSelected: (index) {
            if (index != _currentIndex) setState(() => _currentIndex = index);
          },
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.space_dashboard_outlined),
              selectedIcon: Icon(Icons.space_dashboard_rounded),
              label: 'Übersicht',
            ),
            NavigationDestination(
              icon: Icon(Icons.route_outlined),
              selectedIcon: Icon(Icons.route_rounded),
              label: 'Fahrten',
            ),
            NavigationDestination(
              icon: Icon(Icons.insights_outlined),
              selectedIcon: Icon(Icons.insights_rounded),
              label: 'Statistik',
            ),
            NavigationDestination(
              icon: Icon(Icons.tune_outlined),
              selectedIcon: Icon(Icons.tune_rounded),
              label: 'Einstellungen',
            ),
          ],
        ),
      ),
    );
  }
}
