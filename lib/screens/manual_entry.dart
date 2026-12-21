import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../models/fuel_entry.dart';
import '../models/fuel_log.dart';
import '../models/logbook.dart';
import '../models/scan_session.dart';
import '../services/ai_scanner.dart';
import '../services/fuel_log_repository.dart';
import '../theme/app_theme.dart';
import '../utils/app_date.dart';
import '../widgets/app_ui.dart';
import '../widgets/entry_photos.dart';
import '../widgets/liquid.dart';
import '../widgets/motion.dart';
import '../widgets/saved_celebration.dart';

/// The one form for every fuel stop, typed, scanned or corrected later.
class ManualEntryScreen extends StatefulWidget {
  const ManualEntryScreen({
    super.key,
    this.existingLog,
    this.startWithPhotos = false,
    this.picker,
    this.scanner,
    this.onOpenSettings,
    this.repository,
    this.book,
  });

  final FuelLog? existingLog;

  /// Read values from new photos by default when a scanner is available.
  final bool startWithPhotos;
  final ImagePicker? picker;
  final AiScanner? scanner;
  final FutureOr<void> Function()? onOpenSettings;
  final FuelLogRepository? repository;

  /// Earlier stops: last odometer, own average and the largest fill.
  final Logbook? book;

  @override
  State<ManualEntryScreen> createState() => _ManualEntryScreenState();
}

class _ManualEntryScreenState extends State<ManualEntryScreen> {
  late final _repository = widget.repository ?? FuelLogRepository();
  late final _entry = FuelEntry(widget.existingLog);
  late EntryHistory? _history = _readHistory();
  late final _controllers = {
    for (final field in EntryField.values)
      field: TextEditingController(text: _entry.text(field)),
  };
  final _keys = {
    for (final field in EntryField.values)
      field: GlobalKey<FormFieldState<String>>(),
  };
  final _focus = {for (final field in EntryField.values) field: FocusNode()};

  /// Counts values the app filled in, so that each arrival is animated once.
  final _arrivals = {for (final field in EntryField.values) field: 0};
  final _form = GlobalKey<FormState>();
  final _dateKey = GlobalKey();
  final _headKey = GlobalKey();
  final _fuel = LiquidController();
  late final _photos = ScanSession(_entry);
  late bool _more =
      _entry.isEditing &&
      (_entry.note.trim().isNotEmpty ||
          _entry.text(EntryField.computer).isNotEmpty);
  bool _saving = false;
  bool _processingPhoto = false;
  bool _submitted = false;
  StopVerdict? _celebration;
  double _headHeight = 0;

  bool get _hasChanges => _entry.hasChanges || _photos.hasPending;
  bool get _canSave =>
      !_processingPhoto &&
      !_saving &&
      (!_entry.isEditing || _entry.hasChanges || _photos.toSave.isNotEmpty);

  double get _level {
    final liters = _entry.reading(EntryField.liters) ?? 0;
    final tank = _history?.fullTank ?? EntryHistory.fallbackTank;
    return (liters / tank).clamp(0.0, 1.0) * 0.9;
  }

  EntryHistory? _readHistory() =>
      EntryHistory.of(widget.book, exceptId: widget.existingLog?.id);

  @override
  void initState() {
    super.initState();
    for (final node in _focus.values) {
      node.addListener(_focusChanged);
    }
  }

  @override
  void didUpdateWidget(ManualEntryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.book != widget.book) _history = _readHistory();
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    for (final node in _focus.values) {
      node.dispose();
    }
    _fuel.dispose();
    super.dispose();
  }

  // Hints about a reading wait until its field has been left.
  void _focusChanged() {
    if (mounted) setState(() {});
  }

  void _edit(VoidCallback update) {
    setState(() {
      update();
      for (final field in EntryField.values) {
        final controller = _controllers[field]!;
        final value = _entry.text(field);
        if (controller.text == value) continue;
        controller.text = value;
        if (value.isNotEmpty) _arrivals[field] = _arrivals[field]! + 1;
      }
    });
  }

  void _photosChanged(bool busy) {
    final before = _arrivals.values.fold(0, (sum, n) => sum + n);
    // A reading the form does not show yet has just been scanned.
    final scannedComputer =
        _entry.text(EntryField.computer).isNotEmpty &&
        _controllers[EntryField.computer]!.text.isEmpty;
    _edit(() {
      _processingPhoto = busy;
      _more |= scannedComputer;
    });
    if (_arrivals.values.fold(0, (sum, n) => sum + n) > before) {
      HapticFeedback.mediumImpact();
      _fuel.nudge(0.9);
    }
  }

  /// Fills [field] with a suggestion the user has just tapped.
  void _accept(EntryField field, int value) {
    HapticFeedback.selectionClick();
    final typing = _focus.values.any((node) => node.hasFocus);
    _edit(() => _entry.change(field, '$value'));
    if (!typing) return;
    final next = _formOrder
        .where((f) => _entry.text(f).trim().isEmpty)
        .firstOrNull;
    next == null ? FocusScope.of(context).unfocus() : _goTo(next);
  }

  List<EntryField> get _formOrder => [
    for (final field in EntryField.values)
      if (field != EntryField.computer || _more) field,
  ];

  /// The next field worth visiting. Calculated ones need no typing.
  EntryField? _after(EntryField field) => _formOrder
      .skip(_formOrder.indexOf(field) + 1)
      .where((f) => f != _entry.calculated)
      .firstOrNull;

  void _goTo(EntryField field) {
    _focus[field]!.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(_keys[field]!));
  }

  void _reveal(GlobalKey key) {
    final target = key.currentContext;
    if (!mounted || target == null) return;
    Scrollable.ensureVisible(
      target,
      alignment: 0.3,
      duration: AppMotion.of(context, AppMotion.base),
      curve: AppMotion.move,
    );
  }

  void _pickDay(DateTime day) {
    HapticFeedback.selectionClick();
    final current = _entry.date;
    // Confirming the shown day must not turn it into a different value.
    setState(
      () => _entry.pickDate(
        current != null && DateUtils.isSameDay(current, day) ? current : day,
      ),
    );
  }

  Future<void> _pickDate() async {
    final initial = _entry.date ?? DateTime.now();
    final first = DateTime(2000);
    final last = DateTime.now().add(const Duration(days: 1));
    final result = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: initial.isBefore(first) ? initial : first,
      lastDate: initial.isAfter(last) ? initial : last,
      helpText: 'Tankdatum auswählen',
      cancelText: 'Abbrechen',
      confirmText: 'Übernehmen',
    );
    if (result != null && mounted) {
      _pickDay(result);
    }
  }

  Future<void> _confirmDiscard() async {
    if (_saving || !_hasChanges) return;
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Änderungen verwerfen?'),
        content: Text(
          _photos.hasPending
              ? 'Deine Eingaben und die neu ausgewählten Fotos sind noch nicht gespeichert.'
              : 'Deine Eingaben sind noch nicht gespeichert.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Weiter bearbeiten'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Verwerfen'),
          ),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.pop(context);
  }

  Future<void> _save() async {
    if (!_canSave) return;
    FocusScope.of(context).unfocus();
    final invalid = EntryField.values
        .where((field) => _entry.error(field) != null)
        .firstOrNull;
    setState(() {
      _submitted = true;
      if (_entry.error(EntryField.computer) != null) _more = true;
    });
    if (!_form.currentState!.validate() ||
        invalid != null ||
        _entry.date == null) {
      HapticFeedback.heavyImpact();
      if (invalid != null && _entry.date != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _goTo(invalid);
        });
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(_dateKey));
      }
      return;
    }

    setState(() => _saving = true);
    final FuelLog log;
    try {
      log = _entry.toLog();
      if (_entry.isEditing) {
        final count = await _repository.updateWithPhotos(log, _photos.toSave);
        if (count != 1) throw StateError('Eintrag nicht mehr vorhanden.');
      } else {
        await _repository.insertWithPhotos(log, _photos.toSave);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error is StateError
                ? error.message
                : _photos.toSave.isNotEmpty
                ? 'Speichern fehlgeschlagen. Prüfe den freien Speicher oder wähle die Fotos erneut aus.'
                : 'Speichern fehlgeschlagen. Deine Eingaben bleiben im Formular.',
          ),
        ),
      );
      return;
    }

    if (!mounted) return;
    HapticFeedback.mediumImpact();
    final consumption = log.consumptionCalculated;
    if (_entry.isEditing || consumption == null) {
      Navigator.pop(context, true);
      return;
    }
    // From here on the entry is stored. The celebration can only delay the
    // return to the book, never prevent it.
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    final head = _headKey.currentContext?.findRenderObject();
    setState(() {
      _headHeight = head is RenderBox && head.hasSize ? head.size.height : 0;
      _celebration =
          _history?.verdict(log) ?? StopVerdict(consumption: consumption);
    });
  }

  bool _left = false;
  void _leave() {
    if (_left || !mounted) return;
    _left = true;
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final media = MediaQuery.of(context);
    final isEditing = _entry.isEditing;
    final celebration = _celebration;
    final keyboard = media.viewInsets.bottom;
    return PopScope<bool>(
      canPop: !_saving && !_processingPhoto && !_hasChanges,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _celebration == null ? _confirmDiscard() : _leave();
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: Theme.of(context).brightness == Brightness.dark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ExcludeSemantics(
              excluding: celebration != null,
              child: Scaffold(
                body: AbsorbPointer(
                  absorbing: _saving,
                  child: LayoutBuilder(
                    builder: (context, constraints) => CustomScrollView(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      slivers: [
                        SliverPersistentHeader(
                          pinned: true,
                          delegate: _HeadDelegate(
                            topInset: media.padding.top,
                            expanded: (media.size.height * 0.245).clamp(
                              148,
                              224,
                            ),
                            // Typing needs the room more than the picture.
                            squeeze: (keyboard / 160).clamp(0, 1),
                            builder: (openness) => _Head(
                              key: _headKey,
                              openness: openness,
                              topInset: media.padding.top,
                              title: isEditing
                                  ? 'Eintrag bearbeiten'
                                  : 'Tankstopp erfassen',
                              entry: _entry,
                              average: _history?.average,
                              level: _level,
                              controller: _fuel,
                            ),
                          ),
                        ),
                        SliverToBoxAdapter(
                          child: SafeArea(
                            top: false,
                            bottom: false,
                            child: Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 680,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    AppSpacing.page,
                                    AppSpacing.md,
                                    AppSpacing.page,
                                    AppSpacing.xl,
                                  ),
                                  child: _formBody(),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                bottomNavigationBar: Padding(
                  padding: EdgeInsets.only(bottom: keyboard),
                  child: ColoredBox(
                    color: Theme.of(context).scaffoldBackgroundColor,
                    child: SafeArea(
                      top: false,
                      minimum: EdgeInsets.fromLTRB(
                        AppSpacing.page,
                        AppSpacing.xs,
                        AppSpacing.page,
                        keyboard > 0 ? AppSpacing.xs : AppSpacing.sm,
                      ),
                      child: Align(
                        heightFactor: 1,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 680),
                          child: SizedBox(
                            width: double.infinity,
                            child: PressScale(
                              child: FilledButton(
                                // Stored already: no greyed-out flash behind the celebration.
                                onPressed: _canSave || celebration != null
                                    ? _save
                                    : null,
                                child: _saving && celebration == null
                                    ? SizedBox.square(
                                        dimension: 22,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2.5,
                                          color: scheme.onSurface,
                                          semanticsLabel: 'Wird gespeichert',
                                        ),
                                      )
                                    : Text(
                                        isEditing
                                            ? 'Änderungen speichern'
                                            : 'Tankstopp speichern',
                                        textAlign: TextAlign.center,
                                      ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (celebration != null)
              SavedCelebration(
                verdict: celebration,
                date: _entry.date!,
                startHeight: _headHeight,
                startLevel: _level,
                onDone: _leave,
              ),
          ],
        ),
      ),
    );
  }

  Widget _formBody() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Form(
      key: _form,
      autovalidateMode: _submitted
          ? AutovalidateMode.always
          : AutovalidateMode.disabled,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          EntryPhotos(
            session: _photos,
            storage: _repository.imageStorageService,
            picker: widget.picker,
            scanner: widget.scanner,
            startWithPhotos: widget.startWithPhotos,
            onOpenSettings: widget.onOpenSettings,
            onChanged: _photosChanged,
          ),
          const SizedBox(height: AppSpacing.sm),
          _DayPicker(
            key: _dateKey,
            date: _entry.date,
            onPick: _pickDay,
            onOther: _pickDate,
          ),
          if (_entry.hasLegacyZeros) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Gespeicherte Nullwerte bleiben erhalten, bis du sie änderst.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
          const _GroupTitle('Fahrt'),
          _Pair(
            first: _field(EntryField.odometer),
            second: _field(EntryField.trip),
          ),
          _tripHelp(),
          const _GroupTitle('Tanken'),
          _Pair(
            first: _field(EntryField.liters),
            second: _field(EntryField.costs),
          ),
          const SizedBox(height: AppSpacing.xs),
          _Pair(
            first: _field(EntryField.price),
            second: _Calculation(
              entry: _entry,
              onCalculate: () => _edit(_entry.calculate),
            ),
          ),
          _doubts(),
          const SizedBox(height: AppSpacing.sm),
          _MoreToggle(
            open: _more,
            onTap: () {
              HapticFeedback.selectionClick();
              setState(() => _more = !_more);
            },
          ),
          SmoothHeight(
            child: !_more
                ? const SizedBox(width: double.infinity)
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: AppSpacing.xxs),
                      _field(EntryField.computer),
                      const SizedBox(height: AppSpacing.xs),
                      TextFormField(
                        initialValue: _entry.note,
                        minLines: 1,
                        maxLines: 6,
                        textCapitalization: TextCapitalization.sentences,
                        textInputAction: TextInputAction.newline,
                        onChanged: (value) =>
                            setState(() => _entry.note = value),
                        style: theme.textTheme.bodyLarge,
                        decoration: _decoration(
                          label: 'Notiz',
                          hint: 'Tankstelle, Route oder Besonderheiten',
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  /// One line under the trip: a warning, a suggestion or the last reading.
  Widget _tripHelp() {
    final history = _history;
    if (history == null) return const SizedBox.shrink();
    final typing = _focus[EntryField.odometer]!.hasFocus;
    final Widget child;
    if (!typing && history.higherEarlierStop(_entry) != null) {
      final stop = history.higherEarlierStop(_entry)!;
      child = _Hint(
        'Am ${formatDay(tryParseAppDate(stop.date)!)} standen schon '
        '${formatMetric(stop.totalKm, 0)} km auf dem Tacho.',
        warning: true,
      );
    } else if (history.suggestedTrip(_entry) case final km?) {
      child = _Suggestion(
        key: const ValueKey('trip'),
        label: '${formatMetric(km, 0)} km seit letztem Stopp übernehmen',
        onTap: () => _accept(EntryField.trip, km),
      );
    } else if (history.suggestedOdometer(_entry) case final km?) {
      child = _Suggestion(
        key: const ValueKey('odometer'),
        label: 'Kilometerstand ${formatMetric(km, 0)} übernehmen',
        onTap: () => _accept(EntryField.odometer, km),
      );
    } else if (history.lastStop(_entry.date) case final stop?
        when !_entry.isEditing) {
      child = _Hint(
        'Zuletzt ${formatMetric(stop.totalKm, 0)} km am '
        '${formatDay(tryParseAppDate(stop.date)!)}',
      );
    } else {
      child = const SizedBox(width: double.infinity);
    }
    return _HintSlot(child: child);
  }

  /// Possible slips. They never stand in the way of saving.
  Widget _doubts() {
    bool typing(List<EntryField> fields) =>
        fields.any((field) => _focus[field]!.hasFocus);
    final doubts = <String>[];
    if (!typing(FuelEntry.receiptFields)) {
      if (_entry.contradictingCosts case final expected?) {
        doubts.add(
          'Menge mal Literpreis ergibt ${formatMetric(expected, 2)} €. '
          'Stimmt der Betrag?',
        );
      }
    }
    if (!typing([EntryField.trip, EntryField.liters])) {
      final outlier = (_history ?? EntryHistory(const [])).outlier(_entry);
      if (outlier != null) {
        doubts.add(
          '${formatMetric(_entry.consumption!, 1)} L/100 km sind ungewöhnlich '
          '${outlier == ConsumptionOutlier.high ? 'viel' : 'wenig'}. '
          'Stimmen Trip und Menge?',
        );
      }
    }
    return _HintSlot(
      child: doubts.isEmpty
          ? const SizedBox(width: double.infinity)
          : Column(
              key: ValueKey(doubts.join()),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final doubt in doubts) _Hint(doubt, warning: true),
              ],
            ),
    );
  }

  InputDecoration _decoration({
    required String label,
    String? hint,
    String? unit,
    Color? fill,
    Color? ink,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    FilledFieldBorder border([Color? color, double width = 2]) =>
        FilledFieldBorder(
          borderRadius: BorderRadius.circular(AppRadii.medium),
          borderSide: color == null
              ? BorderSide.none
              : BorderSide(color: color, width: width),
        );
    return InputDecoration(
      labelText: label,
      labelStyle: TextStyle(color: ink ?? scheme.onSurfaceVariant),
      floatingLabelStyle: theme.textTheme.titleSmall?.copyWith(
        fontSize: 17,
        fontWeight: FontWeight.w500,
        color: ink ?? scheme.onSurfaceVariant,
      ),
      hintText: hint,
      hintStyle: hint == null
          ? null
          : theme.textTheme.bodyLarge?.copyWith(color: scheme.onSurfaceVariant),
      alignLabelWithHint: true,
      floatingLabelBehavior: FloatingLabelBehavior.always,
      suffixText: unit,
      suffixStyle: theme.textTheme.labelLarge?.copyWith(
        color: ink ?? scheme.onSurfaceVariant,
        fontWeight: FontWeight.w500,
      ),
      fillColor: fill,
      contentPadding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.md,
        AppSpacing.xs,
      ),
      border: border(),
      enabledBorder: border(),
      focusedBorder: border(scheme.primary),
      errorBorder: border(scheme.error, 1.5),
      focusedErrorBorder: border(scheme.error),
    );
  }

  Widget _field(EntryField field) {
    final scheme = Theme.of(context).colorScheme;
    final calculated = _entry.calculated == field;
    final next = _after(field);
    final length = _entry.text(field).length;
    return _Arrival(
      count: _arrivals[field]!,
      order: field.index,
      // The ink flips instead of fading: halfway it would match the fill.
      builder: (context, glow) => TextFormField(
        key: _keys[field],
        controller: _controllers[field],
        focusNode: _focus[field],
        keyboardType: TextInputType.numberWithOptions(
          decimal: field != EntryField.odometer,
        ),
        textInputAction: next == null
            ? TextInputAction.done
            : TextInputAction.next,
        scrollPadding: const EdgeInsets.fromLTRB(20, 24, 20, 104),
        // Replaces the default focus traversal, which knows neither the
        // calculated field nor the space each field needs.
        onEditingComplete: () =>
            next == null ? FocusScope.of(context).unfocus() : _goTo(next),
        onChanged: (value) => _edit(() => _entry.change(field, value)),
        validator: (_) => _entry.error(field),
        style: AppNumerals.style(
          length > 8 ? 26 : 34,
          height: 1.15,
          color: glow > 0.4
              ? AppColors.onFuel
              : calculated
              ? scheme.onPrimaryContainer
              : scheme.onSurface,
        ),
        decoration: _decoration(
          label: field.label,
          unit: field.unit,
          fill: Color.lerp(
            calculated ? scheme.primaryContainer : scheme.surfaceContainer,
            AppColors.fuelTop,
            glow,
          ),
          ink: glow > 0.4
              ? AppColors.onFuel
              : calculated
              ? scheme.onPrimaryContainer
              : scheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// Washes a field in fuel when the app has filled it in. Several arrivals,
/// as after a scan, follow one another.
class _Arrival extends StatefulWidget {
  const _Arrival({
    required this.count,
    required this.order,
    required this.builder,
  });
  final int count;
  final int order;
  final Widget Function(BuildContext context, double glow) builder;

  @override
  State<_Arrival> createState() => _ArrivalState();
}

class _ArrivalState extends State<_Arrival>
    with SingleTickerProviderStateMixin {
  static const _stagger = 90;
  late final int _wait = widget.order * _stagger;
  late final _controller = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: _wait + 800),
    value: 1,
  );

  @override
  void didUpdateWidget(_Arrival oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.count != widget.count && !AppMotion.reduced(context)) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  double get _glow {
    final ms = _controller.value * (_wait + 800) - _wait;
    if (ms <= 0 || ms >= 800) return 0;
    return ms < 140
        ? Curves.easeOut.transform(ms / 140)
        : 1 - Curves.easeInOut.transform((ms - 140) / 660);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    builder: (context, _) => widget.builder(context, _glow),
  );
}

class _HeadDelegate extends SliverPersistentHeaderDelegate {
  const _HeadDelegate({
    required this.topInset,
    required this.expanded,
    required this.squeeze,
    required this.builder,
  });

  static const collapsed = 64.0;
  final double topInset;
  final double expanded;
  final double squeeze;
  final Widget Function(double openness) builder;

  @override
  double get minExtent => topInset + collapsed;

  @override
  double get maxExtent => topInset + lerpDouble(expanded, collapsed, squeeze)!;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlaps) {
    final height = (maxExtent - shrinkOffset).clamp(minExtent, maxExtent);
    return SizedBox.expand(
      child: builder(
        ((height - minExtent) / (expanded - collapsed)).clamp(0, 1),
      ),
    );
  }

  @override
  bool shouldRebuild(_HeadDelegate oldDelegate) => true;
}

/// The page's title bar is the tank itself. [openness] runs from the slim
/// bar while typing (0) to the full picture (1).
class _Head extends StatelessWidget {
  const _Head({
    super.key,
    required this.openness,
    required this.topInset,
    required this.title,
    required this.entry,
    required this.average,
    required this.level,
    required this.controller,
  });

  final double openness;
  final double topInset;
  final String title;
  final FuelEntry entry;
  final double? average;
  final double level;
  final LiquidController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final sides = MediaQuery.paddingOf(context);
    final consumption = entry.consumption;
    final liters = entry.reading(EntryField.liters);
    final trip = entry.reading(EntryField.trip);

    final (double? value, int digits, String unit, String hint) = switch ((
      consumption,
      liters,
      trip,
    )) {
      (final value?, _, _) => (
        value,
        1,
        'L/100 km',
        average == null ? '' : describeDifference(value - average!),
      ),
      (_, final value?, _) => (value, 1, 'L', 'Jetzt noch der Trip'),
      (_, _, final value?) => (value, 0, 'km', 'Jetzt noch die Menge'),
      _ => (null, 0, '', 'Verbrauch aus Trip und Menge'),
    };

    // Colours fade instead of layers, because the fuel repaints this text.
    final open = Curves.easeInOut.transform(openness);
    final shown = Curves.easeIn.transform(((openness - 0.7) / 0.3).clamp(0, 1));
    final ink = scheme.onSurface;
    final titleAlpha = value == null ? 1.0 : shown;
    final radius = BorderRadius.vertical(
      bottom: Radius.circular(lerpDouble(AppRadii.large, AppRadii.hero, open)!),
    );
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.25,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: radius,
        ),
        child: Padding(
          padding: EdgeInsets.only(top: topInset),
          child: LiquidTank(
            level: level,
            color: scheme.surfaceContainerHigh,
            controller: controller,
            borderRadius: radius,
            waveHeight: 7,
            child: Padding(
              padding: EdgeInsets.only(left: sides.left, right: sides.right),
              child: Stack(
                children: [
                  Positioned(
                    top: 8,
                    left: 60,
                    right: AppSpacing.page,
                    height: 48,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: ExcludeSemantics(
                        excluding: titleAlpha < 0.5,
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleLarge?.copyWith(
                            color: ink.withValues(alpha: titleAlpha),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: lerpDouble(60, AppSpacing.xl, open),
                    right: AppSpacing.xl,
                    bottom: lerpDouble(8, 42, open),
                    height: lerpDouble(48, 92, open),
                    child: value == null
                        ? Align(
                            alignment: Alignment.bottomLeft,
                            child: Text(
                              'Noch offen',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.headlineLarge?.copyWith(
                                color: ink.withValues(alpha: shown),
                              ),
                            ),
                          )
                        : _Reading(
                            value: value,
                            digits: digits,
                            unit: unit,
                            size: lerpDouble(36, 96, open)!,
                            ink: ink,
                            fromZero: !entry.isEditing,
                          ),
                  ),
                  if (hint.isNotEmpty)
                    Positioned(
                      left: AppSpacing.xl,
                      right: AppSpacing.xl,
                      bottom: 18,
                      child: Text(
                        hint,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: ink.withValues(alpha: shown),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  if (consumption != null && average != null)
                    Positioned(
                      right: AppSpacing.page,
                      top: 0,
                      height: 64,
                      width: 96,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: ExcludeSemantics(
                          child: Text(
                            'Schnitt ${formatMetric(average!, 1)}',
                            maxLines: 1,
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: ink.withValues(
                                alpha: ((0.7 - openness) / 0.3).clamp(0, 1),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  // Last, so that no faded text ever covers it.
                  Positioned(
                    top: 8,
                    left: AppSpacing.xs,
                    child: BackButton(color: ink),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Reading extends StatelessWidget {
  const _Reading({
    required this.value,
    required this.digits,
    required this.unit,
    required this.size,
    required this.ink,
    required this.fromZero,
  });

  final double value;
  final int digits;
  final String unit;
  final double size;
  final Color ink;
  final bool fromZero;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '${formatMetric(value, digits)} $unit',
      excludeSemantics: true,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.bottomLeft,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            CountingNumber(
              value,
              key: ValueKey(unit),
              digits: digits,
              fromZero: fromZero,
              duration: AppMotion.slow,
              style: AppNumerals.style(size, color: ink),
            ),
            const SizedBox(width: AppSpacing.xs),
            Text(
              unit,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: ink,
                fontSize: lerpDouble(14, 18, ((size - 36) / 60).clamp(0, 1)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GroupTitle extends StatelessWidget {
  const _GroupTitle(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.md, bottom: AppSpacing.xs),
    child: Semantics(
      header: true,
      child: Text(title, style: Theme.of(context).textTheme.titleMedium),
    ),
  );
}

class _Pair extends StatelessWidget {
  const _Pair({required this.first, required this.second});
  static const _minWidth = 306;
  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth <
            _minWidth * MediaQuery.textScalerOf(context).scale(1)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              first,
              const SizedBox(height: AppSpacing.xs),
              second,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: first),
            const SizedBox(width: AppSpacing.xs),
            Expanded(child: second),
          ],
        );
      },
    );
  }
}

class _DayPicker extends StatelessWidget {
  const _DayPicker({
    super.key,
    required this.date,
    required this.onPick,
    required this.onOther,
  });

  final DateTime? date;
  final ValueChanged<DateTime> onPick;
  final VoidCallback onOther;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final today = DateUtils.dateOnly(DateTime.now());
    final yesterday = DateTime(today.year, today.month, today.day - 1);
    final date = this.date;
    final selected = date == null
        ? null
        : DateUtils.isSameDay(date, today)
        ? 0
        : DateUtils.isSameDay(date, yesterday)
        ? 1
        : 2;
    return Semantics(
      container: true,
      label: 'Tankdatum',
      child: Material(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        child: SizedBox(
          height: 48,
          child: Stack(
            children: [
              if (selected != null)
                AnimatedAlign(
                  duration: AppMotion.of(context, AppMotion.base),
                  curve: AppMotion.move,
                  alignment: Alignment(selected - 1.0, 0),
                  child: FractionallySizedBox(
                    widthFactor: 1 / 3,
                    heightFactor: 1,
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.xxs),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(AppRadii.pill),
                        ),
                      ),
                    ),
                  ),
                ),
              Row(
                children: [
                  _Day('Heute', selected == 0, () => onPick(today)),
                  _Day('Gestern', selected == 1, () => onPick(yesterday)),
                  _Day(
                    selected == 2
                        ? _short(date!, today)
                        : date == null
                        ? 'Tag wählen'
                        : 'Anderer Tag',
                    selected == 2,
                    onOther,
                    isError: date == null,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _short(DateTime date, DateTime today) {
    final long = formatDay(date, reference: today);
    return date.year == today.year && long.length <= 11
        ? long
        : '${date.day}.${date.month}.${date.year}';
  }
}

class _Day extends StatelessWidget {
  const _Day(this.label, this.selected, this.onTap, {this.isError = false});
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadii.pill),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: isError
                        ? scheme.error
                        : selected
                        ? scheme.onSurface
                        : scheme.onSurfaceVariant,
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

/// Swaps hints without a jump in the fields below.
class _HintSlot extends StatelessWidget {
  const _HintSlot({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => SmoothHeight(
    child: AnimatedSwitcher(
      duration: AppMotion.of(context, AppMotion.quick),
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.topLeft,
        children: [...previous, ?current],
      ),
      child: child,
    ),
  );
}

class _Hint extends StatelessWidget {
  const _Hint(this.text, {this.warning = false});
  final String text;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xxs,
        AppSpacing.sm,
        AppSpacing.xxs,
        AppSpacing.xxs,
      ),
      child: Semantics(
        liveRegion: warning,
        child: Text(
          text,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: warning ? cautionColor(scheme) : scheme.onSurfaceVariant,
            fontWeight: warning ? FontWeight.w600 : null,
          ),
        ),
      ),
    );
  }
}

class _Suggestion extends StatelessWidget {
  const _Suggestion({super.key, required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: PressScale(
        child: Material(
          color: scheme.primaryContainer,
          borderRadius: BorderRadius.circular(AppRadii.medium),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md,
                  vertical: AppSpacing.xs,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: scheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Icon(
                      Icons.add_rounded,
                      size: 22,
                      color: scheme.onPrimaryContainer,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MoreToggle extends StatelessWidget {
  const _MoreToggle({required this.open, required this.onTap});
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      button: true,
      expanded: open,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.small),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Row(
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    text: 'Mehr angeben',
                    style: theme.textTheme.titleMedium,
                    children: [
                      if (!open)
                        TextSpan(
                          text: '   Bordcomputer, Notiz',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              AnimatedRotation(
                turns: open ? 0.5 : 0,
                duration: AppMotion.of(context, AppMotion.base),
                curve: AppMotion.move,
                child: Icon(
                  Icons.expand_more_rounded,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
            ],
          ),
        ),
      ),
    );
  }
}

class _Calculation extends StatelessWidget {
  const _Calculation({required this.entry, required this.onCalculate});
  final FuelEntry entry;
  final VoidCallback onCalculate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (entry.canCalculate case final target?) {
      return Padding(
        padding: const EdgeInsets.only(top: AppSpacing.xs),
        child: FilledButton.tonal(
          onPressed: onCalculate,
          child: Text('${target.label} berechnen', textAlign: TextAlign.center),
        ),
      );
    }
    final calculated = entry.calculated;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xs,
        AppSpacing.md,
        AppSpacing.xs,
        AppSpacing.xxs,
      ),
      child: Text(
        calculated != null
            ? '${calculated.label} automatisch berechnet'
            : entry.isEditing
            ? 'Ändere nur die Werte, die du korrigieren möchtest.'
            : 'Zwei Angaben reichen. Die dritte wird berechnet.',
        style: theme.textTheme.bodyMedium?.copyWith(
          color: calculated != null
              ? scheme.onSurface
              : scheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
