import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/logbook.dart';
import '../platform/platform.dart';
import '../services/fuel_log_repository.dart';
import '../services/legacy_migration.dart';
import '../services/remote/remote_backup.dart';
import '../theme/app_theme.dart';
import '../widgets/motion.dart';
import 'data_screen.dart';
import 'history.dart';
import 'home.dart';
import 'manual_entry.dart';
import 'remote_backup_screen.dart';
import 'scan_settings.dart';
import 'settings.dart';
import 'statistics.dart';
import 'welcome.dart';

class MainShell extends StatefulWidget {
  const MainShell({super.key, this.repository, this.remote, this.migration});

  final FuelLogRepository? repository;
  final RemoteBackupService? remote;
  final MigrationReport? migration;

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  late final _repository = widget.repository ?? FuelLogRepository();
  Logbook _book = Logbook.loading();
  int _index = 0;
  int _readNumber = 0;

  /// A browser tab can miss what another tab has saved.
  AppLifecycleListener? _lifecycle;

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    if (kIsWeb) _lifecycle = AppLifecycleListener(onShow: _refresh);
    _refresh();
    final outcome = widget.migration?.outcome;
    if (outcome == MigrationOutcome.migrated ||
        outcome == MigrationOutcome.unverified) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _welcomeBack());
    }
  }

  Future<void> _welcomeBack() async {
    final setUpBackup = await Navigator.push<bool>(
      context,
      PageRouteBuilder<bool>(
        transitionDuration: Duration.zero,
        reverseTransitionDuration: AppMotion.of(context, AppMotion.slow),
        pageBuilder: (_, _, _) => WelcomeBackScreen(
          report: widget.migration!,
          offerBackup:
              widget.remote != null && !widget.remote!.state.isConfigured,
        ),
        transitionsBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
    if (setUpBackup == true && mounted) await _openRemote();
  }

  Future<void> _refresh() async {
    // A slow pull-to-refresh must not undo the result of a later save.
    final request = ++_readNumber;
    Logbook next;
    try {
      if (kIsWeb) await syncFiles();
      next = await _repository.readLogbook();
    } catch (_) {
      next = Logbook.failed();
    }
    if (mounted && request == _readNumber) setState(() => _book = next);
  }

  /// Call after a write. Also marks the change for the remote backup.
  Future<void> _changed() async {
    widget.remote?.logbookChanged();
    await _refresh();
  }

  Future<void> _openScanSettings() => Navigator.push<bool>(
    context,
    sharedAxisRoute((_) => const ScanSettings()),
  );

  Future<void> _openRemote() async {
    final remote = widget.remote;
    if (remote == null) return;
    await Navigator.push<void>(
      context,
      sharedAxisRoute(
        (_) => RemoteBackupScreen(
          remote: remote,
          repository: _repository,
          onRestored: _changed,
        ),
      ),
    );
  }

  Future<void> _openData() => Navigator.push<void>(
    context,
    sharedAxisRoute(
      (_) => DataScreen(
        book: _book,
        repository: _repository,
        onChanged: () async {
          await _changed();
          return _book;
        },
      ),
    ),
  );

  void _select(int index) {
    if (index == _index) return;
    HapticFeedback.selectionClick();
    setState(() => _index = index);
  }

  Widget _entry(BuildContext context) => ManualEntryScreen(
    repository: _repository,
    onOpenSettings: _openScanSettings,
    startWithPhotos: true,
    book: _book,
  );

  void _saved(bool? saved) {
    if (saved == true && mounted) unawaited(_changed());
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final wide = MediaQuery.sizeOf(context).width >= 900;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarContrastEnforced: false,
        statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
        systemNavigationBarIconBrightness: dark
            ? Brightness.light
            : Brightness.dark,
      ),
      child: PopScope(
        canPop: _index == 0,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _select(0);
        },
        child: Scaffold(
          extendBody: true,
          resizeToAvoidBottomInset: false,
          body: Row(
            children: [
              if (wide)
                _SideBar(
                  index: _index,
                  onSelect: _select,
                  entryBuilder: _entry,
                  onEntryClosed: _saved,
                ),
              Expanded(
                child: _TabStack(
                  index: _index,
                  children: [
                    HomeScreen(
                      book: _book,
                      repository: _repository,
                      remote: widget.remote,
                      isActive: _index == 0,
                      onOpenSettings: _openScanSettings,
                      onOpenImport: _openData,
                      onOpenRemote: widget.remote == null ? null : _openRemote,
                      onOpenHistory: () => _select(1),
                      onChanged: _changed,
                      onRefresh: _refresh,
                    ),
                    HistoryScreen(
                      book: _book,
                      onRefresh: _changed,
                      repository: _repository,
                      onOpenSettings: _openScanSettings,
                    ),
                    StatisticsScreen(
                      book: _book,
                      onRefresh: _changed,
                      repository: _repository,
                    ),
                    SettingsScreen(
                      isActive: _index == 3,
                      repository: _repository,
                      remote: widget.remote,
                      book: _book,
                      onRefresh: _refresh,
                      onOpenData: _openData,
                      onOpenRemote: _openRemote,
                    ),
                  ],
                ),
              ),
            ],
          ),
          bottomNavigationBar: wide
              ? null
              : _FuelBar(
                  index: _index,
                  onSelect: _select,
                  entryBuilder: _entry,
                  onEntryClosed: _saved,
                ),
        ),
      ),
    );
  }
}

/// All tabs stay alive. A change fades through with a slight push in the
/// direction of travel; only the visible tab may tick.
class _TabStack extends StatefulWidget {
  const _TabStack({required this.index, required this.children});

  final int index;
  final List<Widget> children;

  @override
  State<_TabStack> createState() => _TabStackState();
}

class _TabStackState extends State<_TabStack>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: AppMotion.base,
    value: 1,
  );
  late int _previous = widget.index;

  @override
  void didUpdateWidget(_TabStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index == widget.index) return;
    _previous = oldWidget.index;
    if (AppMotion.reduced(context)) {
      _controller.value = 1;
    } else {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = _controller.value;
        final direction = (widget.index - _previous).sign;
        final incoming = AppMotion.enter.transform(
          ((t - 0.25) / 0.75).clamp(0, 1),
        );
        final outgoing = 1 - (t / 0.25).clamp(0.0, 1.0);
        return Stack(
          fit: StackFit.expand,
          children: [
            for (final (i, child) in widget.children.indexed)
              Offstage(
                offstage:
                    i != widget.index && (i != _previous || outgoing == 0),
                child: TickerMode(
                  enabled: i == widget.index,
                  child: IgnorePointer(
                    ignoring: i != widget.index,
                    child: Opacity(
                      opacity: i == widget.index ? incoming : outgoing,
                      child: Transform.translate(
                        offset: Offset(
                          i == widget.index
                              ? 28.0 * direction * (1 - incoming)
                              : 0,
                          0,
                        ),
                        child: child,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

const _tabs = [
  (Icons.speed_outlined, Icons.speed_rounded, 'Cockpit'),
  (Icons.route_outlined, Icons.route_rounded, 'Verlauf'),
  (Icons.insights_outlined, Icons.insights_rounded, 'Statistik'),
  (Icons.tune_outlined, Icons.tune_rounded, 'Mehr'),
];

/// Floating bar with the one action that matters in its centre.
class _FuelBar extends StatelessWidget {
  const _FuelBar({
    required this.index,
    required this.onSelect,
    required this.entryBuilder,
    required this.onEntryClosed,
  });

  final int index;
  final ValueChanged<int> onSelect;
  final WidgetBuilder entryBuilder;
  final ValueChanged<bool?> onEntryClosed;

  static const _height = 66.0;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final showLabels = MediaQuery.textScalerOf(context).scale(11) <= 14.5;
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Align(
        heightFactor: 1,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 520),
          margin: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
          height: _height + 14,
          child: Stack(
            alignment: Alignment.bottomCenter,
            children: [
              Container(
                height: _height,
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(_height / 2),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.ink.withValues(alpha: dark ? 0.5 : 0.16),
                      blurRadius: 28,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    for (var slot = 0; slot < 5; slot++)
                      Expanded(
                        child: slot == 2
                            ? const SizedBox.shrink()
                            : _BarItem(
                                tab: _tabs[slot < 2 ? slot : slot - 1],
                                selected: index == (slot < 2 ? slot : slot - 1),
                                showLabel: showLabels,
                                onTap: () =>
                                    onSelect(slot < 2 ? slot : slot - 1),
                              ),
                      ),
                  ],
                ),
              ),
              Positioned(
                top: 0,
                child: _EntryButton(
                  entryBuilder: entryBuilder,
                  onEntryClosed: onEntryClosed,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The same destinations beside the content on wide screens.
class _SideBar extends StatelessWidget {
  const _SideBar({
    required this.index,
    required this.onSelect,
    required this.entryBuilder,
    required this.onEntryClosed,
  });

  final int index;
  final ValueChanged<int> onSelect;
  final WidgetBuilder entryBuilder;
  final ValueChanged<bool?> onEntryClosed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      right: false,
      child: Container(
        width: 96,
        margin: const EdgeInsets.all(AppSpacing.md),
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(AppRadii.large),
        ),
        child: SingleChildScrollView(
          child: Column(
            children: [
              _EntryButton(
                entryBuilder: entryBuilder,
                onEntryClosed: onEntryClosed,
              ),
              const SizedBox(height: AppSpacing.lg),
              for (final (i, tab) in _tabs.indexed)
                SizedBox(
                  height: 76,
                  width: double.infinity,
                  child: _BarItem(
                    tab: tab,
                    selected: index == i,
                    showLabel: true,
                    onTap: () => onSelect(i),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens the entry form out of the fuel button.
class _EntryButton extends StatelessWidget {
  const _EntryButton({required this.entryBuilder, required this.onEntryClosed});

  final WidgetBuilder entryBuilder;
  final ValueChanged<bool?> onEntryClosed;

  @override
  Widget build(BuildContext context) => MorphOpen<bool>(
    closedShape: const CircleBorder(),
    closedColor: AppColors.fuelTop,
    onClosed: onEntryClosed,
    openBuilder: entryBuilder,
    closedBuilder: (context, open) => _FuelButton(
      size: 66,
      onTap: () {
        HapticFeedback.lightImpact();
        open();
      },
    ),
  );
}

class _FuelButton extends StatelessWidget {
  const _FuelButton({required this.size, required this.onTap});

  final double size;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Tankstopp erfassen',
      child: Material(
        type: MaterialType.transparency,
        child: Ink(
          width: size,
          height: size,
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [AppColors.fuelSurface, AppColors.fuelBottom],
            ),
          ),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: const Icon(
              Icons.local_gas_station_rounded,
              color: AppColors.onFuel,
              size: 30,
              semanticLabel: 'Tanken',
            ),
          ),
        ),
      ),
    );
  }
}

class _BarItem extends StatelessWidget {
  const _BarItem({
    required this.tab,
    required this.selected,
    required this.showLabel,
    required this.onTap,
  });

  final (IconData, IconData, String) tab;
  final bool selected;
  final bool showLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (icon, active, label) = tab;
    final color = selected ? scheme.primary : scheme.onSurfaceVariant;
    return Semantics(
      selected: selected,
      button: true,
      label: label,
      excludeSemantics: true,
      child: InkResponse(
        onTap: onTap,
        radius: 34,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedSlide(
              offset: Offset(0, selected ? -0.06 : 0),
              duration: AppMotion.of(context, AppMotion.base),
              curve: AppMotion.move,
              child: AnimatedScale(
                scale: selected ? 1.12 : 1,
                duration: AppMotion.of(context, AppMotion.base),
                curve: Curves.easeOutBack,
                child: Icon(selected ? active : icon, size: 24, color: color),
              ),
            ),
            if (showLabel) ...[
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: color,
                  letterSpacing: 0,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
