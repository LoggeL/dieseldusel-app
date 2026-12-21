import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';

/// A few exclusive choices in one track, the marker slides to the new one.
/// Scrolls sideways when large type no longer fits.
class PillSwitch<T> extends StatefulWidget {
  const PillSwitch({
    super.key,
    required this.values,
    required this.value,
    required this.label,
    required this.onChanged,
    this.semanticLabel,
  });

  final List<T> values;
  final T value;
  final String Function(T value) label;
  final ValueChanged<T> onChanged;

  /// Read out instead of [label], where that is shortened.
  final String Function(T value)? semanticLabel;

  @override
  State<PillSwitch<T>> createState() => _PillSwitchState<T>();
}

class _PillSwitchState<T> extends State<PillSwitch<T>> {
  static const _inset = 4.0;
  late final _segments = {for (final v in widget.values) v: GlobalKey()};

  @override
  void didUpdateWidget(PillSwitch<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value == widget.value) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final segment = _segments[widget.value]!.currentContext;
      if (segment == null || !segment.mounted) return;
      // Only the switch itself may move, never the page around it.
      final scrollable = Scrollable.maybeOf(segment);
      if (scrollable == null || scrollable.widget.axis != Axis.horizontal) {
        return;
      }
      scrollable.position.ensureVisible(
        segment.findRenderObject()!,
        alignment: 0.5,
        duration: AppMotion.of(segment, AppMotion.base),
        curve: AppMotion.move,
      );
    });
  }

  void _select(T value) {
    if (value == widget.value) return;
    HapticFeedback.selectionClick();
    widget.onChanged(value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final scaler = MediaQuery.textScalerOf(context);
    final style = theme.textTheme.labelLarge!;
    final labels = [
      for (final value in widget.values)
        _measure(widget.label(value), style, scaler),
    ];
    final needed =
        labels.map((size) => size.width).reduce(math.max) + AppSpacing.md;
    final height = math.max(40.0, labels.first.height + AppSpacing.sm);

    return LayoutBuilder(
      builder: (context, constraints) {
        final count = widget.values.length;
        final available = (constraints.maxWidth - 2 * _inset) / count;
        final scrolls = available < needed;
        final segment = scrolls ? needed + AppSpacing.xs : available;
        final track = Container(
          width: segment * count + 2 * _inset,
          height: height + 2 * _inset,
          padding: const EdgeInsets.all(_inset),
          decoration: ShapeDecoration(
            color: scheme.surfaceContainerHigh,
            shape: const StadiumBorder(),
          ),
          child: Stack(
            children: [
              AnimatedPositioned(
                duration: AppMotion.of(context, AppMotion.base),
                curve: AppMotion.move,
                left: segment * widget.values.indexOf(widget.value),
                top: 0,
                bottom: 0,
                width: segment,
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    color: scheme.primary,
                    shape: const StadiumBorder(),
                  ),
                ),
              ),
              Row(
                children: [
                  for (final value in widget.values)
                    Semantics(
                      key: _segments[value],
                      button: true,
                      inMutuallyExclusiveGroup: true,
                      selected: value == widget.value,
                      label: (widget.semanticLabel ?? widget.label)(value),
                      excludeSemantics: true,
                      onTap: () => _select(value),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _select(value),
                        child: SizedBox(
                          width: segment,
                          height: height,
                          child: Center(
                            child: AnimatedDefaultTextStyle(
                              duration: AppMotion.of(context, AppMotion.base),
                              style: style.copyWith(
                                color: value == widget.value
                                    ? scheme.onPrimary
                                    : scheme.onSurfaceVariant,
                              ),
                              child: Text(
                                widget.label(value),
                                maxLines: 1,
                                softWrap: false,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
        if (!scrolls) return track;
        return ClipRRect(
          borderRadius: BorderRadius.circular(height),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: track,
          ),
        );
      },
    );
  }
}

Size _measure(String text, TextStyle style, TextScaler scaler) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
    maxLines: 1,
  )..layout();
  final size = painter.size;
  painter.dispose();
  return size;
}
