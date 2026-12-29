import 'package:arcadia_expressive/material.dart';
import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';

import '../widgets/fluid_page.dart';
import '../widgets/destination_transition.dart';
import 'navigation.dart';
import 'route_page_state.dart';

/// Navigation intent; destination changes replace, hierarchical changes push.
enum AppPageTransition { hierarchical, destination }

/// MaterialPage keeps Android's predictive-back gesture and iOS's interactive
/// swipe in the route lifecycle. A CustomTransitionPage cannot participate in
/// those gestures merely by drawing a similar transition.
Page<void> buildAppPage(
  GoRouterState state,
  Widget child, {
  AppPageTransition transition = AppPageTransition.hierarchical,
}) {
  final path = state.uri.path;
  final destination = AppDestination.forPath(path);
  // Imperative pushes have distinct page keys. In particular Logs can also
  // be opened from Settings and must then keep its own platform back gesture.
  if (transition == AppPageTransition.destination &&
      destination != null &&
      state.pageKey == ValueKey<String>(state.matchedLocation)) {
    return MaterialPage<void>(
      key: const ValueKey('primary-destinations'),
      allowSnapshotting: false,
      // Keep the Windows destination on a single surface while the rail
      // animates selection. PageStorage keeps offsets after the page unmounts.
      child: !kIsWeb && defaultTargetPlatform == TargetPlatform.windows
          ? PageStorage(
              key: ValueKey(destination),
              bucket: RoutePageState.forPath(path),
              child: child,
            )
          : FluidPage(
              child: DestinationTransition(
                destination: destination,
                child: child,
              ),
            ),
    );
  }
  return MaterialPage<void>(
    key: state.pageKey,
    allowSnapshotting: false,
    child: PageStorage(
      bucket: RoutePageState.forPath(state.uri.path),
      child: FluidPage(routeOnly: true, child: child),
    ),
  );
}
