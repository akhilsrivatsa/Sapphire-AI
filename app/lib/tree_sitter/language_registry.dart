/// Maps a file's extension to the tree-sitter grammar that can parse it.
/// Deliberately starts with a handful of common languages, not an
/// exhaustive list — a file with no entry here just doesn't get
/// classification/relationship data, the same graceful fallback as any
/// other unsupported case in this app (see DESIGN.md).
const _grammarUrlsByExtension = {
  'dart':
      'https://unpkg.com/tree-sitter-wasms@0.1.13/out/tree-sitter-dart.wasm',
  'js': 'https://unpkg.com/tree-sitter-wasms@0.1.13/out/tree-sitter-javascript.wasm',
  'jsx': 'https://unpkg.com/tree-sitter-wasms@0.1.13/out/tree-sitter-javascript.wasm',
  'ts': 'https://unpkg.com/tree-sitter-wasms@0.1.13/out/tree-sitter-typescript.wasm',
  'tsx': 'https://unpkg.com/tree-sitter-wasms@0.1.13/out/tree-sitter-tsx.wasm',
  'py':
      'https://unpkg.com/tree-sitter-wasms@0.1.13/out/tree-sitter-python.wasm',
};

/// The grammar WASM URL for a file, based on its extension — null if this
/// file's language isn't supported yet.
String? grammarUrlForFile(String filePath) {
  final dot = filePath.lastIndexOf('.');
  if (dot == -1) return null;
  final extension = filePath.substring(dot + 1).toLowerCase();
  return _grammarUrlsByExtension[extension];
}
