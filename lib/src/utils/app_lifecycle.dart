import 'dart:async';

import 'package:flutter/widgets.dart';

/// [active] follows input focus. [visible] includes unfocused windows that
/// Flutter can still present, including an Android window under picture-in-picture.
/// UI polling uses visibility; input feedback requires focus.
class AppLifecycle with WidgetsBindingObserver {
  AppLifecycle._();

  static final AppLifecycle instance = AppLifecycle._();
  final ValueNotifier<bool> active = ValueNotifier<bool>(true);
  final ValueNotifier<bool> visible = ValueNotifier<bool>(true);

  bool get isActive => active.value;
  bool get isVisible => visible.value;
  bool _observing = false;

  /// Begin observing the platform's lifecycle. Safe to call more than once;
  /// the binding is only ever subscribed to once.
  void start() {
    if (_observing) return;
    _observing = true;
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    active.value = _isActive(binding.lifecycleState);
    visible.value = _isVisible(binding.lifecycleState);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    active.value = _isActive(state);
    visible.value = _isVisible(state);
  }

  static bool _isActive(AppLifecycleState? state) =>
      state == null || state == AppLifecycleState.resumed;

  static bool _isVisible(AppLifecycleState? state) =>
      _isActive(state) || state == AppLifecycleState.inactive;

  /// Resolves as soon as the app is on screen again, or immediately when it
  /// already is. Lets a paused worker restart without polling.
  ///
  /// The listener is removed on every path, so a caller that is disposed while
  /// waiting cannot leak it.
  static Future<void> whenActive() {
    final instance = AppLifecycle.instance;
    if (instance.isActive) return Future<void>.value();

    final completer = Completer<void>();
    void listener() {
      if (!instance.isActive) return;
      instance.active.removeListener(listener);
      if (!completer.isCompleted) completer.complete();
    }

    instance.active.addListener(listener);
    return completer.future;
  }
}

/// Tracks which route is on top.
///
/// Being on screen and being *looked at* are two different things: a route
/// stays mounted — and keeps rebuilding — underneath the one stacked above
/// it, so a screen that polled on mount alone kept paying for the whole time
/// the user spent somewhere else. Screens subscribe to this and take their
/// poll down when they are no longer the visible one.
///
/// Register it on the router's `observers` for it to receive anything.
final RouteObserver<ModalRoute<dynamic>> routeObserver =
    RouteObserver<ModalRoute<dynamic>>();
