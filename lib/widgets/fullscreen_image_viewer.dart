import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../utils/image_compress_helper.dart';
import '../utils/image_share_helper.dart';

/// Full-screen zoomable & rotatable image viewer supporting single or multiple
/// images, reliable pinch-to-zoom, double-tap zoom, +/- zoom buttons, 90°
/// per-photo rotation, smooth pan gestures, and multi-page navigation.
class FullScreenImageViewer extends StatefulWidget {
  final String? imageBase64;
  final List<String>? imagesBase64;
  final int initialIndex;
  final String title;
  final String? subtitle;

  const FullScreenImageViewer({
    super.key,
    this.imageBase64,
    this.imagesBase64,
    this.initialIndex = 0,
    required this.title,
    this.subtitle,
  }) : assert(
         imageBase64 != null || imagesBase64 != null,
         'Provide either imageBase64 or imagesBase64',
       );

  @override
  State<FullScreenImageViewer> createState() => _FullScreenImageViewerState();
}

class _FullScreenImageViewerState extends State<FullScreenImageViewer> {
  late PageController _pageController;
  late int _currentIndex;

  // Track active pointer count & zoom state without rebuilding full trees mid-gesture.
  final ValueNotifier<double> _zoomScaleNotifier = ValueNotifier<double>(1.0);
  final ValueNotifier<bool> _lockPageSwipeNotifier = ValueNotifier<bool>(false);
  final Set<int> _activePointers = {};

  // Per-page references and rotation turns (quarterTurns mod 4).
  final Map<int, _ZoomableImagePageState> _pageStates = {};
  final Map<int, int> _quarterTurns = {};

  List<String> get _images {
    if (widget.imagesBase64 != null && widget.imagesBase64!.isNotEmpty) {
      return widget.imagesBase64!;
    }
    if (widget.imageBase64 != null && widget.imageBase64!.isNotEmpty) {
      return [widget.imageBase64!];
    }
    return const [];
  }

  @override
  void initState() {
    super.initState();
    final total = _images.length;
    _currentIndex = total > 0 ? widget.initialIndex.clamp(0, total - 1) : 0;
    _pageController = PageController(initialPage: _currentIndex);
  }

  @override
  void dispose() {
    _pageController.dispose();
    _zoomScaleNotifier.dispose();
    _lockPageSwipeNotifier.dispose();
    super.dispose();
  }

  void _registerPageState(int index, _ZoomableImagePageState state) {
    _pageStates[index] = state;
  }

  void _unregisterPageState(int index) {
    _pageStates.remove(index);
  }

  void _syncSwipeLock() {
    final shouldLock =
        _zoomScaleNotifier.value > 1.03 || _activePointers.length >= 2;
    if (_lockPageSwipeNotifier.value != shouldLock) {
      _lockPageSwipeNotifier.value = shouldLock;
    }
  }

  void _onScaleChanged(double scale) {
    final clamped = scale.clamp(1.0, 6.0);
    if ((_zoomScaleNotifier.value - clamped).abs() > 0.01) {
      _zoomScaleNotifier.value = clamped;
    }
    _syncSwipeLock();
  }

  void _resetCurrentZoom() {
    _pageStates[_currentIndex]?.resetZoom();
    _zoomScaleNotifier.value = 1.0;
    _syncSwipeLock();
  }

  void _rotateCurrent(int deltaQuarterTurns) {
    setState(() {
      final current = _quarterTurns[_currentIndex] ?? 0;
      _quarterTurns[_currentIndex] = (current + deltaQuarterTurns) % 4;
    });
    _resetCurrentZoom();
  }

  void _zoomInCurrent() {
    _pageStates[_currentIndex]?.zoomByStep(1.5);
  }

  void _zoomOutCurrent() {
    _pageStates[_currentIndex]?.zoomByStep(1 / 1.5);
  }

  void _goToPrevious() {
    if (_currentIndex > 0) {
      _resetCurrentZoom();
      final prevIdx = _currentIndex - 1;
      if (_pageController.hasClients) {
        _pageController.animateToPage(
          prevIdx,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeInOutCubic,
        );
      } else {
        setState(() => _currentIndex = prevIdx);
      }
    }
  }

  void _goToNext() {
    if (_currentIndex < _images.length - 1) {
      _resetCurrentZoom();
      final nextIdx = _currentIndex + 1;
      if (_pageController.hasClients) {
        _pageController.animateToPage(
          nextIdx,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeInOutCubic,
        );
      } else {
        setState(() => _currentIndex = nextIdx);
      }
    }
  }

  void _onPageChanged(int index) {
    _resetCurrentZoom();
    setState(() {
      _currentIndex = index;
    });
  }

  Future<void> _shareCurrentImage() async {
    final images = _images;
    if (images.isEmpty || _currentIndex >= images.length) return;
    final src = images[_currentIndex].trim();
    Uint8List? bytes;
    if (src.startsWith('http://') || src.startsWith('https://')) {
      try {
        final res = await http.get(Uri.parse(src));
        if (res.statusCode == 200) bytes = res.bodyBytes;
      } catch (_) {}
    } else {
      bytes = ImageCompressHelper.safeBase64Decode(src);
    }
    if (bytes == null) return;

    final sanitizedTitle = widget.title.replaceAll(
      RegExp(r'[^a-zA-Z0-9_\-]'),
      '_',
    );
    final filename = '${sanitizedTitle}_${_currentIndex + 1}.jpg';

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Sharing photo...'),
          duration: Duration(milliseconds: 1000),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }

    await ImageShareHelper.shareOrDownloadImage(
      bytes,
      filename: filename,
      title: widget.title,
    );
  }

  @override
  Widget build(BuildContext context) {
    final images = _images;
    final hasMultiple = images.length > 1;

    final displayTitle = hasMultiple
        ? '${widget.title} (${_currentIndex + 1}/${images.length})'
        : widget.title;

    return Scaffold(
      backgroundColor: const Color(0xFF0A0F1D),
      appBar: AppBar(
        backgroundColor: Colors.black.withValues(alpha: 0.78),
        elevation: 0,
        foregroundColor: Colors.white,
        titleSpacing: 4,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              displayTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
            if (widget.subtitle != null)
              Text(
                widget.subtitle!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, color: Colors.white70),
              ),
          ],
        ),
        actions: [
          if (images.isNotEmpty) ...[
            IconButton(
              key: const ValueKey('viewer_rotate_left_btn'),
              icon: const Icon(
                Icons.rotate_left_rounded,
                size: 22,
                color: Colors.white,
              ),
              tooltip: 'Rotate Left 90°',
              onPressed: () => _rotateCurrent(-1),
            ),
            IconButton(
              key: const ValueKey('viewer_rotate_right_btn'),
              icon: const Icon(
                Icons.rotate_right_rounded,
                size: 22,
                color: Colors.white,
              ),
              tooltip: 'Rotate Right 90°',
              onPressed: () => _rotateCurrent(1),
            ),
          ],
          IconButton(
            key: const ValueKey('viewer_share_btn'),
            icon: const Icon(
              Icons.share_outlined,
              size: 21,
              color: Colors.white,
            ),
            tooltip: 'Share via WhatsApp',
            onPressed: _shareCurrentImage,
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Listener(
        onPointerDown: (e) {
          _activePointers.add(e.pointer);
          _syncSwipeLock();
        },
        onPointerUp: (e) {
          _activePointers.remove(e.pointer);
          _syncSwipeLock();
        },
        onPointerCancel: (e) {
          _activePointers.remove(e.pointer);
          _syncSwipeLock();
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            // 1. FULL-CANVAS ZOOMABLE / ROTATABLE PHOTO(S)
            if (images.isEmpty)
              const Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.broken_image, size: 54, color: Colors.white54),
                    SizedBox(height: 12),
                    Text(
                      'No image data available',
                      style: TextStyle(color: Colors.white70),
                    ),
                  ],
                ),
              )
            else if (images.length == 1)
              _ZoomableImagePage(
                key: const ValueKey('zoom-single-page'),
                imageBase64: images.first,
                quarterTurns: _quarterTurns[0] ?? 0,
                multiPointerNotifier: _lockPageSwipeNotifier,
                onScaleChanged: _onScaleChanged,
                onStateCreated: (state) => _registerPageState(0, state),
                onStateDisposed: () => _unregisterPageState(0),
              )
            else
              ValueListenableBuilder<bool>(
                valueListenable: _lockPageSwipeNotifier,
                builder: (context, lockSwipe, _) {
                  return PageView.builder(
                    controller: _pageController,
                    physics: lockSwipe
                        ? const NeverScrollableScrollPhysics()
                        : const BouncingScrollPhysics(),
                    itemCount: images.length,
                    onPageChanged: _onPageChanged,
                    itemBuilder: (context, index) {
                      return _ZoomableImagePage(
                        key: ValueKey('zoom-page-$index'),
                        imageBase64: images[index],
                        quarterTurns: _quarterTurns[index] ?? 0,
                        multiPointerNotifier: _lockPageSwipeNotifier,
                        onScaleChanged: (scale) {
                          if (_currentIndex == index) {
                            _onScaleChanged(scale);
                          }
                        },
                        onStateCreated: (state) =>
                            _registerPageState(index, state),
                        onStateDisposed: () => _unregisterPageState(index),
                      );
                    },
                  );
                },
              ),

            // 2. PREVIOUS BUTTON (hidden while zoomed in so it doesn't cover bill text)
            if (hasMultiple && _currentIndex > 0)
              Positioned(
                left: 12,
                top: 0,
                bottom: 0,
                child: ValueListenableBuilder<double>(
                  valueListenable: _zoomScaleNotifier,
                  builder: (context, scale, child) {
                    if (scale > 1.05) return const SizedBox.shrink();
                    return child!;
                  },
                  child: Center(
                    child: Material(
                      color: Colors.black.withValues(alpha: 0.65),
                      shape: const CircleBorder(),
                      elevation: 6,
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: _goToPrevious,
                        child: Container(
                          width: 46,
                          height: 46,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Colors.white38,
                              width: 1.2,
                            ),
                          ),
                          child: const Icon(
                            Icons.chevron_left_rounded,
                            size: 32,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),

            // 3. NEXT BUTTON
            if (hasMultiple && _currentIndex < images.length - 1)
              Positioned(
                right: 12,
                top: 0,
                bottom: 0,
                child: ValueListenableBuilder<double>(
                  valueListenable: _zoomScaleNotifier,
                  builder: (context, scale, child) {
                    if (scale > 1.05) return const SizedBox.shrink();
                    return child!;
                  },
                  child: Center(
                    child: Material(
                      color: Colors.black.withValues(alpha: 0.65),
                      shape: const CircleBorder(),
                      elevation: 6,
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: _goToNext,
                        child: Container(
                          width: 46,
                          height: 46,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Colors.white38,
                              width: 1.2,
                            ),
                          ),
                          child: const Icon(
                            Icons.chevron_right_rounded,
                            size: 32,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),

            // 4. BOTTOM INDICATOR, ZOOM & ROTATE CONTROLS
            Positioned(
              bottom: 18,
              left: 12,
              right: 12,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (hasMultiple)
                    Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Colors.white12),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: List.generate(images.length, (i) {
                          final isActive = i == _currentIndex;
                          return GestureDetector(
                            onTap: () {
                              if (i != _currentIndex) {
                                _resetCurrentZoom();
                                _pageController.animateToPage(
                                  i,
                                  duration: const Duration(milliseconds: 280),
                                  curve: Curves.easeInOutCubic,
                                );
                              }
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 200),
                              margin: const EdgeInsets.symmetric(horizontal: 4),
                              width: isActive ? 18 : 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: isActive
                                    ? Colors.amberAccent
                                    : Colors.white38,
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                          );
                        }),
                      ),
                    ),

                  if (images.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.78),
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: Colors.white24),
                      ),
                      child: ValueListenableBuilder<double>(
                        valueListenable: _zoomScaleNotifier,
                        builder: (context, scale, _) {
                          final zoomPct = (scale * 100).round();
                          return Wrap(
                            alignment: WrapAlignment.center,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              if (hasMultiple) ...[
                                const Icon(
                                  Icons.photo_library_outlined,
                                  size: 13,
                                  color: Colors.amberAccent,
                                ),
                                Text(
                                  '${_currentIndex + 1}/${images.length}',
                                  style: const TextStyle(
                                    color: Colors.amberAccent,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const Text(
                                  '•',
                                  style: TextStyle(color: Colors.white38),
                                ),
                              ],
                              _ViewerMiniButton(
                                buttonKey: const ValueKey('viewer_zoom_out_btn'),
                                icon: Icons.zoom_out_rounded,
                                tooltip: 'Zoom Out',
                                onTap: scale > 1.02 ? _zoomOutCurrent : null,
                              ),
                              InkWell(
                                key: const ValueKey('viewer_zoom_reset_btn'),
                                onTap: scale > 1.02 ? _resetCurrentZoom : null,
                                borderRadius: BorderRadius.circular(10),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: scale > 1.02
                                        ? Colors.amberAccent.withValues(
                                            alpha: 0.18,
                                          )
                                        : Colors.white10,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    '$zoomPct%',
                                    style: TextStyle(
                                      color: scale > 1.02
                                          ? Colors.amberAccent
                                          : Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ),
                              _ViewerMiniButton(
                                buttonKey: const ValueKey('viewer_zoom_in_btn'),
                                icon: Icons.zoom_in_rounded,
                                tooltip: 'Zoom In',
                                onTap: scale < 5.9 ? _zoomInCurrent : null,
                              ),
                              const Text(
                                '•',
                                style: TextStyle(color: Colors.white38),
                              ),
                              _ViewerMiniButton(
                                buttonKey: const ValueKey(
                                  'viewer_bottom_rotate_btn',
                                ),
                                icon: Icons.rotate_right_rounded,
                                tooltip: 'Rotate 90°',
                                label: 'Rotate',
                                onTap: () => _rotateCurrent(1),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  const SizedBox(height: 4),
                  const Text(
                    'Double-tap or pinch to zoom',
                    style: TextStyle(
                      color: Colors.white60,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ViewerMiniButton extends StatelessWidget {
  final Key? buttonKey;
  final IconData icon;
  final String tooltip;
  final String? label;
  final VoidCallback? onTap;

  const _ViewerMiniButton({
    this.buttonKey,
    required this.icon,
    required this.tooltip,
    this.label,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        key: buttonKey,
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
          decoration: BoxDecoration(
            color: enabled
                ? Colors.white.withValues(alpha: 0.14)
                : Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 16,
                color: enabled ? Colors.white : Colors.white38,
              ),
              if (label != null) ...[
                const SizedBox(width: 4),
                Text(
                  label!,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: enabled ? Colors.white : Colors.white38,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Dedicated single-page zoomable & rotatable image container.
/// Uses the entire viewport bounds as the interactive hit-test target so
/// pinch-to-zoom and double-tap gestures always register reliably.
class _ZoomableImagePage extends StatefulWidget {
  final String imageBase64;
  final int quarterTurns;
  final ValueNotifier<bool> multiPointerNotifier;
  final ValueChanged<double> onScaleChanged;
  final void Function(_ZoomableImagePageState state) onStateCreated;
  final VoidCallback onStateDisposed;

  const _ZoomableImagePage({
    super.key,
    required this.imageBase64,
    required this.quarterTurns,
    required this.multiPointerNotifier,
    required this.onScaleChanged,
    required this.onStateCreated,
    required this.onStateDisposed,
  });

  @override
  State<_ZoomableImagePage> createState() => _ZoomableImagePageState();
}

class _ZoomableImagePageState extends State<_ZoomableImagePage>
    with SingleTickerProviderStateMixin {
  final TransformationController _controller = TransformationController();
  late AnimationController _animController;
  Animation<Matrix4>? _anim;

  Offset _doubleTapPosition = Offset.zero;
  Size _viewportSize = Size.zero;
  double _currentScale = 1.0;

  @override
  void initState() {
    super.initState();
    widget.onStateCreated(this);
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    )..addListener(_onAnimTick);
    _controller.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    widget.onStateDisposed();
    _controller.removeListener(_onControllerChanged);
    _animController.removeListener(_onAnimTick);
    _controller.dispose();
    _animController.dispose();
    super.dispose();
  }

  void _onAnimTick() {
    final a = _anim;
    if (a != null) {
      _controller.value = a.value;
    }
  }

  void _onControllerChanged() {
    final nextScale = _controller.value.getMaxScaleOnAxis().clamp(1.0, 6.0);
    final wasZoomed = _currentScale > 1.03;
    final isNowZoomed = nextScale > 1.03;
    _currentScale = nextScale;
    widget.onScaleChanged(nextScale);
    if (wasZoomed != isNowZoomed && mounted) {
      setState(() {});
    }
  }

  void resetZoom() {
    _animateToMatrix(Matrix4.identity());
  }

  void zoomByStep(double factor) {
    final nextScale = (_currentScale * factor).clamp(1.0, 6.0);
    if (nextScale <= 1.03) {
      resetZoom();
      return;
    }
    final focal = _viewportSize.isEmpty
        ? Offset.zero
        : Offset(_viewportSize.width / 2, _viewportSize.height / 2);
    _zoomToFocalPoint(nextScale, focal);
  }

  void _animateToMatrix(Matrix4 target) {
    _animController.stop();
    final start = Matrix4.copy(_controller.value);
    _anim = Matrix4Tween(begin: start, end: target).animate(
      CurvedAnimation(parent: _animController, curve: Curves.easeOutCubic),
    );
    _animController.forward(from: 0.0);
  }

  void _zoomToFocalPoint(double targetScale, Offset viewportPoint) {
    if (_viewportSize.isEmpty) {
      final fallback = Matrix4.identity()
        ..setEntry(0, 0, targetScale)
        ..setEntry(1, 1, targetScale);
      _animateToMatrix(fallback);
      return;
    }
    // Convert viewport focal point to scene coordinates, then align back at targetScale.
    final scenePoint = _controller.toScene(viewportPoint);
    final rawX = viewportPoint.dx - scenePoint.dx * targetScale;
    final rawY = viewportPoint.dy - scenePoint.dy * targetScale;
    final minX = -_viewportSize.width * (targetScale - 1.0);
    final minY = -_viewportSize.height * (targetScale - 1.0);
    final clampedX = rawX.clamp(minX, 0.0);
    final clampedY = rawY.clamp(minY, 0.0);
    final target = Matrix4.identity()
      ..setEntry(0, 0, targetScale)
      ..setEntry(1, 1, targetScale)
      ..setEntry(0, 3, clampedX)
      ..setEntry(1, 3, clampedY);
    _animateToMatrix(target);
  }

  void _handleDoubleTap() {
    if (_currentScale > 1.15) {
      resetZoom();
    } else {
      _zoomToFocalPoint(2.5, _doubleTapPosition);
    }
  }

  @override
  Widget build(BuildContext context) {
    final raw = widget.imageBase64.trim();
    final isNetworkUrl = raw.startsWith('http://') || raw.startsWith('https://');
    final isAsset = raw.startsWith('asset:');
    final imageBytes = (isNetworkUrl || isAsset)
        ? null
        : ImageCompressHelper.safeBase64Decode(raw);

    if (!isNetworkUrl && !isAsset && imageBytes == null) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.broken_image, size: 54, color: Colors.white54),
            SizedBox(height: 12),
            Text(
              'Could not decode image',
              style: TextStyle(color: Colors.white70),
            ),
          ],
        ),
      );
    }

    Widget childImg;
    if (isNetworkUrl) {
      childImg = Image.network(
        raw,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.high,
        errorBuilder: (context, error, stackTrace) => const Center(
          child: Text(
            'Could not load image',
            style: TextStyle(color: Colors.white),
          ),
        ),
      );
    } else if (isAsset) {
      childImg = Image.asset(
        raw.substring('asset:'.length),
        fit: BoxFit.contain,
        filterQuality: FilterQuality.high,
        errorBuilder: (context, error, stackTrace) => const Center(
          child: Text(
            'Could not render image',
            style: TextStyle(color: Colors.white),
          ),
        ),
      );
    } else {
      childImg = Image.memory(
        imageBytes!,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.high,
        errorBuilder: (context, error, stackTrace) => const Center(
          child: Text(
            'Could not render image',
            style: TextStyle(color: Colors.white),
          ),
        ),
      );
    }

    final swapAxes = widget.quarterTurns.isOdd;

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth.isFinite ? constraints.maxWidth : 400.0;
        final h = constraints.maxHeight.isFinite ? constraints.maxHeight : 600.0;
        _viewportSize = Size(w, h);

        return ValueListenableBuilder<bool>(
          valueListenable: widget.multiPointerNotifier,
          builder: (context, multiOrZoomed, interactiveChild) {
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onDoubleTapDown: (details) {
                _doubleTapPosition = details.localPosition;
              },
              onDoubleTap: _handleDoubleTap,
              child: SizedBox(
                width: w,
                height: h,
                child: InteractiveViewer(
                  transformationController: _controller,
                  minScale: 1.0,
                  maxScale: 6.0,
                  panEnabled: _currentScale > 1.03 || multiOrZoomed,
                  scaleEnabled: true,
                  clipBehavior: Clip.hardEdge,
                  boundaryMargin: EdgeInsets.zero,
                  onInteractionStart: (_) => _animController.stop(),
                  child: interactiveChild!,
                ),
              ),
            );
          },
          child: SizedBox(
            width: w,
            height: h,
            child: Center(
              child: RotatedBox(
                quarterTurns: widget.quarterTurns,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: swapAxes ? h : w,
                    maxHeight: swapAxes ? w : h,
                  ),
                  child: childImg,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
