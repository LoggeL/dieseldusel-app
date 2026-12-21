import 'package:flutter/material.dart';

import 'models/logbook.dart';
import 'screens/history.dart';
import 'screens/home.dart';
import 'screens/settings.dart';
import 'screens/statistics.dart';
import 'services/fuel_log_repository.dart';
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
  const MainShell({super.key, this.repository});

  final FuelLogRepository? repository;

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  late final _repository = widget.repository ?? FuelLogRepository();
  final _scanSettings = GlobalKey();
  final _backups = GlobalKey();
  Logbook _book = Logbook.loading();
  int _currentIndex = 0;
  int _readNumber = 0;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    // A slow pull-to-refresh must not undo the result of a later save.
    final request = ++_readNumber;
    Logbook next;
    try {
      next = Logbook(await _repository.getAllLogs());
    } catch (_) {
      next = Logbook.failed();
    }
    if (mounted && request == _readNumber) setState(() => _book = next);
  }

  void _openSettings(GlobalKey section) {
    setState(() => _currentIndex = 3);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final anchor = section.currentContext;
      if (anchor != null && _currentIndex == 3) {
        Scrollable.ensureVisible(anchor, alignment: 0.1);
      }
    });
  }

  List<Widget> get _pages => [
    HomeScreen(
      book: _book,
      repository: _repository,
      isActive: _currentIndex == 0,
      onOpenSettings: () => _openSettings(_scanSettings),
      onOpenImport: () => _openSettings(_backups),
      onRefresh: _refresh,
    ),
    HistoryScreen(book: _book, onRefresh: _refresh, repository: _repository),
    StatisticsScreen(book: _book, onRefresh: _refresh),
    SettingsScreen(
      isActive: _currentIndex == 3,
      scanSettingsKey: _scanSettings,
      backupKey: _backups,
      repository: _repository,
      book: _book,
      onRefresh: _refresh,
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
          labelBehavior:
              MediaQuery.sizeOf(context).width < 380 ||
                  MediaQuery.textScalerOf(context).scale(12) > 14
              ? NavigationDestinationLabelBehavior.onlyShowSelected
              : NavigationDestinationLabelBehavior.alwaysShow,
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
