import 'dart:js_interop';
import 'package:web/web.dart' as web;
import 'adapters/code_host.dart';
import 'adapters/github_adapter.dart';

/// Sets an element's HTML content. A plain Dart String can't be assigned to
/// `innerHTML` directly — the browser API requires the JS interop wrapper,
/// which `.toJS` (from `dart:js_interop`) provides. Kept in one place so
/// that detail doesn't need repeating everywhere this is used.
void _setHtml(web.HTMLElement element, String html) {
  element.innerHTML = html.toJS;
}

/// Fetches a PR's changed files and renders each one's raw diff text into
/// [outputElement]. Step 1 only — just proving the fetch-and-display
/// pipeline works, no per-section review actions yet.
Future<void> loadAndRenderPR({
  required String owner,
  required String repo,
  required int prNumber,
  required web.HTMLElement outputElement,
}) async {
  _setHtml(outputElement, '<p>Loading $owner/$repo #$prNumber…</p>');

  final List<ChangedFile> files;
  try {
    files = await GitHubAdapter().fetchPullRequestFiles(owner, repo, prNumber);
  } catch (e) {
    _setHtml(outputElement, '<p class="error">Failed to load PR: $e</p>');
    return;
  }

  if (files.isEmpty) {
    _setHtml(outputElement, '<p>No changed files found.</p>');
    return;
  }

  final buffer = StringBuffer();
  buffer.writeln('<h1>$owner/$repo #$prNumber</h1>');
  buffer.writeln('<p>${files.length} file(s) changed</p>');

  for (final file in files) {
    buffer.writeln('<h2>${_escapeHtml(file.path)}</h2>');
    if (file.diffText == null) {
      buffer.writeln('<p><em>No diff available (binary or too large).</em></p>');
      continue;
    }
    buffer.writeln('<pre class="diff">${_renderDiffLines(file.diffText!)}</pre>');
  }

  _setHtml(outputElement, buffer.toString());
}

/// Wraps each line of a diff in a span so added/removed lines can be
/// colored differently in CSS.
String _renderDiffLines(String diffText) {
  return diffText
      .split('\n')
      .map((line) {
        final cssClass = line.startsWith('+')
            ? 'diff-added'
            : line.startsWith('-')
            ? 'diff-removed'
            : line.startsWith('@@')
            ? 'diff-header'
            : 'diff-context';
        return '<span class="$cssClass">${_escapeHtml(line)}</span>';
      })
      .join('\n');
}

String _escapeHtml(String text) =>
    text.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
