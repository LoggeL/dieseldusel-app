import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/fuel_log.dart';
import '../models/logbook.dart';
import '../models/scan_photo.dart';
import '../services/fuel_log_repository.dart';
import '../theme/app_theme.dart';
import '../utils/app_date.dart';
import '../widgets/app_ui.dart';
import '../widgets/log_tile.dart';
import '../widgets/motion.dart';
import 'entry_detail.dart';
import 'manual_entry.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({
    super.key,
    required this.book,
    required this.onRefresh,
    this.repository,
    this.onOpenSettings,
  });

  final Logbook book;
  final Future<void> Function() onRefresh;
  final FuelLogRepository? repository;
  final FutureOr<void> Function()? onOpenSettings;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen>
    with SingleTickerProviderStateMixin {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  late final AnimationController _swap;
  late final CurvedAnimation _fade;
  bool _onlyMissing = false;
  bool _onlyPhotos = false;
  String? _year;

  late _HistoryIndex _index = _HistoryIndex(widget.book);
  late _Selection _selection = _select();

  bool get _filtering =>
      _onlyMissing ||
      _onlyPhotos ||
      _year != null ||
      _search.text.trim().isNotEmpty;

  _Selection _select() => _index.select(
    query: _search.text.trim().toLowerCase(),
    year: _year,
    onlyPhotos: _onlyPhotos,
    onlyMissing: _onlyMissing,
  );

  @override
  void initState() {
    super.initState();
    _swap = AnimationController(
      vsync: this,
      duration: AppMotion.base,
      value: 1,
    );
    _fade = CurvedAnimation(parent: _swap, curve: Curves.easeOut);
  }

  @override
  void didUpdateWidget(covariant HistoryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.book == oldWidget.book) return;
    _index = _HistoryIndex(widget.book);
    if (widget.book.stats.ignoredLogCount == 0) _onlyMissing = false;
    if (_index.withPhotos == 0) _onlyPhotos = false;
    if (!_index.years.contains(_year)) _year = null;
    if (widget.book.logs.isEmpty) _search.clear();
    _selection = _select();
  }

  @override
  void dispose() {
    _fade.dispose();
    _swap.dispose();
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  void _filter(VoidCallback apply) {
    final before = _selection;
    setState(() {
      apply();
      _selection = _select();
    });
    // Typing a letter that changes nothing must not make the list blink.
    if (!_selection.sameRows(before) && !AppMotion.reduced(context)) {
      _swap.forward(from: 0);
    }
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _choose(VoidCallback apply) {
    HapticFeedback.selectionClick();
    _filter(apply);
  }

  void _resetFilters() {
    _filter(() {
      _search.clear();
      _onlyMissing = false;
      _onlyPhotos = false;
      _year = null;
    });
  }

  Future<void> _create() async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => ManualEntryScreen(
          repository: widget.repository,
          onOpenSettings: widget.onOpenSettings,
          startWithPhotos: true,
          book: widget.book,
        ),
      ),
    );
    await _closed(saved);
  }

  Future<void> _closed(bool? changed) async {
    if (changed == true && mounted) await widget.onRefresh();
  }

  Future<bool> _confirmDelete(FuelLog log) async {
    final deleted = await confirmDeleteLog(context, log, widget.repository);
    if (deleted == null || !mounted) return false;
    await widget.onRefresh();
    if (mounted) showDeleted(context, deleted);
    // Only the refreshed book removes the tile. The swipe must never remove
    // a second item or leave a dismissed widget mounted during an async read.
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final book = widget.book;
    final total = book.logs.length;
    final missing = book.stats.ignoredLogCount;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: RefreshIndicator(
              onRefresh: widget.onRefresh,
              child: CustomScrollView(
                controller: _scroll,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.page,
                      AppSpacing.lg,
                      AppSpacing.page,
                      0,
                    ),
                    sliver: SliverToBoxAdapter(
                      child: PageIntro(
                        title: 'Verlauf',
                        subtitle: total == 0
                            ? null
                            : '$total ${total == 1 ? 'Eintrag' : 'Einträge'}',
                      ),
                    ),
                  ),
                  if (total > 0) SliverFloatingHeader(child: _filters(context)),
                  if (missing > 0 || _index.withPhotos > 0)
                    SliverToBoxAdapter(child: _toggles(missing)),
                  if (book.photoError)
                    _padded(
                      const Padding(
                        padding: EdgeInsets.only(top: AppSpacing.xs),
                        child: StatusBanner(
                          title: 'Fotos nicht verfügbar',
                          message:
                              'Ziehe nach unten, um die Fotos neu zu laden.',
                        ),
                      ),
                    ),
                  if (total > 0)
                    _padded(
                      _FilterSummary(
                        selection: _filtering && _selection.count > 0
                            ? _selection
                            : null,
                      ),
                    ),
                  if (book.isLoading)
                    _padded(
                      const Padding(
                        padding: EdgeInsets.only(top: AppSpacing.xl),
                        child: LinearProgressIndicator(),
                      ),
                    )
                  else if (book.hasError)
                    _padded(
                      const Padding(
                        padding: EdgeInsets.only(top: AppSpacing.xl),
                        child: LogbookError(),
                      ),
                    )
                  else if (total == 0)
                    _padded(
                      AppEmptyState(
                        icon: Icons.route_rounded,
                        title: 'Noch keine Tankstopps',
                        message:
                            'Erfasse deinen ersten Tankstopp oder importiere dein Fahrtenbuch unter „Mehr“.',
                        actionLabel: 'Eintrag anlegen',
                        onAction: _create,
                      ),
                    )
                  else if (_selection.count == 0)
                    _padded(
                      AppEmptyState(
                        icon: Icons.search_off_rounded,
                        title: 'Keine Treffer',
                        message:
                            'Versuche ein anderes Datum, einen Betrag oder eine Notiz.',
                        actionLabel: 'Suche zurücksetzen',
                        actionIcon: Icons.clear_rounded,
                        onAction: _resetFilters,
                      ),
                    )
                  else
                    for (final month in _selection.months)
                      _MonthSection(
                        key: ValueKey(month.key),
                        month: month,
                        fade: _fade,
                        rowBuilder: _row,
                      ),
                  const SliverToBoxAdapter(child: NavigationClearance()),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _padded(Widget child) => SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.page),
    sliver: SliverToBoxAdapter(child: child),
  );

  Widget _row(BuildContext context, _Month month, int index) {
    final book = widget.book;
    final log = month.logs[index];
    const outer = Radius.circular(AppRadii.large);
    const inner = Radius.circular(6);
    return _HistoryRow(
      key: ValueKey(log.id ?? log),
      book: book,
      log: log,
      photos: book.photosFor(log.id),
      tankSize: _index.tankSize,
      average: _index.average,
      repository: widget.repository,
      radius: BorderRadius.vertical(
        top: index == 0 ? outer : inner,
        bottom: index == month.logs.length - 1 ? outer : inner,
      ),
      onDelete: () => _confirmDelete(log),
      onClosed: _closed,
    );
  }

  /// Returns with the first upward scroll. The toggles stay at the top.
  Widget _filters(BuildContext context) {
    final years = _index.years;
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Padding(
        padding: const EdgeInsets.only(top: AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.page),
              child: TextField(
                controller: _search,
                textInputAction: TextInputAction.search,
                onChanged: (_) => _filter(() {}),
                decoration: InputDecoration(
                  hintText: 'Datum, Notiz, km, €',
                  contentPadding: const EdgeInsets.symmetric(vertical: 15),
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Suche löschen',
                          onPressed: () => _filter(_search.clear),
                          icon: const Icon(Icons.close_rounded),
                        ),
                ),
              ),
            ),
            if (years.length > 1)
              _PillRow([
                _FilterPill(
                  label: 'Alle',
                  selected: _year == null,
                  onTap: () => _choose(() => _year = null),
                ),
                for (final year in years)
                  _FilterPill(
                    label: year,
                    selected: _year == year,
                    onTap: () =>
                        _choose(() => _year = _year == year ? null : year),
                  ),
              ]),
          ],
        ),
      ),
    );
  }

  Widget _toggles(int missing) => _PillRow([
    if (_index.withPhotos > 0)
      _FilterPill(
        icon: Icons.photo_outlined,
        label: 'Mit Fotos (${_index.withPhotos})',
        selected: _onlyPhotos,
        onTap: () => _choose(() => _onlyPhotos = !_onlyPhotos),
      ),
    if (missing > 0)
      _FilterPill(
        icon: Icons.info_outline_rounded,
        label: 'Ohne Statistik ($missing)',
        selected: _onlyMissing,
        onTap: () => _choose(() => _onlyMissing = !_onlyMissing),
      ),
  ]);
}

class _PillRow extends StatelessWidget {
  const _PillRow(this.children);

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.fromLTRB(
      AppSpacing.page,
      AppSpacing.xs,
      AppSpacing.page,
      0,
    ),
    child: Row(spacing: AppSpacing.xs, children: children),
  );
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = selected ? scheme.onPrimary : scheme.onSurface;
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: AnimatedContainer(
              duration: AppMotion.of(context, AppMotion.quick),
              curve: AppMotion.move,
              decoration: BoxDecoration(
                color: selected ? scheme.primary : scheme.surfaceContainer,
                borderRadius: BorderRadius.circular(AppRadii.pill),
              ),
              clipBehavior: Clip.antiAlias,
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: onTap,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 9,
                    ),
                    child: Row(
                      children: [
                        if (icon != null) ...[
                          Icon(icon, size: 17, color: color),
                          const SizedBox(width: 6),
                        ],
                        Text(
                          label,
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: color,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What the active filter adds up to.
class _FilterSummary extends StatelessWidget {
  const _FilterSummary({required this.selection});

  final _Selection? selection;

  @override
  Widget build(BuildContext context) {
    final values = selection;
    return SmoothHeight(
      alignment: Alignment.topLeft,
      child: values == null
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.only(top: AppSpacing.md),
              child: SizedBox(
                width: double.infinity,
                child: Wrap(
                  spacing: AppSpacing.xl,
                  runSpacing: AppSpacing.xs,
                  children: [
                    _Total(values.count.toDouble(), unit: 'Treffer', digits: 0),
                    if (values.costs > 0)
                      _Total(values.costs, unit: '€', digits: 2),
                    if (values.km > 0) _Total(values.km, unit: 'km', digits: 0),
                  ],
                ),
              ),
            ),
    );
  }
}

class _Total extends StatelessWidget {
  const _Total(this.value, {required this.unit, required this.digits});

  final double value;
  final String unit;
  final int digits;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          CountingNumber(
            value,
            digits: digits,
            style: AppNumerals.style(26, color: theme.colorScheme.onSurface),
          ),
          const SizedBox(width: 5),
          Text(
            unit,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// A month whose heading stays while its stops scroll by. Months far below
/// the screen only reserve space, so a book of many years opens instantly.
class _MonthSection extends StatefulWidget {
  const _MonthSection({
    super.key,
    required this.month,
    required this.fade,
    required this.rowBuilder,
  });

  final _Month month;
  final Animation<double> fade;
  final Widget Function(BuildContext context, _Month month, int index)
  rowBuilder;

  @override
  State<_MonthSection> createState() => _MonthSectionState();
}

class _MonthSectionState extends State<_MonthSection> {
  bool _reached = false;

  @override
  Widget build(BuildContext context) {
    final month = widget.month;
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    final section = SliverFadeTransition(
      opacity: widget.fade,
      sliver: SliverMainAxisGroup(
        slivers: [
          PinnedHeaderSliver(child: _MonthHeader(month: month)),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            sliver: SliverList.separated(
              itemCount: month.logs.length,
              separatorBuilder: (_, _) => const SizedBox(height: 3),
              itemBuilder: (context, index) =>
                  widget.rowBuilder(context, month, index),
            ),
          ),
        ],
      ),
    );
    final reserved = SliverToBoxAdapter(
      child: SizedBox(height: (78 + month.logs.length * 85) * scale),
    );
    return SliverLayoutBuilder(
      builder: (_, constraints) {
        _reached = _reached || constraints.remainingCacheExtent > 0;
        return _reached ? section : reserved;
      },
    );
  }
}

class _MonthHeader extends StatelessWidget {
  const _MonthHeader({required this.month});

  final _Month month;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final background = theme.scaffoldBackgroundColor;
    final sums = [
      if (month.costs > 0) '${formatMetric(month.costs, 2)} €',
      if (month.km > 0) '${formatMetric(month.km, 0)} km',
    ];
    return Semantics(
      header: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [background, background, background.withValues(alpha: 0)],
            stops: const [0, 0.86, 1],
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.page,
            AppSpacing.lg,
            AppSpacing.page,
            AppSpacing.sm,
          ),
          child: SizedBox(
            width: double.infinity,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(month.title, style: theme.textTheme.titleLarge),
                if (sums.isNotEmpty)
                  Text(
                    sums.join('  ·  '),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: muted,
                      fontFeatures: const [FontFeature.tabularFigures()],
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

class _HistoryRow extends StatefulWidget {
  const _HistoryRow({
    super.key,
    required this.book,
    required this.log,
    required this.photos,
    required this.tankSize,
    required this.average,
    required this.radius,
    required this.repository,
    required this.onDelete,
    required this.onClosed,
  });

  final Logbook book;
  final FuelLog log;
  final List<ScanPhoto> photos;
  final double tankSize;
  final double? average;
  final BorderRadius radius;
  final FuelLogRepository? repository;
  final Future<bool> Function() onDelete;
  final void Function(bool? changed) onClosed;

  @override
  State<_HistoryRow> createState() => _HistoryRowState();
}

class _HistoryRowState extends State<_HistoryRow> {
  final _swipe = ValueNotifier<DismissUpdateDetails?>(null);

  @override
  void dispose() {
    _swipe.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final log = widget.log;
    return Dismissible(
      key: ValueKey(log.id ?? log),
      direction: log.id == null
          ? DismissDirection.none
          : DismissDirection.endToStart,
      confirmDismiss: (_) => widget.onDelete(),
      onUpdate: (details) {
        if (details.reached != details.previousReached) {
          HapticFeedback.selectionClick();
        }
        _swipe.value = details;
      },
      background: _DeleteBackground(swipe: _swipe, radius: widget.radius),
      child: MorphOpen<bool>(
        closedColor: Theme.of(context).colorScheme.surfaceContainer,
        closedShape: RoundedRectangleBorder(borderRadius: widget.radius),
        onClosed: widget.onClosed,
        closedBuilder: (_, open) => LogTile(
          log: log,
          photos: widget.photos,
          averageConsumption: widget.average,
          tankSize: widget.tankSize,
          showMonth: false,
          onTap: () {
            FocusManager.instance.primaryFocus?.unfocus();
            HapticFeedback.lightImpact();
            open();
          },
        ),
        openBuilder: (_) => EntryDetailScreen(
          log: log,
          photos: widget.photos,
          photoError: widget.book.photoError,
          repository: widget.repository,
          book: widget.book,
        ),
      ),
    );
  }
}

/// Heats up with the swipe and snaps to full colour once letting go deletes.
class _DeleteBackground extends StatelessWidget {
  const _DeleteBackground({required this.swipe, required this.radius});

  final ValueNotifier<DismissUpdateDetails?> swipe;
  final BorderRadius radius;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ValueListenableBuilder(
      valueListenable: swipe,
      builder: (context, details, _) {
        final reached = details?.reached ?? false;
        final progress = ((details?.progress ?? 0) / 0.4).clamp(0.0, 1.0);
        return AnimatedContainer(
          duration: AppMotion.of(context, AppMotion.quick),
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: AppSpacing.xl),
          decoration: BoxDecoration(
            borderRadius: radius,
            color: reached
                ? scheme.error
                : Color.lerp(
                    scheme.surfaceContainerHigh,
                    scheme.errorContainer,
                    progress,
                  ),
          ),
          child: Transform.translate(
            offset: Offset(20 * (1 - progress), 0),
            child: AnimatedScale(
              scale: reached ? 1.25 : 0.7 + 0.3 * progress,
              duration: AppMotion.of(context, AppMotion.quick),
              curve: Curves.easeOutBack,
              child: Icon(
                reached ? Icons.delete_rounded : Icons.delete_outline_rounded,
                semanticLabel: 'Löschen',
                color: reached ? scheme.onError : scheme.onErrorContainer,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Month {
  _Month(this.key, this.title);

  final String key;
  final String title;
  final logs = <FuelLog>[];

  // Sums cover the visible rows, including money spent on incomplete stops.
  double costs = 0;
  double km = 0;
}

class _Selection {
  _Selection(this.months);

  final List<_Month> months;
  late final count = months.fold(0, (sum, month) => sum + month.logs.length);
  late final costs = months.fold(0.0, (sum, month) => sum + month.costs);
  late final km = months.fold(0.0, (sum, month) => sum + month.km);

  bool sameRows(_Selection other) {
    if (count != other.count || months.length != other.months.length) {
      return false;
    }
    final rows = months.expand((month) => month.logs).iterator;
    final others = other.months.expand((month) => month.logs).iterator;
    while (rows.moveNext() && others.moveNext()) {
      if (!identical(rows.current, others.current)) return false;
    }
    return true;
  }
}

/// Dates and localized search strings are derived once per snapshot.
class _HistoryIndex {
  _HistoryIndex(this.book);

  final Logbook book;
  late final _dates = {
    for (final log in book.logs) log: tryParseAppDate(log.date),
  };

  /// Newest first.
  late final years = ({
    for (final date in _dates.values)
      if (date != null) '${date.year}',
  }.toList()..sort((a, b) => b.compareTo(a)));
  late final withPhotos = book.logs
      .where((log) => book.photosFor(log.id).isNotEmpty)
      .length;
  late final double tankSize = tankSizeOf(book.logs);
  late final double? average = book.stats.validLogCount < 2
      ? null
      : book.stats.averageConsumption;
  late final _terms = {
    for (final log in book.logs)
      log: [
        log.date,
        formatAppDate(log.date),
        formatLongDate(log.date).toLowerCase(),
        log.note.toLowerCase(),
        log.totalKm,
        formatMetric(log.totalKm, 0),
        formatMetric(log.costs, 2),
        log.costs.toStringAsFixed(2),
        formatLiters(log.liters),
        formatMetric(log.tripKm, 1),
      ].join(' '),
  };

  _Selection select({
    required String query,
    required String? year,
    required bool onlyPhotos,
    required bool onlyMissing,
  }) {
    final months = <String, _Month>{};
    for (final log in book.logs) {
      final date = _dates[log];
      if (year != null && '${date?.year}' != year) continue;
      if (onlyPhotos && book.photosFor(log.id).isEmpty) continue;
      if (onlyMissing && log.isValidForStatistics) continue;
      if (query.isNotEmpty && !_terms[log]!.contains(query)) continue;
      final key = date == null ? '' : '${date.year}-${date.month}';
      final month = months[key] ??= _Month(
        key,
        date == null
            ? 'Ohne Datum'
            : '${germanMonths[date.month - 1]} ${date.year}',
      );
      month.logs.add(log);
      if (log.costs > 0) month.costs += log.costs;
      if (log.tripKm > 0) month.km += log.tripKm;
    }
    return _Selection(months.values.toList(growable: false));
  }
}
