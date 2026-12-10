import 'package:flutter/widgets.dart';

import 'app_model.dart' hide Route;

/// Which screen is showing, for Google Analytics' screen_view (where people go and where they
/// leave). The tabs and the library's screens come from the model (AppModel.screenName); pages
/// pushed on top of them (a quiz, onboarding steps, settings pages) from this navigator observer,
/// by their route name ([named] gives one), seen through an [observer] per navigator. Each change
/// is logged once.
class ScreenTracker {
  ScreenTracker._();
  static final instance = ScreenTracker._();

  AppModel? _model;
  final _pages = <Route<dynamic>>[];
  String? _last;

  /// Starts following [model]'s tabs and library screens.
  void attach(AppModel model) {
    _model?.removeListener(_update);
    _model = model;
    _last = null;
    model.addListener(_update);
    _update();
  }

  /// For one navigator's `observers` (a navigator observer works for one navigator only).
  NavigatorObserver observer() => _PageObserver(this);

  /// A page route with a screen name.
  static RouteSettings named(String name) => RouteSettings(name: name);

  // Full pages only (dialogs and sheets have their own events): named ones, and unnamed ones on top
  // of another page. The app's home route ('/') is the model's.
  bool _counts(Route<dynamic> r) => r is PageRoute && r.settings.name != '/' && (r.settings.name != null || !r.isFirst);

  void _push(Route<dynamic> route) {
    if (_counts(route)) _pages.add(route);
    _update();
  }

  void _replace(Route<dynamic>? newRoute, Route<dynamic>? oldRoute) {
    if (oldRoute != null) _pages.remove(oldRoute);
    if (newRoute != null && _counts(newRoute)) _pages.add(newRoute);
    _update();
  }

  void _drop(Route<dynamic> route) {
    _pages.remove(route);
    _update();
  }

  void _update() {
    final model = _model;
    if (model == null) return;
    _pages.removeWhere((r) => !r.isActive); // e.g. onboarding's navigator, gone when it ends
    final name = _pages.isNotEmpty ? (_pages.last.settings.name ?? 'other_page') : model.screenName;
    if (name == _last) return;
    _last = name;
    model.logScreen(name);
  }
}

class _PageObserver extends NavigatorObserver {
  final ScreenTracker _t;
  _PageObserver(this._t);

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _t._push(route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _t._drop(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _t._drop(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) => _t._replace(newRoute, oldRoute);
}
