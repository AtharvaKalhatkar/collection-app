import 'dart:async';

import 'package:flutter/material.dart';

/// App-level [ScaffoldMessenger] wrapper that prevents bottom SnackBar
/// notifications from lingering indefinitely or piling up in an endless queue.
///
/// Key guarantees:
/// - Always sets `persist: false` (Flutter 3.38+ defaults `persist = true`
///   whenever `action != null`, which disables auto-dismiss forever).
/// - Clears any queued/previous SnackBars before presenting a new one.
/// - Caps auto-dismiss durations cleanly (max 4s with action, 3s without).
/// - Adds a close icon on standard multi-second banners so Desktop/Web users
///   can dismiss immediately with one click, and uses a compact centered width
///   on wide desktop/web screens instead of spanning edge-to-edge.
/// - Schedules a token-guarded failsafe timer in case Flutter's internal timer
///   is skipped across route/dialog transitions.
class AutoDismissScaffoldMessenger extends ScaffoldMessenger {
  const AutoDismissScaffoldMessenger({
    super.key,
    required super.child,
  });

  @override
  ScaffoldMessengerState createState() => AutoDismissScaffoldMessengerState();
}

class AutoDismissScaffoldMessengerState extends ScaffoldMessengerState {
  Timer? _failsafeTimer;
  int _activeToken = 0;

  @override
  void dispose() {
    _failsafeTimer?.cancel();
    _failsafeTimer = null;
    super.dispose();
  }

  @override
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showSnackBar(
    SnackBar snackBar, {
    AnimationStyle? snackBarAnimationStyle,
  }) {
    _failsafeTimer?.cancel();
    clearSnackBars();

    final hasAction = snackBar.action != null;
    final maxDuration =
        hasAction ? const Duration(seconds: 4) : const Duration(seconds: 3);
    final safeDuration =
        snackBar.duration > maxDuration ? maxDuration : snackBar.duration;

    final theme = Theme.of(context);
    final snackBarTheme = theme.snackBarTheme;
    final effectiveBehavior = snackBar.behavior ?? snackBarTheme.behavior;
    final viewportWidth = MediaQuery.maybeSizeOf(context)?.width ?? 0.0;

    final double? desktopWidth;
    if (viewportWidth >= 680 &&
        effectiveBehavior == SnackBarBehavior.floating &&
        snackBar.width == null &&
        snackBar.margin == null) {
      desktopWidth = hasAction ? 620.0 : 440.0;
    } else {
      desktopWidth = snackBar.width;
    }

    final showClose = snackBar.showCloseIcon ??
        (snackBar.margin == null &&
            safeDuration >= const Duration(seconds: 2));

    final sanitized = SnackBar(
      key: snackBar.key,
      content: snackBar.content,
      backgroundColor: snackBar.backgroundColor,
      elevation: snackBar.elevation,
      margin: desktopWidth != null ? null : snackBar.margin,
      padding: snackBar.padding,
      width: desktopWidth,
      shape: snackBar.shape,
      hitTestBehavior: snackBar.hitTestBehavior,
      behavior: snackBar.behavior,
      action: snackBar.action,
      actionOverflowThreshold:
          snackBar.actionOverflowThreshold ?? (hasAction ? 0.40 : null),
      showCloseIcon: showClose,
      closeIconColor: snackBar.closeIconColor ?? (showClose ? Colors.white : null),
      duration: safeDuration,
      persist: false,
      animation: snackBar.animation,
      onVisible: snackBar.onVisible,
      dismissDirection: snackBar.dismissDirection,
      clipBehavior: snackBar.clipBehavior,
    );

    final token = ++_activeToken;
    final controller = super.showSnackBar(
      sanitized,
      snackBarAnimationStyle: snackBarAnimationStyle,
    );

    var isClosed = false;
    controller.closed.whenComplete(() {
      isClosed = true;
      if (_activeToken == token) {
        _failsafeTimer?.cancel();
        _failsafeTimer = null;
      }
    });

    _failsafeTimer = Timer(
      safeDuration + const Duration(milliseconds: 900),
      () {
        if (mounted && !isClosed && _activeToken == token) {
          hideCurrentSnackBar(reason: SnackBarClosedReason.timeout);
        }
      },
    );

    return controller;
  }
}
