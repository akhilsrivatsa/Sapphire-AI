import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

typedef AppRouteRenderer = Future<void> Function();

AppRouteRenderer? _renderRoute;
bool _listenersInstalled = false;

/// Installs lightweight client-side routing for same-origin app links.
/// External links, downloads, modified clicks, and in-page anchors retain
/// normal browser behavior.
void initializeAppRouter(AppRouteRenderer renderRoute) {
  _renderRoute = renderRoute;
  if (_listenersInstalled) return;
  _listenersInstalled = true;

  web.document.addEventListener(
    'click',
    ((web.Event event) {
      final mouseEvent = event as web.MouseEvent;
      if (mouseEvent.button != 0 ||
          mouseEvent.metaKey ||
          mouseEvent.ctrlKey ||
          mouseEvent.shiftKey ||
          mouseEvent.altKey) {
        return;
      }
      final target = event.target as web.Element?;
      if (target == null) return;
      final anchor = target.closest('a') as web.HTMLAnchorElement?;
      if (anchor == null ||
          anchor.target.isNotEmpty && anchor.target != '_self' ||
          anchor.hasAttribute('download') ||
          anchor.hasAttribute('data-native-navigation')) {
        return;
      }
      final rawHref = anchor.getAttribute('href');
      if (rawHref == null || rawHref.isEmpty || rawHref.startsWith('#')) {
        return;
      }
      final destination = Uri.tryParse(anchor.href);
      if (destination == null || !_isAppRoute(destination)) return;
      mouseEvent.preventDefault();
      navigateTo(destination);
    }).toJS,
  );

  web.window.addEventListener(
    'popstate',
    ((web.Event _) => unawaited(_renderCurrentRoute())).toJS,
  );
}

void navigateTo(Uri destination, {bool replace = false}) {
  if (!_isAppRoute(destination)) {
    web.window.location.href = destination.toString();
    return;
  }
  final current = Uri.base;
  if (destination.toString() == current.toString()) return;
  if (replace) {
    web.window.history.replaceState(null, '', destination.toString());
  } else {
    web.window.history.pushState(null, '', destination.toString());
  }
  unawaited(_renderCurrentRoute());
}

Future<void> _renderCurrentRoute() async {
  final renderer = _renderRoute;
  if (renderer != null) await renderer();
}

bool _isAppRoute(Uri destination) {
  final current = Uri.base;
  return (destination.scheme == 'http' || destination.scheme == 'https') &&
      destination.scheme == current.scheme &&
      destination.host == current.host &&
      destination.port == current.port &&
      destination.path == current.path;
}
