import 'dart:io';

import 'package:flutter/material.dart';

import '../models/scan_photo.dart';
import '../theme/app_theme.dart';

Future<void> showPhotoViewer(
  BuildContext context,
  List<ScanPhoto> photos, {
  int initialIndex = 0,
}) async {
  if (photos.isEmpty) return;
  await Navigator.push<void>(
    context,
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => _PhotoViewer(
        photos: List.unmodifiable(photos),
        initialIndex: initialIndex.clamp(0, photos.length - 1),
      ),
    ),
  );
}

/// A bounded preview shared by the entry form, details and logbook.
class PhotoThumbnail extends StatelessWidget {
  const PhotoThumbnail({
    super.key,
    required this.photo,
    this.onTap,
    this.cacheWidth = 512,
  });

  final ScanPhoto photo;
  final VoidCallback? onTap;
  final int cacheWidth;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(AppRadii.small);
    return Semantics(
      button: onTap != null,
      image: true,
      label: onTap == null
          ? photo.kind.label
          : '${photo.kind.label} vergrößern',
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.file(
              File(photo.path),
              key: ValueKey(photo.path),
              fit: BoxFit.cover,
              cacheWidth: cacheWidth,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => ColoredBox(
                color: Theme.of(context).colorScheme.surfaceContainerHigh,
                child: const Icon(Icons.broken_image_outlined),
              ),
            ),
            if (onTap != null)
              Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: onTap,
                  child: const Align(
                    alignment: Alignment.bottomRight,
                    child: Padding(
                      padding: EdgeInsets.all(AppSpacing.xs),
                      child: CircleAvatar(
                        radius: 15,
                        backgroundColor: Colors.black54,
                        child: Icon(
                          Icons.open_in_full_rounded,
                          size: 16,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PhotoViewer extends StatefulWidget {
  const _PhotoViewer({required this.photos, required this.initialIndex});

  final List<ScanPhoto> photos;
  final int initialIndex;

  @override
  State<_PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<_PhotoViewer> {
  late int _index = widget.initialIndex;
  late final _pages = PageController(initialPage: _index);
  late final _transforms = List.generate(
    widget.photos.length,
    (_) => TransformationController()..addListener(_checkZoom),
  );
  bool _zoomed = false;
  Offset? _tap;
  final _viewerKey = GlobalKey();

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
    _pages.animateToPage(
      index,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    _pages.dispose();
    for (final transform in _transforms) {
      transform.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final photos = widget.photos;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        leading: IconButton(
          tooltip: 'Schließen',
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.close_rounded),
        ),
        title: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            photos[_index].kind.label,
            style: const TextStyle(color: Colors.white),
          ),
        ),
        actions: [
          IconButton(
            tooltip: _zoomed ? 'Zoom zurücksetzen' : 'Vergrößern',
            onPressed: () => _toggleZoom(),
            icon: Icon(
              _zoomed ? Icons.zoom_out_rounded : Icons.zoom_in_rounded,
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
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
                    child: Image.file(
                      File(photos[index].path),
                      semanticLabel: photos[index].kind.label,
                      fit: BoxFit.contain,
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
            ),
            if (photos.length > 1)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    tooltip: 'Vorheriges Foto',
                    color: Colors.white,
                    disabledColor: Colors.white38,
                    onPressed: _index > 0 ? () => _moveTo(_index - 1) : null,
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                  Flexible(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.md,
                      ),
                      child: Text(
                        '${_index + 1} / ${photos.length}',
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Nächstes Foto',
                    color: Colors.white,
                    disabledColor: Colors.white38,
                    onPressed: _index < photos.length - 1
                        ? () => _moveTo(_index + 1)
                        : null,
                    icon: const Icon(Icons.chevron_right_rounded),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
