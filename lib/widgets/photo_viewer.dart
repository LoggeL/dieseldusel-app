import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../models/scan_photo.dart';
import '../platform/platform.dart';
import '../theme/app_theme.dart';

/// Opens [photos] full screen. If [context] contains a [PhotoThumbnail] of
/// the visible photo, the picture grows out of it and returns to it.
///
/// This flight is not a [Hero]: heroes only work between page routes, and
/// the container that opens a stop is none.
Future<void> showPhotoViewer(
  BuildContext context,
  List<ScanPhoto> photos, {
  int initialIndex = 0,
}) async {
  if (photos.isEmpty) return;
  final index = initialIndex.clamp(0, photos.length - 1);
  await Navigator.push<void>(
    context,
    PageRouteBuilder(
      opaque: false,
      fullscreenDialog: true,
      transitionDuration: AppMotion.of(context, AppMotion.base),
      reverseTransitionDuration: AppMotion.of(context, AppMotion.base),
      pageBuilder: (_, animation, _) => _PhotoViewer(
        photos: List.unmodifiable(photos),
        initialIndex: index,
        origin: context,
        animation: animation,
      ),
    ),
  );
}

/// A bounded preview shared by the entry form, details and logbook.
class PhotoThumbnail extends StatefulWidget {
  const PhotoThumbnail({
    super.key,
    required this.photo,
    this.onTap,
    this.cacheWidth = 512,
    this.radius = AppRadii.small,
  });

  final ScanPhoto photo;
  final VoidCallback? onTap;
  final int cacheWidth;
  final double radius;

  @override
  State<PhotoThumbnail> createState() => _PhotoThumbnailState();
}

class _PhotoThumbnailState extends State<PhotoThumbnail> {
  static final _mounted = <_PhotoThumbnailState>{};

  /// The thumbnail of [photo] below [origin]. The same photo may also be
  /// mounted on another tab or behind an opened container.
  static _PhotoThumbnailState? find(BuildContext origin, ScanPhoto photo) {
    if (!origin.mounted) return null;
    for (final state in _mounted) {
      if (state.widget.photo.path != photo.path) continue;
      var inside = false;
      state.context.visitAncestorElements((element) {
        inside = element == origin;
        return !inside;
      });
      if (inside) return state;
    }
    return null;
  }

  bool _lifted = false;

  /// Hides the thumbnail while its picture is in the viewer.
  set lifted(bool value) {
    if (mounted && value != _lifted) setState(() => _lifted = value);
  }

  RenderImage? get _picture {
    RenderImage? result;
    void visit(RenderObject object) {
      if (object is RenderImage) result ??= object;
      if (result == null) object.visitChildren(visit);
    }

    context.findRenderObject()?.visitChildren(visit);
    return result;
  }

  /// The decoded preview, if it has been loaded already.
  ui.Image? cloneImage() => _picture?.image?.clone();

  Rect? rectIn(RenderBox ancestor) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final rect = MatrixUtils.transformRect(
      box.getTransformTo(ancestor),
      Offset.zero & box.size,
    );
    return rect.overlaps(Offset.zero & ancestor.size) ? rect : null;
  }

  @override
  void initState() {
    super.initState();
    _mounted.add(this);
  }

  @override
  void dispose() {
    _mounted.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final photo = widget.photo;
    final onTap = widget.onTap;
    return Semantics(
      button: onTap != null,
      image: true,
      label: onTap == null
          ? photo.kind.label
          : '${photo.kind.label} vergrößern',
      child: Opacity(
        opacity: _lifted ? 0 : 1,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(widget.radius),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image(
                image: ResizeImage.resizeIfNeeded(
                  widget.cacheWidth,
                  null,
                  photoProvider(photo.path),
                ),
                key: ValueKey(photo.path),
                fit: BoxFit.cover,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => ColoredBox(
                  color: Theme.of(context).colorScheme.surfaceContainerHigh,
                  child: const Icon(Icons.broken_image_outlined),
                ),
              ),
              if (onTap != null)
                Material(
                  type: MaterialType.transparency,
                  child: InkWell(onTap: onTap),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PhotoViewer extends StatefulWidget {
  const _PhotoViewer({
    required this.photos,
    required this.initialIndex,
    required this.origin,
    required this.animation,
  });

  final List<ScanPhoto> photos;
  final int initialIndex;
  final BuildContext origin;
  final Animation<double> animation;

  @override
  State<_PhotoViewer> createState() => _PhotoViewerState();
}

/// A picture on its way between the thumbnail and the viewer.
class _Flight {
  _Flight(this.image, this.thumbnail, this.shown, this.radius);

  final ui.Image image;
  final Rect thumbnail;
  final Rect shown;
  final double radius;
}

class _PhotoViewerState extends State<_PhotoViewer>
    with SingleTickerProviderStateMixin {
  static const _dismissDistance = 110.0;
  static const _dismissVelocity = 700.0;

  late int _index = widget.initialIndex;
  late final _pages = PageController(initialPage: _index);
  late final _transforms = List.generate(
    widget.photos.length,
    (_) => TransformationController()..addListener(_checkZoom),
  );
  late final _release = AnimationController(
    vsync: this,
    duration: AppMotion.base,
  );
  bool _zoomed = false;
  Offset? _tap;
  final _viewerKey = GlobalKey();

  /// Vertical distance of the finger while pulling the photo away.
  final _pull = ValueNotifier<double>(0);
  double _pullStart = 0;

  _Flight? _flight;
  _PhotoThumbnailState? _lifted;
  ui.Image? _preview;
  bool _prepared = false;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _release.addListener(() {
      final t = AppMotion.enter.transform(_release.value);
      _pull.value = _pullStart * (1 - t);
    });
    widget.animation.addStatusListener(_routeChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_prepared) return;
    _prepared = true;
    final source = _PhotoThumbnailState.find(
      widget.origin,
      widget.photos[_index],
    );
    _preview = source?.cloneImage();
    if (AppMotion.reduced(context)) return;
    _takeOff(source, Matrix4.identity());
  }

  /// [placement] is where zooming or pulling has moved the page.
  void _takeOff(_PhotoThumbnailState? source, Matrix4 placement) {
    _dropFlight();
    final navigator = Navigator.of(context).context.findRenderObject();
    if (source == null || navigator is! RenderBox) return;
    final rect = source.rectIn(navigator);
    final image = source.cloneImage();
    if (rect == null || image == null) {
      image?.dispose();
      return;
    }
    final screen = navigator.size;
    final fitted = applyBoxFit(
      BoxFit.contain,
      Size(image.width.toDouble(), image.height.toDouble()),
      screen,
    ).destination;
    final shown = Alignment.center.inscribe(fitted, Offset.zero & screen);
    _flight = _Flight(
      image,
      rect,
      MatrixUtils.transformRect(placement, shown),
      source.widget.radius,
    );
    _lifted = source;
    // The thumbnail belongs to a route that may be building right now.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (identical(_lifted, source)) source.lifted = true;
    });
  }

  void _dropFlight() {
    _flight?.image.dispose();
    _flight = null;
    _lifted?.lifted = false;
    _lifted = null;
  }

  void _routeChanged(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      if (mounted) setState(_dropFlight);
    } else if (status == AnimationStatus.reverse && !_closing) {
      _closing = true;
      if (!mounted || AppMotion.reduced(context)) return;
      final box = _viewerKey.currentContext?.size;
      setState(() {
        _takeOff(
          _PhotoThumbnailState.find(widget.origin, widget.photos[_index]),
          box == null
              ? Matrix4.identity()
              : (_pullTransform(box)..multiply(_transforms[_index].value)),
        );
      });
    }
  }

  void _checkZoom() {
    final zoomed = _transforms[_index].value.getMaxScaleOnAxis() > 1.01;
    if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
  }

  void _toggleZoom([Offset? point]) {
    final center =
        point ?? _viewerKey.currentContext!.size!.center(Offset.zero);
    const scale = 2.5;
    _transforms[_index].value = _zoomed
        ? Matrix4.identity()
        : (Matrix4.identity()
            ..translateByDouble(
              center.dx * (1 - scale),
              center.dy * (1 - scale),
              0,
              1,
            )
            ..scaleByDouble(scale, scale, 1, 1));
  }

  void _moveTo(int index) {
    HapticFeedback.selectionClick();
    if (AppMotion.reduced(context)) return _pages.jumpToPage(index);
    _pages.animateToPage(
      index,
      duration: AppMotion.base,
      curve: AppMotion.enter,
    );
  }

  /// 0 at rest, 1 once the photo has been pulled far away.
  double _pullAmount(double height) =>
      (_pull.value.abs() / math.max(height * 0.45, 1)).clamp(0, 1);

  Matrix4 _pullTransform(Size size) {
    final scale = 1 - _pullAmount(size.height) * 0.28;
    return Matrix4.identity()
      ..translateByDouble(
        size.width / 2 * (1 - scale),
        size.height / 2 * (1 - scale) + _pull.value,
        0,
        1,
      )
      ..scaleByDouble(scale, scale, 1, 1);
  }

  void _pullEnd(double velocity) {
    if (ModalRoute.of(context)?.isCurrent == false) return;
    final flung =
        velocity.abs() > _dismissVelocity && velocity.sign == _pull.value.sign;
    if (_pull.value.abs() > _dismissDistance || flung) {
      Navigator.pop(context);
      return;
    }
    _pullStart = _pull.value;
    if (AppMotion.reduced(context)) {
      _pull.value = 0;
    } else {
      _release.forward(from: 0);
    }
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_routeChanged);
    final lifted = _lifted;
    _lifted = null;
    _dropFlight();
    if (lifted != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        lifted.lifted = false;
      });
    }
    _preview?.dispose();
    _release.dispose();
    _pull.dispose();
    _pages.dispose();
    for (final transform in _transforms) {
      transform.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final motion = Listenable.merge([widget.animation, _pull]);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Material(
        type: MaterialType.transparency,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final size = constraints.biggest;
            return Stack(
              fit: StackFit.expand,
              children: [
                AnimatedBuilder(
                  animation: motion,
                  builder: (_, _) => ColoredBox(
                    color: Colors.black.withValues(
                      alpha:
                          widget.animation.value *
                          (1 - _pullAmount(size.height) * 0.75),
                    ),
                  ),
                ),
                AnimatedBuilder(
                  animation: motion,
                  builder: (_, child) {
                    final arriving = _flight == null
                        ? Curves.easeOut.transform(widget.animation.value)
                        : widget.animation.isCompleted
                        ? 1.0
                        : 0.0;
                    return Opacity(
                      opacity: arriving,
                      child: Transform(
                        transform: _pullTransform(size),
                        child: child,
                      ),
                    );
                  },
                  child: _photoPages(),
                ),
                if (_flight case final flight?)
                  AnimatedBuilder(
                    animation: widget.animation,
                    builder: (_, _) => widget.animation.isCompleted
                        ? const SizedBox.shrink()
                        : _flying(flight),
                  ),
                AnimatedBuilder(
                  animation: motion,
                  builder: (_, child) => Opacity(
                    opacity:
                        widget.animation.value *
                        (1 - _pullAmount(size.height) * 2).clamp(0, 1),
                    child: child,
                  ),
                  child: _controls(context),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _flying(_Flight flight) {
    final t = AppMotion.move.transform(widget.animation.value);
    return Stack(
      children: [
        Positioned.fromRect(
          rect: Rect.lerp(flight.thumbnail, flight.shown, t)!,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(flight.radius * (1 - t)),
            child: RawImage(
              image: flight.image,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.medium,
            ),
          ),
        ),
      ],
    );
  }

  Widget _photoPages() {
    final photos = widget.photos;
    return GestureDetector(
      onVerticalDragStart: _zoomed ? null : (_) => _release.stop(),
      onVerticalDragUpdate: _zoomed
          ? null
          : (details) => _pull.value += details.primaryDelta ?? 0,
      onVerticalDragEnd: _zoomed
          ? null
          : (details) => _pullEnd(details.primaryVelocity ?? 0),
      child: PageView.builder(
        key: _viewerKey,
        controller: _pages,
        physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
        itemCount: photos.length,
        onPageChanged: (index) {
          _transforms[_index].value = Matrix4.identity();
          setState(() => _index = index);
        },
        itemBuilder: (_, index) => GestureDetector(
          onDoubleTapDown: (details) => _tap = details.localPosition,
          onDoubleTap: () => _toggleZoom(_tap),
          child: InteractiveViewer(
            transformationController: _transforms[index],
            panEnabled: _zoomed,
            maxScale: 6,
            // A very fast flick is won by the zoom recognizer instead.
            onInteractionUpdate: (details) {
              if (_zoomed || details.pointerCount != 1) return;
              _release.stop();
              _pull.value += details.focalPointDelta.dy;
            },
            onInteractionEnd: (details) {
              if (_pull.value != 0) {
                _pullEnd(details.velocity.pixelsPerSecond.dy);
              }
            },
            child: Image(
              image: photoProvider(photos[index].path),
              semanticLabel: photos[index].kind.label,
              fit: BoxFit.contain,
              // The preview bridges the time until the original is decoded.
              frameBuilder: (_, child, frame, _) =>
                  frame == null &&
                      _preview != null &&
                      index == widget.initialIndex
                  ? RawImage(image: _preview, fit: BoxFit.contain)
                  : child,
              errorBuilder: (_, _, _) => const Center(
                child: Text(
                  'Foto nicht verfügbar',
                  style: TextStyle(color: Colors.white),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _controls(BuildContext context) {
    final photos = widget.photos;
    final style = IconButton.styleFrom(
      foregroundColor: Colors.white,
      disabledForegroundColor: Colors.white38,
      backgroundColor: Colors.transparent,
    );
    return SafeArea(
      minimum: const EdgeInsets.all(AppSpacing.sm),
      child: Column(
        children: [
          Row(
            children: [
              _Glass(
                child: IconButton(
                  tooltip: 'Schließen',
                  style: style,
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.xs,
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      photos[_index].kind.label,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: Colors.white,
                        shadows: const [
                          Shadow(blurRadius: 12, color: Colors.black),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              _Glass(
                child: IconButton(
                  tooltip: _zoomed ? 'Zoom zurücksetzen' : 'Vergrößern',
                  style: style,
                  onPressed: () => _toggleZoom(),
                  icon: Icon(
                    _zoomed ? Icons.zoom_out_rounded : Icons.zoom_in_rounded,
                  ),
                ),
              ),
            ],
          ),
          const Spacer(),
          if (photos.length > 1)
            _Glass(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Vorheriges Foto',
                    style: style,
                    onPressed: _index > 0 ? () => _moveTo(_index - 1) : null,
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                  Flexible(
                    child: Text(
                      '${_index + 1} / ${photos.length}',
                      style: AppNumerals.style(19, color: Colors.white),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Nächstes Foto',
                    style: style,
                    onPressed: _index < photos.length - 1
                        ? () => _moveTo(_index + 1)
                        : null,
                    icon: const Icon(Icons.chevron_right_rounded),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Keeps the controls legible on top of white receipts.
class _Glass extends StatelessWidget {
  const _Glass({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0xB3101618),
    shape: const StadiumBorder(),
    clipBehavior: Clip.antiAlias,
    child: child,
  );
}
