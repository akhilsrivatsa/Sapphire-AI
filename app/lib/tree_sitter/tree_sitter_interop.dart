// Raw JS interop bindings for the web-tree-sitter runtime, loaded via a
// bootstrap <script type="module"> in web/index.html that exposes it at
// fixed global names (`window.TreeSitterParser`, `window.TreeSitterLanguage`)
// once ready. Nothing outside `tree_sitter.dart` should import this file —
// it's raw JS shapes, not something the rest of the app should work with
// directly (see [tree_sitter.dart] for the plain-Dart wrapper).
import 'dart:js_interop';

@JS('treeSitterReady')
external JSPromise get treeSitterReadyPromise;

@JS('TreeSitterParser')
extension type JSParser._(JSObject _) implements JSObject {
  external factory JSParser();
  external JSParser setLanguage(JSLanguage language);
  external JSTree? parse(String text);
}

@JS('TreeSitterLanguage')
extension type JSLanguage._(JSObject _) implements JSObject {
  external static JSPromise load(String wasmUrl);
}

@JS()
extension type JSTree._(JSObject _) implements JSObject {
  external JSNode get rootNode;
}

@JS()
extension type JSPoint._(JSObject _) implements JSObject {
  external int get row;
}

@JS()
extension type JSNode._(JSObject _) implements JSObject {
  external String get type;
  external String get text;
  external JSPoint get startPosition;
  external JSPoint get endPosition;
  external JSArray<JSNode> get namedChildren;
}
