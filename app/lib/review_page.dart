import 'dart:js_interop';
import 'package:web/web.dart' as web;
import 'adapters/code_host.dart';
import 'adapters/github_adapter.dart';
import 'adapters/github_app_adapter.dart';
import 'auth.dart';
import 'diff.dart';
import 'models.dart';
import 'persistence.dart';
import 'supabase_client.dart';
import 'tree_sitter/pr_analysis.dart';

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
/// Requires signing in with GitHub first (identity only — no repo access
/// is granted). Review decisions are saved to Supabase as they're made,
/// tagged to whoever's signed in, and restored the next time this same PR
/// is opened, on any device.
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

  /// Which folder groups are currently collapsed, by folder path. Persists
  /// across re-renders — re-rendering happens on every status change, and
  /// collapsing a group shouldn't reset just because you reviewed
  /// something in a different one.
  final Set<String> _collapsedGroups = {};

  ReviewPage({
    required this.owner,
    required this.repo,
    required this.prNumber,
    required this.outputElement,
  });

  /// Handles a returning sign-in redirect if there is one, then either
  /// shows a sign-in prompt or loads the PR, builds the section list, and
  /// renders the page.
  Future<void> load() async {
    _renderCentered(_loadingCard());

    try {
      await restoreSession();
      await handleAuthRedirect();
    } catch (e) {
      _renderCentered('<p class="error">Sign-in failed: ${_escapeHtml(e.toString())}</p>');
      return;
    }

    if (supabase.auth.currentSession == null) {
      _renderSignInPrompt();
      return;
    }

    _renderCentered(_loadingCard(subtitle: 'Loading ${_escapeHtml('$owner/$repo')} #$prNumber…'));

    List<ChangedFile> files;
    try {
      // Try the plain public fetch first — it's cheaper (no Edge Function
      // round trip) and works for the vast majority of repos. Only fall
      // back to the GitHub App path when the public fetch can't find the
      // repo at all, which also covers "it's private."
      try {
        files = await GitHubAdapter().fetchPullRequestFiles(owner, repo, prNumber);
      } on RepoNotFoundOrPrivate {
        files = await GitHubAppAdapter().fetchPullRequestFiles(owner, repo, prNumber);
      }
    } on GitHubAppNotInstalled catch (e) {
      _renderCentered(
        '<div class="sign-in-card">'
        '<p>This repo is either private or doesn\'t exist. If it\'s private, '
        'install DiffState\'s GitHub App on it to review it here.</p>'
        '<a class="button-link" href="${e.installUrl}" target="_blank" rel="noopener">'
        'Install DiffState on GitHub</a>'
        '</div>',
      );
      return;
    } catch (e) {
      _renderCentered('<p class="error">Failed to load PR: ${_escapeHtml(e.toString())}</p>');
      return;
    }

    final chunksByStableId = <String, DiffChunk>{};
    for (final file in files) {
      if (file.diffText == null) continue; // binary or too-large file, nothing to show
      for (final chunk in splitDiffIntoChunks(file.path, file.diffText!)) {
        chunksByStableId[chunk.stableId] = chunk;
      }
    }

    if (chunksByStableId.isEmpty) {
      _renderCentered('<p>No reviewable sections found.</p>');
      return;
    }

    final chunksByFilePath = <String, List<DiffChunk>>{};
    for (final chunk in chunksByStableId.values) {
      chunksByFilePath.putIfAbsent(chunk.filePath, () => []).add(chunk);
    }

    final String pullRequestId;
    final Map<String, String> sectionIdByStableId;
    final Map<String, ReviewStatus> savedState;
    Map<String, SectionCodeContext> codeContextByStableId;
    try {
      pullRequestId = await upsertPullRequest(owner: owner, repo: repo, number: prNumber);
      sectionIdByStableId = await upsertSections(
        pullRequestId: pullRequestId,
        chunks: chunksByStableId.values.toList(),
      );
      savedState = await loadReviewStates(sectionIds: sectionIdByStableId.values.toList());
    } catch (e) {
      _renderCentered('<p class="error">Failed to load review state: ${_escapeHtml(e.toString())}</p>');
      return;
    }

    try {
      codeContextByStableId = await analyzeChangedFiles(files, chunksByFilePath);
    } catch (e) {
      // Best-effort feature -- classification/relationship data is a
      // labeling aid, not something the rest of the review flow depends
      // on, so a failure here shouldn't block showing the PR at all.
      web.console.error('Tree-sitter analysis failed: $e'.toJS);
      codeContextByStableId = {};
    }

    _sections = [];
    _diffTextBySectionId.clear();
    for (final entry in chunksByStableId.entries) {
      final stableId = entry.key;
      final chunk = entry.value;
      final sectionId = sectionIdByStableId[stableId]!;
      final codeContext = codeContextByStableId[stableId];
      _sections.add(
        Section(
          id: sectionId,
          filePath: chunk.filePath,
          startLine: chunk.startLine,
          endLine: chunk.endLine,
          isSimple: chunk.isSimple,
          codeKind: codeContext?.kind,
          relatedSectionIds: codeContext?.relatedStableIds.map((id) => sectionIdByStableId[id]!).toSet(),
          status: savedState[sectionId], // null if this section hasn't been reviewed before
        ),
      );
      _diffTextBySectionId[sectionId] = chunk.diffText;
    }

    _render();
  }

  /// Shows a centered, full-page message — used for loading/error states
  /// that happen before there's a real PR to show.
  void _renderCentered(String innerHtml) {
    _setHtml(outputElement, '<div class="centered-screen">$innerHtml</div>');
  }

  /// A branded loading state -- spinner under DiffState's mark, with an
  /// optional line saying what's loading. Used instead of a bare spinner
  /// so the page never looks broken/blank while a PR is being fetched.
  String _loadingCard({String? subtitle}) {
    return '<div class="loading-card">'
        '<div class="brand-mark brand-mark-lg">◆</div>'
        '<div class="spinner"></div>'
        '${subtitle != null ? '<p>$subtitle</p>' : ''}'
        '</div>';
  }

  void _renderSignInPrompt() {
    _setHtml(
      outputElement,
      '<div class="centered-screen">'
      '<div class="sign-in-card">'
      '<div class="brand-mark brand-mark-lg">◆</div>'
      '<h1>DiffState</h1>'
      '<p>Sign in with GitHub to review ${_escapeHtml('$owner/$repo')} <span class="pr-number">#$prNumber</span></p>'
      '<button id="sign-in-btn">Sign in with GitHub</button>'
      '</div>'
      '</div>',
    );
    final button = outputElement.querySelector('#sign-in-btn') as web.HTMLButtonElement;
    button.addEventListener(
      'click',
      ((web.Event _) {
        signInWithGitHub();
      }).toJS,
    );
  }

  /// Rebuilds the entire page from the current in-memory section state.
  /// Simple full re-render on every change — fine at this scale, and
  /// avoids fiddly targeted-DOM-update bugs while the UI is still taking
  /// shape.
  ///
  /// Layout is a persistent sidebar (branding, PR progress, file list) next
  /// to a scrolling main panel (the actual diff/review content) — the
  /// sidebar never scrolls out of view, unlike the old links-only strip at
  /// the top of the page, which is the whole point: it should always be
  /// obvious there are other files and always be one click to reach them.
  void _render() {
    final filePaths = <String>[];
    for (final section in _sections) {
      if (!filePaths.contains(section.filePath)) filePaths.add(section.filePath);
    }

    final resolvedCount = _sections.where((s) => s.status != null).length;
    final progressPercent = _sections.isEmpty ? 0 : (resolvedCount / _sections.length * 100).round();

    final buffer = StringBuffer();
    buffer.writeln('<div class="app-shell">');

    buffer.writeln('<aside class="sidebar">');
    buffer.writeln('<div class="sidebar-brand"><span class="brand-mark">◆</span>DiffState</div>');
    buffer.writeln('<div class="sidebar-pr">');
    buffer.writeln('<div class="pr-repo">${_escapeHtml('$owner/$repo')}</div>');
    buffer.writeln('<div class="pr-number">#$prNumber</div>');
    buffer.writeln(
      '<div class="pr-progress-bar"><div class="pr-progress-fill" style="width: $progressPercent%"></div></div>',
    );
    buffer.writeln('<div class="pr-progress-text">${_progressBadge(_sections)}</div>');
    buffer.writeln('</div>');
    buffer.writeln(_renderFileNav(filePaths));
    buffer.writeln('</aside>');

    buffer.writeln('<main class="main-content">');

    // Group files by folder (everything before the last "/") so related
    // files sit together and can be collapsed as one unit — the point is
    // to let you skip past a whole folder you don't need right now instead
    // of scrolling past every file in it one at a time.
    final filesByFolder = <String, List<String>>{};
    for (final filePath in filePaths) {
      filesByFolder.putIfAbsent(_folderOf(filePath), () => []).add(filePath);
    }

    for (final folder in filesByFolder.keys) {
      final folderFilePaths = filesByFolder[folder]!;
      final folderSections = _sections.where((s) => folderFilePaths.contains(s.filePath)).toList();
      final collapsed = _collapsedGroups.contains(folder);

      buffer.writeln('<div class="folder-group">');
      buffer.writeln(
        '<button class="folder-group-header" data-group="${_escapeHtml(folder)}">'
        '<span class="folder-group-chevron">${collapsed ? '▸' : '▾'}</span>'
        '<span class="folder-group-path">${_escapeHtml(folder)}</span>'
        '${_progressBadge(folderSections)}'
        '</button>',
      );
      buffer.writeln('<div class="folder-group-body${collapsed ? ' folder-group-body-collapsed' : ''}">');

      for (final filePath in folderFilePaths) {
        final i = filePaths.indexOf(filePath);
        final fileSections = _sections.where((s) => s.filePath == filePath).toList();

        buffer.writeln('<section class="file-block" id="${_fileAnchorId(i)}">');
        buffer.writeln(
          '<div class="file-block-header">${_escapeHtml(filePath)} '
          '${_progressBadge(fileSections)}</div>',
        );
        for (final section in fileSections) {
          buffer.write(_renderSection(section));
        }
        buffer.writeln('</section>');
      }

      buffer.writeln('</div>'); // folder-group-body
      buffer.writeln('</div>'); // folder-group
    }
    buffer.writeln('</main>');

    buffer.writeln('</div>');

    _setHtml(outputElement, buffer.toString());
    _attachButtonListeners();
    _attachGroupToggleListeners();
  }

  /// Builds a small colored badge summarizing a group of sections: green
  /// "Done" once every one of them has a decision, red "N left" if any of
  /// them is marked Needs changes (surfaces above plain "still pending",
  /// since it means someone flagged an actual problem), otherwise a
  /// neutral "N left". Used for the overall PR progress, each folder
  /// group, and each individual file — same colors/wording everywhere
  /// progress shows up, so "red always means something needs attention"
  /// holds throughout the page.
  String _progressBadge(List<Section> sections) {
    final total = sections.length;
    final left = sections.where((s) => s.status == null).length;
    final hasNeedsChanges = sections.any((s) => s.status == ReviewStatus.needsChanges);

    final String stateClass;
    final String label;
    if (hasNeedsChanges) {
      stateClass = 'progress-badge-attention';
      label = '$left left';
    } else if (left == 0) {
      stateClass = 'progress-badge-done';
      label = 'Done';
    } else {
      stateClass = 'progress-badge-pending';
      label = '$left left';
    }

    return '<span class="progress-badge $stateClass">$label</span> '
        '<span class="progress-count">$total total</span>';
  }

  /// The folder a file lives in, used to group related files together —
  /// everything before the last "/", or "(root)" for a file with no
  /// folder in its path.
  String _folderOf(String filePath) {
    final slash = filePath.lastIndexOf('/');
    return slash == -1 ? '(root)' : filePath.substring(0, slash);
  }

  /// The in-page anchor id for the Nth file's section, used to jump
  /// straight to it from the file nav list. Based on position rather than
  /// the file path itself, since a path can contain characters that would
  /// need extra escaping to be a valid HTML id.
  String _fileAnchorId(int index) => 'file-$index';

  /// Renders the list of changed files as jump links, in the sidebar — in
  /// whichever order GitHub returned them within each group (no sorting
  /// beyond grouping — see DESIGN.md). Plain anchor links, so clicking one
  /// just uses the browser's native in-page jump — no click handling
  /// needed in Dart for this part.
  ///
  /// Grouped into three sections so it's obvious at a glance what needs
  /// attention: a file with any "Needs changes" section always surfaces
  /// first, regardless of how much of it is otherwise done.
  String _renderFileNav(List<String> filePaths) {
    final needsAttention = <int>[];
    final pending = <int>[];
    final reviewed = <int>[];

    for (var i = 0; i < filePaths.length; i++) {
      final fileSections = _sections.where((s) => s.filePath == filePaths[i]).toList();
      final hasNeedsChanges = fileSections.any((s) => s.status == ReviewStatus.needsChanges);
      final allReviewed = fileSections.every((s) => s.status != null);

      if (hasNeedsChanges) {
        needsAttention.add(i);
      } else if (allReviewed) {
        reviewed.add(i);
      } else {
        pending.add(i);
      }
    }

    final buffer = StringBuffer();
    buffer.writeln('<nav class="file-nav">');
    _renderFileNavGroup(buffer, 'Needs attention', needsAttention, filePaths);
    _renderFileNavGroup(buffer, 'Pending', pending, filePaths);
    _renderFileNavGroup(buffer, 'Reviewed', reviewed, filePaths);
    buffer.writeln('</nav>');
    return buffer.toString();
  }

  void _renderFileNavGroup(StringBuffer buffer, String label, List<int> indexes, List<String> filePaths) {
    if (indexes.isEmpty) return;

    buffer.writeln('<div class="file-nav-group-label">$label</div>');
    for (final i in indexes) {
      final filePath = filePaths[i];
      final fileSections = _sections.where((s) => s.filePath == filePath).toList();
      final fileResolved = fileSections.where((s) => s.status != null).length;
      final hasNeedsChanges = fileSections.any((s) => s.status == ReviewStatus.needsChanges);
      final allResolved = fileResolved == fileSections.length;

      final dotClass = hasNeedsChanges
          ? 'file-nav-dot-attention'
          : allResolved
          ? 'file-nav-dot-done'
          : '';

      final left = fileSections.length - fileResolved;
      final itemModifier = hasNeedsChanges
          ? ' file-nav-item-attention'
          : allResolved
          ? ' file-nav-item-done'
          : '';
      buffer.writeln(
        '<a href="#${_fileAnchorId(i)}" class="file-nav-item$itemModifier">'
        '<span class="file-nav-dot $dotClass"></span>'
        '<span class="file-nav-name">${_escapeHtml(filePath)}</span>'
        '<span class="file-nav-progress">${allResolved ? 'Done' : '$left left'}</span>'
        '</a>',
      );
    }
  }

  String _renderSection(Section section) {
    final diffText = _diffTextBySectionId[section.id] ?? '';
    final resolvedClass = section.status != null ? 'section-resolved' : '';
    final statusClass = section.status != null ? 'section-status-${section.status!.dbValue}' : '';

    final buffer = StringBuffer();
    buffer.writeln('<div class="section $resolvedClass $statusClass" id="section-${section.id}">');
    if (section.isSimple) {
      buffer.writeln('<span class="simple-badge">quick</span>');
    }
    if (section.codeKind != null) {
      buffer.writeln('<span class="kind-badge kind-badge-${section.codeKind}">${section.codeKind}</span>');
    }
    if (section.relatedSectionIds.isNotEmpty) {
      buffer.writeln(_renderRelatedLinks(section.relatedSectionIds));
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
        '⚡ Quick approve</button>',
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

  /// Finds every folder-group header and wires up its click handler to
  /// toggle that group collapsed/expanded. Same reason as
  /// [_attachButtonListeners]: has to run after every render.
  void _attachGroupToggleListeners() {
    final headers = outputElement.querySelectorAll('button.folder-group-header');
    for (var i = 0; i < headers.length; i++) {
      final header = headers.item(i) as web.HTMLButtonElement;
      final folder = header.getAttribute('data-group')!;
      header.addEventListener(
        'click',
        ((web.Event _) {
          if (!_collapsedGroups.remove(folder)) {
            _collapsedGroups.add(folder);
          }
          _render();
        }).toJS,
      );
    }
  }

  void _setStatus(String sectionId, ReviewStatus status) {
    final section = _sections.firstWhere((s) => s.id == sectionId);
    section.status = status;
    _render(); // update the UI immediately, don't wait on the network round-trip

    // Fire-and-forget: if this fails, the click still looks like it worked
    // locally, but the decision won't have actually been saved. Acceptable
    // for now — a real error-reporting path can come later if this proves
    // to be a real problem.
    saveSectionStatus(sectionId: sectionId, status: status).catchError((e) {
      web.console.error('Failed to save review status: $e'.toJS);
    });
  }

  /// Wraps each line of a diff in a span so added/removed lines can be
  /// colored differently in CSS.
  /// Groups consecutive lines of the same kind (added/removed/header/
  /// context) into a single block sharing one background, instead of
  /// giving every individual line its own separate colored block — the
  /// latter reads as a stack of stripes with visible seams between them,
  /// rather than one contiguous highlighted region, when several
  /// added/removed lines are next to each other.
  String _renderDiffLines(String diffText) {
    final buffer = StringBuffer();
    String? currentClass;
    final currentGroup = <String>[];

    void flushGroup() {
      if (currentClass == null || currentGroup.isEmpty) return;
      buffer.write('<div class="$currentClass">');
      buffer.write(currentGroup.map(_escapeHtml).join('\n'));
      buffer.write('</div>');
    }

    for (final line in diffText.split('\n')) {
      final cssClass = line.startsWith('+')
          ? 'diff-added'
          : line.startsWith('-')
          ? 'diff-removed'
          : line.startsWith('@@')
          ? 'diff-header'
          : 'diff-context';

      if (cssClass != currentClass) {
        flushGroup();
        currentClass = cssClass;
        currentGroup.clear();
      }
      currentGroup.add(line);
    }
    flushGroup();

    return buffer.toString();
  }

  /// Renders clickable chips for sections that plausibly relate to this
  /// one (a definition and its within-diff usages) -- clicking one jumps
  /// straight to it, using the section-level anchor ids set in
  /// [_renderSection]. A guess to help pick review order, not a
  /// guarantee, so it's labeled "may relate to" rather than stated
  /// flatly.
  String _renderRelatedLinks(Set<String> relatedSectionIds) {
    final buffer = StringBuffer();
    buffer.writeln('<div class="related-links">May relate to: ');
    for (final relatedId in relatedSectionIds) {
      final related = _sections.firstWhere((s) => s.id == relatedId);
      buffer.writeln(
        '<a href="#section-$relatedId" class="related-chip">${_escapeHtml(_basename(related.filePath))}</a>',
      );
    }
    buffer.writeln('</div>');
    return buffer.toString();
  }

  /// The last path segment of a file path, e.g. "review_page.dart" for
  /// "lib/review_page.dart" -- used to keep related-section chips short.
  String _basename(String filePath) {
    final slash = filePath.lastIndexOf('/');
    return slash == -1 ? filePath : filePath.substring(slash + 1);
  }

  String _escapeHtml(String text) =>
      text.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
}
