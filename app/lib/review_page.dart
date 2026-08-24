import 'dart:js_interop';
import 'package:web/web.dart' as web;
import 'adapters/code_host.dart';
import 'adapters/github_adapter.dart';
import 'diff.dart';
import 'local_storage.dart';
import 'models.dart';

/// Sets an element's HTML content. A plain Dart String can't be assigned to
/// `innerHTML` directly — the browser API requires the JS interop wrapper,
/// which `.toJS` (from `dart:js_interop`) provides. Kept in one place so
/// that detail doesn't need repeating everywhere this is used.
void _setHtml(web.HTMLElement element, String html) {
  element.innerHTML = html.toJS;
}

/// Drives the review page for one PR: fetches its changed files, splits
/// them into reviewable sections, and renders the interactive review UI —
/// including handling clicks on the LGTM/Needs changes/Deferred buttons.
///
/// Review decisions are saved to browser local storage as they're made, and
/// restored the next time this same PR is opened (see [local_storage.dart]).
/// That only survives on this one browser/device — there's no server-side
/// persistence yet.
class ReviewPage {
  final String owner;
  final String repo;
  final int prNumber;
  final web.HTMLElement outputElement;

  List<Section> _sections = [];

  /// The raw diff text for each section, keyed by section id. Kept
  /// separately from [Section] itself since a saved section (once there's
  /// a real database) won't carry its full diff text around — only what's
  /// needed to render it here, in this page, right now.
  final Map<String, String> _diffTextBySectionId = {};

  ReviewPage({
    required this.owner,
    required this.repo,
    required this.prNumber,
    required this.outputElement,
  });

  /// Fetches the PR, builds the section list, and renders the page.
  Future<void> load() async {
    _setHtml(outputElement, '<p>Loading $owner/$repo #$prNumber…</p>');

    final List<ChangedFile> files;
    try {
      files = await GitHubAdapter().fetchPullRequestFiles(owner, repo, prNumber);
    } catch (e) {
      _setHtml(outputElement, '<p class="error">Failed to load PR: $e</p>');
      return;
    }

    _sections = [];
    _diffTextBySectionId.clear();
    final savedState = loadReviewState(owner, repo, prNumber);

    for (final file in files) {
      if (file.diffText == null) continue; // binary or too-large file, nothing to show
      for (final chunk in splitDiffIntoChunks(file.path, file.diffText!)) {
        _sections.add(
          Section(
            id: chunk.stableId,
            filePath: chunk.filePath,
            startLine: chunk.startLine,
            endLine: chunk.endLine,
            isSimple: chunk.isSimple,
            status: savedState[chunk.stableId], // null if this section hasn't been reviewed before
          ),
        );
        _diffTextBySectionId[chunk.stableId] = chunk.diffText;
      }
    }

    if (_sections.isEmpty) {
      _setHtml(outputElement, '<p>No reviewable sections found.</p>');
      return;
    }

    _render();
  }

  /// Rebuilds the entire page from the current in-memory section state.
  /// Simple full re-render on every change — fine at this scale, and
  /// avoids fiddly targeted-DOM-update bugs while the UI is still taking
  /// shape.
  void _render() {
    final filePaths = <String>[];
    for (final section in _sections) {
      if (!filePaths.contains(section.filePath)) filePaths.add(section.filePath);
    }

    final resolvedCount = _sections.where((s) => s.status != null).length;

    final buffer = StringBuffer();
    buffer.writeln('<div class="pr-header">');
    buffer.writeln('<h1>${_escapeHtml('$owner/$repo')} <span class="pr-number">#$prNumber</span></h1>');
    buffer.writeln('<p class="progress">$resolvedCount of ${_sections.length} sections reviewed</p>');
    buffer.writeln('</div>');

    buffer.writeln(_renderFileNav(filePaths));

    for (var i = 0; i < filePaths.length; i++) {
      final filePath = filePaths[i];
      final fileSections = _sections.where((s) => s.filePath == filePath).toList();
      final fileResolved = fileSections.where((s) => s.status != null).length;

      buffer.writeln('<section class="file-block" id="${_fileAnchorId(i)}">');
      buffer.writeln(
        '<h2>${_escapeHtml(filePath)} '
        '<span class="file-progress">$fileResolved/${fileSections.length}</span></h2>',
      );
      for (final section in fileSections) {
        buffer.write(_renderSection(section));
      }
      buffer.writeln('</section>');
    }

    _setHtml(outputElement, buffer.toString());
    _attachButtonListeners();
  }

  /// The in-page anchor id for the Nth file's section, used to jump
  /// straight to it from the file nav list. Based on position rather than
  /// the file path itself, since a path can contain characters that would
  /// need extra escaping to be a valid HTML id.
  String _fileAnchorId(int index) => 'file-$index';

  /// Renders the list of changed files as jump links — in whichever order
  /// GitHub returned them (no sorting yet, see DESIGN.md). Plain anchor
  /// links, so clicking one just uses the browser's native in-page
  /// jump — no click handling needed in Dart for this part.
  String _renderFileNav(List<String> filePaths) {
    final buffer = StringBuffer();
    buffer.writeln('<nav class="file-nav">');
    for (var i = 0; i < filePaths.length; i++) {
      final filePath = filePaths[i];
      final fileSections = _sections.where((s) => s.filePath == filePath).toList();
      final fileResolved = fileSections.where((s) => s.status != null).length;

      buffer.writeln(
        '<a href="#${_fileAnchorId(i)}">${_escapeHtml(filePath)} '
        '<span class="file-progress">$fileResolved/${fileSections.length}</span></a>',
      );
    }
    buffer.writeln('</nav>');
    return buffer.toString();
  }

  String _renderSection(Section section) {
    final diffText = _diffTextBySectionId[section.id] ?? '';
    final resolvedClass = section.status != null ? 'section-resolved' : '';

    final buffer = StringBuffer();
    buffer.writeln('<div class="section $resolvedClass">');
    if (section.isSimple) {
      buffer.writeln('<span class="simple-badge">quick</span>');
    }
    buffer.writeln('<pre class="diff">${_renderDiffLines(diffText)}</pre>');
    buffer.writeln('<div class="section-actions">');
    if (section.isSimple && section.status == null) {
      // One-click shortcut for trivial sections — skips picking through the
      // three buttons below, which stay available in case someone wants to
      // mark a trivial section "Needs changes" instead (rare, but possible).
      buffer.writeln(
        '<button class="status-btn quick-approve-btn" '
        'data-section-id="${section.id}" data-status="${ReviewStatus.lgtm.dbValue}">'
        'Quick approve</button>',
      );
    }
    for (final status in ReviewStatus.values) {
      final activeClass = section.status == status ? 'active-${status.dbValue}' : '';
      buffer.writeln(
        '<button class="status-btn $activeClass" '
        'data-section-id="${section.id}" data-status="${status.dbValue}">'
        '${status.label}</button>',
      );
    }
    buffer.writeln('</div>');
    buffer.writeln('</div>');
    return buffer.toString();
  }

  /// Finds every status button in the just-rendered page and wires up its
  /// click handler. Has to run after every [_render] call, since a full
  /// re-render replaces the DOM elements the previous listeners were
  /// attached to.
  void _attachButtonListeners() {
    final buttons = outputElement.querySelectorAll('button.status-btn');
    for (var i = 0; i < buttons.length; i++) {
      final button = buttons.item(i) as web.HTMLButtonElement;
      final sectionId = button.getAttribute('data-section-id')!;
      final status = ReviewStatusDb.fromDb(button.getAttribute('data-status')!);
      button.addEventListener(
        'click',
        ((web.Event _) {
          _setStatus(sectionId, status);
        }).toJS,
      );
    }
  }

  void _setStatus(String sectionId, ReviewStatus status) {
    final section = _sections.firstWhere((s) => s.id == sectionId);
    section.status = status;
    saveSectionStatus(owner, repo, prNumber, sectionId, status);
    _render();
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
}
