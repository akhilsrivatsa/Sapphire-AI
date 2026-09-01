// Raw JS interop binding for the Mermaid runtime, loaded via a bootstrap
// <script> in web/index.html that exposes `window.renderMermaidDiagram`
// once ready. Nothing outside `review_page.dart`'s diagram panel should
// need this directly.
import 'dart:js_interop';

import 'package:web/web.dart' as web;

@JS('renderMermaidDiagram')
external JSPromise _renderMermaidDiagram(web.Element element);

/// Lazily loads Mermaid (only on first call -- it's a review-only heavy
/// dependency, must not be downloaded on landing, onboarding, queue, or
/// profile routes, per frontend.md's performance rule) and renders
/// whatever Mermaid flowchart definition is already sitting as
/// [element]'s text content into an actual diagram, replacing it in
/// place.
Future<void> renderMermaidDiagram(web.Element element) =>
    _renderMermaidDiagram(element).toDart;
