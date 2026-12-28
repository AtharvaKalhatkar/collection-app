// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:async';
import 'dart:html' as html;
import 'dart:js' as js;
import 'dart:ui_web' as ui_web;
import 'package:flutter/material.dart';

class WebCameraHelper {
  static int _nextViewId = 0;

  html.VideoElement? _videoElement;
  html.MediaStream? _stream;
  String? _viewTypeId;
  bool _isFrontCamera = false;
  bool _isReady = false;
  int _generation = 0;

  bool _hasTorch = false;
  bool _isTorchOn = false;
  String _flashMode = 'off'; // 'off', 'on', 'auto'

  bool get isReady => _isReady;
  bool get isFrontCamera => _isFrontCamera;
  bool get hasTorch => _hasTorch;
  bool get isTorchOn => _isTorchOn;
  String get flashMode => _flashMode;

  Future<void> initialize({bool frontCamera = false}) async {
    final generation = ++_generation;
    _isFrontCamera = frontCamera;
    _stopStream();

    _viewTypeId = 'web-bill-camera-${_nextViewId++}';

    _videoElement = html.VideoElement()
      ..autoplay = true
      ..muted = true
      ..setAttribute('playsinline', 'true')
      ..setAttribute('webkit-playsinline', 'true')
      ..style.width = '100%'
      ..style.height = '100%'
      ..style.objectFit = 'cover';

    ui_web.platformViewRegistry.registerViewFactory(
      _viewTypeId!,
      (int id) => _videoElement!,
    );

    final facingMode = _isFrontCamera ? 'user' : 'environment';

    Future<html.MediaStream> requestStream(
      Map<String, dynamic> constraints,
    ) async {
      var expired = false;
      final pending = html.window.navigator.mediaDevices!.getUserMedia(
        constraints,
      );
      // Browsers cannot dismiss their permission prompt programmatically. Stop
      // any late stream so a cancelled/timed-out request cannot reopen camera.
      final guarded = pending.then((stream) {
        if (expired || generation != _generation) {
          for (final track in stream.getTracks()) {
            track.stop();
          }
          throw StateError('Camera request cancelled.');
        }
        return stream;
      });
      try {
        return await guarded.timeout(const Duration(seconds: 15));
      } on TimeoutException {
        expired = true;
        rethrow;
      }
    }

    try {
      final mediaDevices = html.window.navigator.mediaDevices;
      if (mediaDevices == null) {
        throw Exception(
          'Camera API (mediaDevices) not available on this browser/context',
        );
      }

      // Request snappy 720p/1080p camera stream for instant startup and zero lag
      try {
        _stream = await requestStream({
          'video': {
            'facingMode': {'ideal': facingMode},
            'width': {'ideal': 1280, 'max': 1920},
            'height': {'ideal': 720, 'max': 1080},
          },
          'audio': false,
        });
      } catch (e) {
        if (e is TimeoutException ||
            generation != _generation ||
            (e is html.DomException && e.name != 'OverconstrainedError')) {
          rethrow;
        }
        // Fallback to basic facingMode constraints if device rejects resolution params
        _stream = await requestStream({
          'video': {
            'facingMode': {'ideal': facingMode},
          },
          'audio': false,
        });
      }

      _videoElement!.srcObject = _stream;
      await _videoElement!.play().timeout(const Duration(seconds: 8));
      if (generation != _generation) {
        throw StateError('Camera request cancelled.');
      }
      _isReady = true;
      _detectTorch();

      // If user had flash enabled, turn torch back on
      if (_flashMode == 'on') {
        await setTorch(true);
      }
    } catch (e) {
      if (generation == _generation) {
        _stopStream();
        _isReady = false;
      }
      rethrow;
    }
  }

  void _detectTorch() {
    _hasTorch = false;
    if (_stream == null) return;
    final tracks = _stream!.getVideoTracks();
    if (tracks.isEmpty) return;
    final track = tracks.first;

    try {
      final trackJs = js.JsObject.fromBrowserObject(track);
      if (trackJs.hasProperty('getCapabilities')) {
        final caps = trackJs.callMethod('getCapabilities');
        if (caps != null && caps is js.JsObject && caps.hasProperty('torch')) {
          _hasTorch = caps['torch'] == true;
        }
      }
    } catch (_) {}
  }

  Future<void> setTorch(bool on) async {
    _isTorchOn = on;
    if (_stream == null) return;
    final tracks = _stream!.getVideoTracks();
    if (tracks.isEmpty) return;
    final track = tracks.first;

    try {
      final trackJs = js.JsObject.fromBrowserObject(track);
      if (trackJs.hasProperty('applyConstraints')) {
        final advanced = js.JsObject.jsify([
          {'torch': on},
        ]);
        final constraints = js.JsObject.jsify({'advanced': advanced});
        trackJs.callMethod('applyConstraints', [constraints]);
      }
    } catch (_) {}
  }

  Future<void> cycleFlashMode() async {
    if (_flashMode == 'off') {
      _flashMode = 'on';
      await setTorch(true);
    } else if (_flashMode == 'on') {
      _flashMode = 'auto';
      await setTorch(false);
    } else {
      _flashMode = 'off';
      await setTorch(false);
    }
  }

  Future<void> flipCamera() async {
    // When flipping to front camera, turn off torch
    if (_isTorchOn) {
      await setTorch(false);
    }
    await initialize(frontCamera: !_isFrontCamera);
  }

  Future<String?> capturePhotoBase64() async {
    if (_stream == null || !_isReady || _videoElement == null) return null;

    final needTemporaryFlash =
        (_flashMode == 'auto' || _flashMode == 'on') && !_isTorchOn;
    if (needTemporaryFlash) {
      await setTorch(true);
    }

    String? photoBase64;

    try {
      final width = _videoElement!.videoWidth;
      final height = _videoElement!.videoHeight;
      if (width > 0 && height > 0) {
        // Fast, high-clarity 1280px max dimension: crisp OCR & instant encoding
        int targetW = width;
        int targetH = height;
        const int maxDim = 1280;
        if (targetW > maxDim || targetH > maxDim) {
          if (targetW >= targetH) {
            targetH = (targetH * maxDim / targetW).round();
            targetW = maxDim;
          } else {
            targetW = (targetW * maxDim / targetH).round();
            targetH = maxDim;
          }
        }

        final canvas = html.CanvasElement(width: targetW, height: targetH);
        final ctx = canvas.context2D;

        if (_isFrontCamera) {
          // Mirror front camera photo so text isn't reversed
          ctx.translate(targetW, 0);
          ctx.scale(-1, 1);
        }

        ctx.drawImageScaled(_videoElement!, 0, 0, targetW, targetH);

        // Quality 0.80 encodes instantly in <40ms
        final dataUrl = canvas.toDataUrl('image/jpeg', 0.80);
        if (dataUrl.contains(',')) {
          photoBase64 = dataUrl.split(',').last;
        }
      }
    } catch (e) {
      debugPrint('Capture error: $e');
    }

    if (needTemporaryFlash) {
      await setTorch(false);
    }

    return photoBase64;
  }

  Widget buildPreview() {
    if (_viewTypeId == null || !_isReady) {
      return Container(color: Colors.black);
    }
    return HtmlElementView(viewType: _viewTypeId!);
  }

  void _stopStream() {
    if (_stream != null) {
      for (final track in _stream!.getTracks()) {
        track.stop();
      }
      _stream = null;
    }
    if (_videoElement != null) {
      _videoElement!.srcObject = null;
    }
    _isTorchOn = false;
    _isReady = false;
  }

  void dispose() {
    ++_generation;
    _stopStream();
  }
}
