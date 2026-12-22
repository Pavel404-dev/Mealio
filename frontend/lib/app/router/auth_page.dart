import 'package:flutter/cupertino.dart' show CupertinoPageTransition;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

/// The route key belongs to go_router. Changes to a confirmation link can
/// update the page in place without putting a token or address in its key.
class AuthPage extends MaterialPage<void> {
  AuthPage(GoRouterState state, Widget child)
    : super(
        key: state.pageKey,
        name: state.name ?? state.path,
        restorationId: state.pageKey.value,
        child: child,
        allowSnapshotting: false,
      );

  @override
  Route<void> createRoute(BuildContext context) => _AuthRoute(this);
}

class _AuthRoute extends PageRoute<void>
    with MaterialRouteTransitionMixin<void> {
  _AuthRoute(AuthPage page)
    : super(settings: page, allowSnapshotting: page.allowSnapshotting);

  @override
  bool get maintainState => true;

  @override
  Widget buildContent(BuildContext context) => (settings as AuthPage).child;

  bool get _reduceMotion => MediaQuery.disableAnimationsOf(navigator!.context);

  @override
  Duration get transitionDuration =>
      _reduceMotion ? Duration.zero : const Duration(milliseconds: 300);

  @override
  Duration get reverseTransitionDuration =>
      _reduceMotion ? Duration.zero : const Duration(milliseconds: 225);

  // Let each auth page move its own background in sync with the next page.
  @override
  DelegatedTransitionBuilder? get delegatedTransition => null;

  @override
  bool canTransitionFrom(TransitionRoute<dynamic> previousRoute) =>
      previousRoute is _AuthRoute;

  static final _reveal = Tween<double>(
    begin: .5,
    end: 1,
  ).chain(CurveTween(curve: Curves.easeOutCubic));
  static final _arrival = Tween<Offset>(
    begin: const Offset(0, .035),
    end: Offset.zero,
  ).chain(CurveTween(curve: Curves.easeOutCubic));

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // Keep platform gestures under Flutter's control, including cancellation.
    if (Theme.of(context).platform != TargetPlatform.android ||
        popGestureInProgress ||
        MediaQuery.disableAnimationsOf(context)) {
      return super.buildTransitions(
        context,
        animation,
        secondaryAnimation,
        child,
      );
    }

    // go() discards the stack. Don't slide in over an empty viewport or
    // show the previous form when the user has completed a step.
    final root = isFirst;
    if (root) {
      child = ColoredBox(
        color: Theme.of(context).colorScheme.surface,
        child: FadeTransition(
          opacity: animation.drive(_reveal),
          child: SlideTransition(
            position: animation.drive(_arrival),
            child: child,
          ),
        ),
      );
    }

    // Keep Android's predictive-back detector mounted, but silence its
    // fallback fade during regular pushes and pops.
    return super.buildTransitions(
      context,
      kAlwaysCompleteAnimation,
      kAlwaysDismissedAnimation,
      CupertinoPageTransition(
        primaryRouteAnimation: root ? kAlwaysCompleteAnimation : animation,
        secondaryRouteAnimation: secondaryAnimation,
        linearTransition: false,
        child: child,
      ),
    );
  }
}
