import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'adapters/code_host.dart';
import 'adapters/github_adapter.dart';
import 'adapters/github_app_adapter.dart';
import 'agent_context.dart';
import 'agent_context_manifest.dart';
import 'agent_context_supabase.dart';
import 'auth.dart';
import 'brand.dart';
import 'demo_review.dart';
import 'diff.dart';
import 'dry_run.dart';
import 'explain_block.dart';
import 'find_usage.dart';
import 'github_pr_control.dart';
import 'models.dart';
import 'narrate_pr_client.dart';
import 'narrate_pr_persistence.dart';
import 'navigation_routes.dart';
import 'persistence.dart';
import 'pr_comments_client.dart';
import 'pr_split_client.dart';
import 'pr_split_persistence.dart';
import 'reviewer_identity.dart';
import 'review_workspace.dart';
import 'selection_target.dart';
import 'supabase_client.dart';
import 'trial_entitlement.dart';
import 'usage_search.dart';
import 'user_profile.dart';
import 'user_profile_data.dart';

/// Sets an element's HTML content. A plain Dart String can't be assigned to
/// `innerHTML` directly — the browser API requires the JS interop wrapper,
/// which `.toJS` (from `dart:js_interop`) provides. Kept in one place so
/// that detail doesn't need repeating everywhere this is used.
void _setHtml(web.HTMLElement element, String html) {
  element.innerHTML = html.toJS;
}

/// Which of the selection toolbar's actions was clicked -- see
/// [ReviewPage._actOnSelection].
enum _SelectionAction { explain, usage, dryRun, comment }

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
  final bool persistReviewState;

  List<Section> _sections = [];

  /// The raw diff text for each section, keyed by section id. Kept
  /// separately from [Section] itself since a saved section (once there's
  /// a real database) won't carry its full diff text around — only what's
  /// needed to render it here, in this page, right now.
  final Map<String, String> _diffTextBySectionId = {};

  /// Captured agent activity keyed to the section it produced or changed.
  final Map<String, AgentContext> _agentContextBySectionId = {};

  /// Which folder groups are currently collapsed, by folder path. Persists
  /// across re-renders — re-rendering happens on every status change, and
  /// collapsing a group shouldn't reset just because you reviewed
  /// something in a different one.
  final Set<String> _collapsedGroups = {};

  AgentContextFilter _agentContextFilter = AgentContextFilter.all;

  String? _openAgentContextSectionId;

  /// Every changed file in this PR -- kept around (not just a local
  /// variable in [load]) so an "explain this block" click can look up and
  /// lazily fetch that one file's real content on demand, rather than
  /// eagerly fetching every file's content up front.
  List<ChangedFile> _files = [];
  final ExplainBlockClient _explainBlockClient = const ExplainBlockClient();
  final FindUsageClient _findUsageClient = const FindUsageClient();
  final DryRunClient _dryRunClient = const DryRunClient();
  final SplitPrClient _splitPrClient = const SplitPrClient();
  final NarratePrClient _narratePrClient = const NarratePrClient();
  final GitHubPullRequestControlClient _pullRequestControlClient =
      const GitHubPullRequestControlClient();
  final PullRequestCommentsClient _pullRequestCommentsClient =
      const PullRequestCommentsClient();

  /// Cached "explain this block" results, keyed by a section id (the
  /// per-section button) or a synthetic `file:start:end` key (an ad-hoc
  /// text-selection request) -- fetched once per key and kept for the
  /// rest of this page view (re-opening the panel doesn't refetch).
  final Map<String, ExplainBlockResult> _explainResultsBySectionId = {};
  final Set<String> _explainLoadingSectionIds = {};
  final Map<String, String> _explainErrorsBySectionId = {};

  /// Cached "show usage" results, keyed the same way as the explain maps
  /// above -- a section id, or a synthetic selection key. Unlike explain,
  /// a usage search is always about one specific variable name, so
  /// [_usageVariableByKey] records which name each key's result (or
  /// in-flight request) is actually for, letting a retry or a later
  /// re-request for a *different* variable under the same key replace it
  /// rather than mixing results together.
  final Map<String, UsageResult> _usageResultsByKey = {};
  final Set<String> _usageLoadingKeys = {};
  final Map<String, String> _usageErrorsByKey = {};
  final Map<String, String> _usageVariableByKey = {};

  /// "Dry run" state, keyed the same way as explain/usage above. Unlike
  /// those, opening a dry run doesn't fetch anything by itself --
  /// [_dryRunRequestedKeys] just marks that the panel's dry-run section
  /// should render at all (starting with the sample-input form); a real
  /// request only fires once the reviewer clicks "Run" or "Generate
  /// sample data". [_dryRunStepIndexByKey] is which step of an already-
  /// fetched result is currently shown -- "Next"/"Prev" only change this,
  /// never re-fetch. [_dryRunInputsTextByKey] remembers the freeform
  /// input text a request actually used, so "Try again" after a failure
  /// retries with the same inputs instead of losing them.
  final Set<String> _dryRunRequestedKeys = {};
  final Map<String, DryRunResult> _dryRunResultsByKey = {};
  final Set<String> _dryRunLoadingKeys = {};
  final Map<String, String> _dryRunErrorsByKey = {};
  final Map<String, int> _dryRunStepIndexByKey = {};
  final Map<String, String?> _dryRunInputsTextByKey = {};

  /// What each explain key actually refers to -- recorded the moment a
  /// request starts, so a later retry or variable-trace click can look
  /// up the right file/line-range without needing to re-derive it (a
  /// synthetic selection key has no [Section] to look it up from the
  /// way a section id does).
  final Map<String, ({String filePath, int startLine, int endLine})>
  _explainTargetsByKey = {};

  /// Which sections currently have their "explain this block" panel open
  /// -- more than one can be open at once, unlike the single-drawer agent
  /// context panel, since these are small inline panels, not a page-wide
  /// side drawer.
  final Set<String> _openExplainSectionIds = {};

  /// Whatever the reviewer currently has selected in a diff, if anything
  /// -- kept only so the floating selection toolbar knows what to act on
  /// when a button is clicked. Never itself triggers a re-render: the
  /// toolbar is shown/hidden by direct DOM manipulation, not through
  /// [_render], specifically so a live browser text selection is never
  /// wiped out by a full-page re-render the moment it's made.
  ({String filePath, int startLine, int endLine, String selectedText})?
  _pendingSelection;

  /// The floating toolbar shown near a text selection inside a diff --
  /// created once (lazily, on first use) and appended directly to
  /// `document.body`, not inside [outputElement], so it survives every
  /// [_render] untouched instead of being destroyed and recreated with
  /// each one.
  web.HTMLElement? _selectionToolbarElement;
  bool _selectionListenerAttached = false;

  String? _accountError;
  TrialEntitlement? _entitlement;
  UserProfile? _profile;
  int _activeFileIndex = 0;

  /// This PR's database row id, set once [load] resolves -- null in
  /// preview mode (which skips persistence entirely by design, see
  /// [load]). "Split this PR" needs this to cache/load a split, so it's
  /// unavailable in preview mode the same way agent context already is.
  String? _pullRequestId;

  /// The current proposed split, if one has been computed (this session,
  /// or a previous one and loaded back from Supabase) -- purely an
  /// internal SapphireAI grouping, never reflected back to GitHub as
  /// real pull requests.
  PrSplitResult? _splitResult;
  bool _splitLoading = false;
  String? _splitError;

  /// Whether the reviewer has ever asked to see the Split view this page
  /// load -- false means the "Split" tab isn't even shown in the tab bar
  /// (see `_renderReviewToolbar`), only a small "Split this PR" entry
  /// point in the Files toolbar. [load] does still quietly check Supabase
  /// for a previously-computed split in the background regardless of
  /// this flag (restoring old state on load, same as review status or
  /// agent context already do, isn't itself "unsolicited output") -- but
  /// nothing is ever *shown* until this becomes true.
  bool _splitViewRequested = false;

  /// When a reviewer is reviewing one split group specifically (via
  /// "Review this group" on the Split tab), the Files tab is filtered
  /// down to just that group's file paths -- null means no filter, show
  /// everything, same as before this feature existed.
  Set<String>? _activeSplitGroupFilePaths;
  String? _activeSplitGroupTitle;

  /// The current "Walk me through this PR" narrative, if one has been
  /// computed (this session, or a previous one loaded back from
  /// Supabase) -- see `PrSplitResult` above for the equivalent Split
  /// state; same shape of flags for the same reason.
  NarratePrResult? _narrateResult;
  bool _narrateLoading = false;
  String? _narrateError;

  /// Whether the reviewer has ever asked to see the walkthrough this page
  /// load -- same "never shown until explicitly requested" rule as
  /// `_splitViewRequested`.
  bool _narrateViewRequested = false;

  /// Which feature (beat) of the current narrative is showing, for the
  /// Prev/Next navigation -- same one-at-a-time pattern Dry Run's steps
  /// already use (`_dryRunStepIndexByKey`), just a single index since
  /// only one narrative is ever open at a time (unlike Dry Run, which can
  /// have several open selections at once).
  int _narrateFeatureIndex = 0;

  GitHubPullRequestSnapshot? _pullRequestSnapshot;
  bool _pullRequestControlLoading = false;
  String? _pullRequestControlError;
  bool _pullRequestReconnectRequired = false;
  String? _pullRequestAction;
  String? _pullRequestActionNotice;
  String? _pullRequestActionError;
  bool _showChangeRequestForm = false;
  bool _showReviewerPicker = false;
  final Set<String> _selectedReviewerLogins = {};
  bool _showMergeConfirmation = false;
  String? _selectedMergeMethod;
  GitHubStackPullRequest? _nextStackPullRequestAfterMerge;
  ReviewWorkspaceTab _workspaceTab = ReviewWorkspaceTab.files;

  /// Every comment thread on this PR -- general PR comments and inline
  /// per-line comments alike, loaded together from `github-pr-comments`.
  /// General ones render in the Discussion tab; inline ones render next to
  /// their diff line (see `_renderInlineCommentsForLine`).
  List<PullRequestCommentThread> _commentThreads = [];
  bool _commentThreadsLoading = false;
  String? _commentThreadsError;

  /// A "start a new inline comment" compose box opened from the selection
  /// toolbar's Comment button, keyed by file+line (`_commentLineKey`) so
  /// it renders right at that line, not at the end of the file the way
  /// Explain/Show usage panels do.
  final Set<String> _commentComposeOpenKeys = {};
  final Map<String, ({String filePath, int line})> _commentComposeTargetsByKey =
      {};
  final Set<String> _commentPostingKeys = {};
  final Map<String, String> _commentPostErrorsByKey = {};

  /// Which existing inline thread currently has its reply box open, and
  /// which reply is currently being posted / most recently failed.
  final Set<String> _openReplyThreadIds = {};
  final Set<String> _replyPostingThreadIds = {};
  final Map<String, String> _replyErrorsByThreadId = {};
  final Set<String> _resolvingThreadIds = {};

  bool _generalCommentComposeOpen = false;
  bool _generalCommentPosting = false;
  String? _generalCommentError;

  /// The signed-in reviewer's own private notes, keyed by section id --
  /// never anyone else's, enforced by `reviewer_notes`' row-level
  /// security. Only ever populated when persistence is on (see [load]).
  Map<String, String> _reviewerNotesBySectionId = {};
  final Set<String> _openNoteSectionIds = {};
  final Set<String> _noteSavingSectionIds = {};
  final Map<String, String> _noteSaveErrorsBySectionId = {};

  ReviewPage({
    required this.owner,
    required this.repo,
    required this.prNumber,
    required this.outputElement,
    this.persistReviewState = true,
  });

  /// Loads a network-free review fixture through the same UI as a real PR.
  /// Review decisions stay in memory and are reset on page refresh.
  void loadDemo(DemoReviewData data) {
    _sections = data.sections;
    _diffTextBySectionId
      ..clear()
      ..addAll(data.diffTextBySectionId);
    _agentContextBySectionId
      ..clear()
      ..addAll(data.agentContextBySectionId);
    _render();
  }

  /// Handles a returning sign-in redirect if there is one, then either
  /// shows a sign-in prompt or loads the PR, builds the section list, and
  /// renders the page.
  Future<void> load() async {
    renderLoadingShell('Preparing review');

    if (persistReviewState) {
      if (supabase.auth.currentSession == null) {
        _renderSignInPrompt();
        return;
      }

      final profileLoad = syncCurrentUserProfile();
      final entitlementLoad = loadTrialEntitlement();
      try {
        _profile = await profileLoad;
      } catch (error) {
        _accountError = 'Account profile sync is temporarily unavailable.';
        web.console.warn('SapphireAI profile sync failed: $error'.toJS);
      }

      try {
        _entitlement = await entitlementLoad;
        if (!_entitlement!.isActiveAt(DateTime.now())) {
          _renderTrialExpired();
          return;
        }
      } catch (error) {
        web.console.error('SapphireAI trial check failed: $error'.toJS);
        _renderCentered(
          '<div class="sign-in-card"><h1>Trial status unavailable</h1><p>SapphireAI could not verify this review right now.</p><a class="button-link" href="/">Return to workspace</a></div>',
        );
        return;
      }
    }

    renderLoadingShell('Loading changed files');
    if (supabase.auth.currentSession != null) {
      unawaited(_loadPullRequestControl());
      unawaited(_loadCommentThreads());
    }

    List<ChangedFile> files;
    try {
      // Try the plain public fetch first — it's cheaper (no Edge Function
      // round trip) and works for the vast majority of repos. Only fall
      // back to the GitHub App path when the public fetch can't find the
      // repo at all, which also covers "it's private."
      try {
        files = await GitHubAdapter().fetchPullRequestFiles(
          owner,
          repo,
          prNumber,
        );
      } on RepoNotFoundOrPrivate {
        files = await GitHubAppAdapter().fetchPullRequestFiles(
          owner,
          repo,
          prNumber,
        );
      }
    } on GitHubAppNotInstalled catch (e) {
      _renderCentered(
        '<div class="sign-in-card">'
        '<p>This repo is either private or doesn\'t exist. If it\'s private, '
        'install SapphireAI\'s GitHub App on it to review it here.</p>'
        '<a class="button-link" href="${e.installUrl}" target="_blank" rel="noopener">'
        'Install SapphireAI on GitHub</a>'
        '</div>',
      );
      return;
    } catch (e) {
      _renderCentered(
        '<p class="error">Failed to load PR: ${_escapeHtml(e.toString())}</p>',
      );
      return;
    }

    _files = files;

    final chunksByStableId = <String, DiffChunk>{};
    for (final file in files) {
      if (file.path == agentContextManifestPath) continue;
      if (file.diffText == null) {
        continue; // Binary or too-large file, nothing to show.
      }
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

    final Map<String, String> sectionIdByStableId;
    final Map<String, ReviewStatus> savedState;
    Map<String, AgentContext> agentContextByStableId;
    String? pullRequestId;
    if (persistReviewState) {
      try {
        pullRequestId = await upsertPullRequest(
          owner: owner,
          repo: repo,
          number: prNumber,
        );
        sectionIdByStableId = await upsertSections(
          pullRequestId: pullRequestId,
          chunks: chunksByStableId.values.toList(),
        );
        savedState = await loadReviewStates(
          sectionIds: sectionIdByStableId.values.toList(),
        );
        _reviewerNotesBySectionId = await loadReviewerNotes(
          sectionIds: sectionIdByStableId.values.toList(),
        );
      } catch (e) {
        _renderCentered(
          '<p class="error">Failed to load review state: ${_escapeHtml(e.toString())}</p>',
        );
        return;
      }
    } else {
      sectionIdByStableId = {
        for (final stableId in chunksByStableId.keys) stableId: stableId,
      };
      savedState = {};
      _reviewerNotesBySectionId = {};
    }

    try {
      // Real PRs with persistence on read from Supabase -- real access
      // control, not a git file anyone with repo access can read
      // forever. Preview mode has no pull_request_id to key off (it
      // skips persistence entirely by design), so it falls back to the
      // git sidecar manifest instead of showing no agent context at all.
      agentContextByStableId = pullRequestId != null
          ? await loadAgentContextFromSupabase(pullRequestId, chunksByFilePath)
          : await loadAgentContextManifest(files, chunksByFilePath);
    } catch (e) {
      web.console.error('Agent context load failed: $e'.toJS);
      agentContextByStableId = {};
    }

    _sections = [];
    _diffTextBySectionId.clear();
    _agentContextBySectionId.clear();
    for (final entry in chunksByStableId.entries) {
      final stableId = entry.key;
      final chunk = entry.value;
      final sectionId = sectionIdByStableId[stableId]!;
      _sections.add(
        Section(
          id: sectionId,
          filePath: chunk.filePath,
          startLine: chunk.startLine,
          endLine: chunk.endLine,
          isSimple: chunk.isSimple,
          status: savedState[sectionId], // null if this section hasn't been reviewed before
        ),
      );
      _diffTextBySectionId[sectionId] = chunk.diffText;
      final agentContext = agentContextByStableId[stableId];
      if (agentContext != null) {
        _agentContextBySectionId[sectionId] = agentContext;
      }
    }

    _pullRequestId = pullRequestId;
    _render();

    if (pullRequestId != null) {
      unawaited(_loadCachedSplit(pullRequestId));
      unawaited(_loadCachedNarrative(pullRequestId));
    }
  }

  /// Loads a previously-computed split for this PR, if any, so reopening
  /// a PR shows the same split every reviewer already saw rather than
  /// needing "Split this PR" clicked again. Best-effort: a failure here
  /// just leaves the Split tab in its normal "not split yet" state,
  /// rather than surfacing as a page-breaking error.
  Future<void> _loadCachedSplit(String pullRequestId) async {
    try {
      final result = await loadPrSplit(pullRequestId);
      if (result != null && result.groups.isNotEmpty) {
        _splitResult = result;
        _render();
      }
    } catch (e) {
      web.console.error('Failed to load cached PR split: $e'.toJS);
    }
  }

  /// Computes and caches a fresh split for this PR -- always a real LLM
  /// call, so this only ever runs when a reviewer explicitly clicks
  /// "Split this PR" or "Recompute" (never automatically). Saving the
  /// result is fire-and-forget: a save failure shouldn't stop the
  /// reviewer from seeing and using the split they just got back.
  Future<void> _splitThisPr() async {
    _splitLoading = true;
    _splitError = null;
    _render();

    try {
      final statsByFilePath = <String, FileChangeStats>{
        for (final file in _files) file.path: summarizeDiff(file.diffText),
      };
      final result = await _splitPrClient.splitPr(
        statsByFilePath: statsByFilePath,
        aiHintByFilePath: _aiHintByFilePath(),
        overallGoalHints: _overallGoalHints(),
      );
      _splitResult = result;
      final pullRequestId = _pullRequestId;
      if (pullRequestId != null) {
        unawaited(
          savePrSplit(pullRequestId: pullRequestId, result: result).catchError((
            e,
          ) {
            web.console.error('Failed to save PR split: $e'.toJS);
          }),
        );
      }
    } on SplitPrUnavailable catch (e) {
      _splitError = e.message;
    } catch (_) {
      _splitError = 'Could not split this PR right now.';
    } finally {
      _splitLoading = false;
      _render();
    }
  }

  /// One short hint per file, drawn from this PR's real captured AI
  /// agent context (Phase 11 -- already loaded into
  /// [_agentContextBySectionId] for the review page's agent-context
  /// filter, not a new fetch). Empty for a PR with no captured context
  /// at all, which is most PRs -- `split-pr` treats this as fully
  /// optional. Only the first captured section per file is used, since
  /// this is meant as a cheap grounding hint, not an exhaustive summary.
  Map<String, String> _aiHintByFilePath() {
    final hints = <String, String>{};
    for (final section in _sections) {
      if (hints.containsKey(section.filePath)) continue;
      final context = _agentContextBySectionId[section.id];
      if (context == null || context.outcomeSummary.isEmpty) continue;
      hints[section.filePath] = context.outcomeSummary;
    }
    return hints;
  }

  /// Distinct prompts captured across this PR's agent context -- the
  /// closest real signal for "what was this PR as a whole actually
  /// trying to do". Empty for a PR with no captured context.
  List<String> _overallGoalHints() {
    final hints = <String>{};
    for (final context in _agentContextBySectionId.values) {
      if (context.prompt.isEmpty) continue;
      hints.add(context.prompt);
      if (hints.length >= 8) break;
    }
    return hints.toList();
  }

  /// The one action that reveals the Split view -- clicking the entry
  /// button in the Files toolbar. Switches to the tab and, if nothing's
  /// been computed or loaded for this PR yet, kicks off the split
  /// immediately (skipping a redundant second click for the common
  /// first-time case); if a result already loaded quietly in the
  /// background (see [_loadCachedSplit]), it's just shown.
  void _activateSplitView() {
    _splitViewRequested = true;
    _workspaceTab = ReviewWorkspaceTab.split;
    if (_splitResult == null && !_splitLoading && _splitError == null) {
      unawaited(_splitThisPr());
    } else {
      _render();
    }
  }

  /// Loads a previously-computed narrative for this PR, if any -- same
  /// best-effort, quiet-on-failure shape as [_loadCachedSplit].
  Future<void> _loadCachedNarrative(String pullRequestId) async {
    try {
      final result = await loadPrNarrative(pullRequestId);
      if (result != null && result.features.isNotEmpty) {
        _narrateResult = result;
        _render();
      }
    } catch (e) {
      web.console.error('Failed to load cached PR narrative: $e'.toJS);
    }
  }

  /// Computes and caches a fresh narrative for this PR -- always a real
  /// LLM call, only ever run when a reviewer explicitly clicks "Walk me
  /// through this PR" or "Recompute" (never automatically), same rule as
  /// [_splitThisPr].
  Future<void> _narratePr() async {
    _narrateLoading = true;
    _narrateError = null;
    _render();

    try {
      final statsBySectionId = <String, FileChangeStats>{
        for (final section in _sections)
          section.id: summarizeDiff(_diffTextBySectionId[section.id]),
      };
      final result = await _narratePrClient.narratePr(
        sections: _sections,
        statsBySectionId: statsBySectionId,
        diffTextBySectionId: _diffTextBySectionId,
        aiHintBySectionId: _aiHintBySectionId(),
        agentContext: _agentContextEntriesForNarrate(),
      );
      _narrateResult = result;
      _narrateFeatureIndex = 0;
      final pullRequestId = _pullRequestId;
      if (pullRequestId != null) {
        unawaited(
          savePrNarrative(
            pullRequestId: pullRequestId,
            result: result,
          ).catchError((e) {
            web.console.error('Failed to save PR narrative: $e'.toJS);
          }),
        );
      }
    } on NarratePrUnavailable catch (e) {
      _narrateError = e.message;
    } catch (_) {
      _narrateError = 'Could not walk through this PR right now.';
    } finally {
      _narrateLoading = false;
      _render();
    }
  }

  /// Per-section AI hints for `narrate-pr`, same idea as
  /// [_aiHintByFilePath] but keyed by section id rather than deduped to
  /// one per file -- a narrative groups by section, not file, so it
  /// benefits from every section's own hint rather than just the first
  /// one seen per file.
  Map<String, String> _aiHintBySectionId() {
    final hints = <String, String>{};
    for (final section in _sections) {
      final context = _agentContextBySectionId[section.id];
      if (context == null || context.outcomeSummary.isEmpty) continue;
      hints[section.id] = context.outcomeSummary;
    }
    return hints;
  }

  /// Real captured prompt/reasoning pairs for `narrate-pr`'s hook --
  /// unlike [_overallGoalHints] (deduped to distinct prompt text only),
  /// this keeps each entry's file and reasoning too, since the hook
  /// benefits from the fuller picture. Deduped by the (prompt, reasoning)
  /// pair, not per section -- found live, one shared agent session across
  /// every section in a PR (the normal case for a whole-PR capture) sent
  /// the *same* prompt text once per section (7 sections, 1 real prompt,
  /// 7 duplicated entries), which was large enough on its own to blow
  /// Groq's completion budget. Capped the same way the Edge Function
  /// itself caps its input (20), so a PR with genuinely many distinct
  /// captured moments still doesn't grow the request without bound.
  List<NarrateAgentContextEntry> _agentContextEntriesForNarrate() {
    final entries = <NarrateAgentContextEntry>[];
    final seen = <String>{};
    for (final section in _sections) {
      final context = _agentContextBySectionId[section.id];
      if (context == null || context.prompt.isEmpty) continue;
      final key = '${context.prompt} ${context.reasoningSummary}';
      if (!seen.add(key)) continue;
      entries.add((
        filePath: section.filePath,
        prompt: context.prompt,
        reasoning: context.reasoningSummary,
      ));
      if (entries.length >= 20) break;
    }
    return entries;
  }

  /// The one action that reveals the walkthrough view -- clicking the
  /// entry button above the file list. Same "kick off immediately unless
  /// something's already loaded" shape as [_activateSplitView].
  void _activateNarrateView() {
    _narrateViewRequested = true;
    _workspaceTab = ReviewWorkspaceTab.narrate;
    if (_narrateResult == null && !_narrateLoading && _narrateError == null) {
      unawaited(_narratePr());
    } else {
      _render();
    }
  }

  void _renderPreservingScroll() {
    final currentMain =
        outputElement.querySelector('.main-content') as web.HTMLElement?;
    final mainScrollTop = currentMain?.scrollTop ?? 0;
    final pageScrollTop = web.window.scrollY;
    _render();
    final nextMain =
        outputElement.querySelector('.main-content') as web.HTMLElement?;
    if (nextMain != null) nextMain.scrollTop = mainScrollTop;
    web.window.scrollTo(web.ScrollToOptions(left: 0, top: pageScrollTop));
  }

  /// Shows a centered, full-page message — used for loading/error states
  /// that happen before there's a real PR to show.
  void _renderCentered(String innerHtml) {
    _setHtml(
      outputElement,
      '<div class="centered-screen"><div class="centered-review-state">'
      '$_queueLink$innerHtml'
      '</div></div>',
    );
  }

  String get _queueUrl {
    final params = Uri.base.queryParameters;
    final returnScope = params['return_scope'];
    if (persistReviewState &&
        (returnScope == 'owner' || returnScope == 'all')) {
      return workspaceDashboardRoute(
        current: Uri.base,
        owner: owner,
        repo: repo,
        scope: returnScope!,
        workspaceOwner: params['return_owner'],
      ).toString();
    }
    return dashboardRoute(
      current: Uri.base,
      owner: owner,
      repo: repo,
      previewMode: !persistReviewState,
    ).toString();
  }

  String get _queueLink =>
      '<a class="sidebar-queue-link" href="${_escapeHtml(_queueUrl)}">'
      '<span aria-hidden="true">&larr;</span>Back to queue</a>';

  /// Keeps the final review layout stable while authentication and PR data
  /// load, avoiding a full-screen spinner flash before the sidebar appears.
  void renderLoadingShell(String status) {
    final previewBadge = persistReviewState
        ? ''
        : '<span class="preview-mode-badge">Preview</span>';
    _setHtml(
      outputElement,
      '<div class="app-shell review-loading-shell">'
      '<aside class="sidebar">'
      '<div class="sidebar-brand">$sapphireMarkHtml$sapphireBrandLockupHtml$previewBadge</div>'
      '$_queueLink'
      '<div class="sidebar-pr">'
      '<span class="pr-overline">Pull request</span>'
      '<div class="pr-identity">'
      '<div class="pr-repo">${_escapeHtml('$owner/$repo')}</div>'
      '<div class="pr-number">#$prNumber</div>'
      '</div>'
      '</div>'
      '</aside>'
      '<main class="review-loading-main">'
      '<div class="review-loading-content" role="status" aria-live="polite">'
      '<span class="review-eyebrow">Pull request review</span>'
      '<div class="review-loading-status"><div class="spinner"></div>'
      '<strong>${_escapeHtml(status)}</strong></div>'
      '<div class="review-loading-line review-loading-line-wide"></div>'
      '<div class="review-loading-line"></div>'
      '</div>'
      '</main>'
      '</div>',
    );
  }

  /// Shows either the hosted sign-in flow or a safe local preview option.
  void _renderSignInPrompt() {
    final isLocal =
        Uri.base.host == '127.0.0.1' ||
        Uri.base.host == 'localhost' ||
        Uri.base.host == '::1';
    final previewParameters = {...Uri.base.queryParameters, 'preview': '1'};
    final previewUrl = Uri.base
        .replace(queryParameters: previewParameters)
        .toString();
    final heading = isLocal
        ? 'Preview this review locally'
        : 'Continue to this review';
    final intro = isLocal
        ? 'This local build can load the public pull request without using any saved GitHub account.'
        : 'Use your own GitHub identity. The repository below is the review target, not the account you are signing in as.';
    final action = isLocal
        ? '<a class="button-link auth-primary" href="${_escapeHtml(previewUrl)}">Preview this PR</a>'
        : '<button id="sign-in-btn">Continue with GitHub</button>';
    final permissionNote = isLocal
        ? '<div class="auth-permission-note">'
              '<span class="auth-permission-dot auth-preview-dot"></span>'
              '<span><strong>Local preview</strong>Review decisions reset when this page reloads</span>'
              '</div>'
        : '<div class="auth-permission-note">'
              '<span class="auth-permission-dot"></span>'
              '<span><strong>Identity only</strong>No repository permissions requested</span>'
              '</div>';
    final switchNote = isLocal
        ? ''
        : '<p class="auth-switch-note">GitHub will use the account active in this browser. To review as someone else, switch accounts on GitHub first.</p>';

    _setHtml(
      outputElement,
      '<div class="centered-screen auth-screen">'
      '<div class="auth-brand">'
      '$sapphireMarkHtml'
      '$sapphireBrandLockupHtml'
      '</div>'
      '<div class="sign-in-card">'
      '<span class="auth-kicker"><i></i>Pull request review</span>'
      '<h1>$heading</h1>'
      '<p class="auth-intro">$intro</p>'
      '<div class="auth-review-target">'
      '<span>Repository</span>'
      '<strong>${_escapeHtml('$owner/$repo')}</strong>'
      '<code>PR #$prNumber</code>'
      '</div>'
      '$action'
      '<p id="auth-error" class="auth-error" role="alert"></p>'
      '$permissionNote'
      '$switchNote'
      '</div>'
      '</div>',
    );
    final button = outputElement.querySelector('#sign-in-btn');
    if (button == null) return;
    button.addEventListener(
      'click',
      ((web.Event _) {
        unawaited(_startGitHubSignIn(button as web.HTMLButtonElement));
      }).toJS,
    );
  }

  void _renderTrialExpired() {
    _renderCentered(
      '<div class="sign-in-card"><span class="auth-kicker"><i></i>Trial complete</span><h1>Your SapphireAI trial has ended</h1><p>Your GitHub data remains in GitHub. Team access is not enabled for this account.</p><a class="button-link" href="/">Return to workspace</a></div>',
    );
  }

  Future<void> _startGitHubSignIn(web.HTMLButtonElement button) async {
    button.disabled = true;
    button.textContent = 'Connecting to GitHub...';
    try {
      await signInWithGitHub();
    } catch (error) {
      button.disabled = false;
      button.textContent = 'Continue with GitHub';
      outputElement.querySelector('#auth-error')?.textContent =
          'Could not start GitHub sign-in. Please try again.';
      web.console.error('SapphireAI sign-in failed: $error'.toJS);
    }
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
    _ensureSelectionListenerAttached();
    final splitFilter = _activeSplitGroupFilePaths;
    final visibleSections = _sections
        .where(
          (section) => matchesAgentContextFilter(
            _agentContextBySectionId[section.id],
            _agentContextFilter,
          ),
        )
        .where(
          (section) =>
              splitFilter == null || splitFilter.contains(section.filePath),
        )
        .toList();
    final allFilePaths = _filePathsFor(_sections);
    final visibleFilePaths = _filePathsFor(visibleSections);
    if (visibleFilePaths.isNotEmpty &&
        !visibleFilePaths.contains(allFilePaths[_activeFileIndex])) {
      _activeFileIndex = allFilePaths.indexOf(visibleFilePaths.first);
    }

    final resolvedCount = _sections.where((s) => s.status != null).length;
    final progressPercent = _sections.isEmpty
        ? 0
        : (resolvedCount / _sections.length * 100).round();

    final buffer = StringBuffer();
    final drawerClass = _openAgentContextSectionId == null
        ? ''
        : ' app-shell-with-drawer';
    buffer.writeln('<div class="app-shell$drawerClass">');

    buffer.writeln('<aside class="sidebar">');
    final previewBadge = persistReviewState
        ? ''
        : '<span class="preview-mode-badge">Preview</span>';
    buffer.writeln('<div class="sidebar-brand">');
    buffer.writeln(sapphireMarkHtml);
    buffer.writeln(sapphireBrandLockupHtml);
    buffer.writeln(previewBadge);
    buffer.writeln('</div>');
    buffer.writeln(_queueLink);
    buffer.writeln('<div class="sidebar-pr">');
    buffer.writeln('<span class="pr-overline">Pull request</span>');
    buffer.writeln('<div class="pr-identity">');
    buffer.writeln('<div class="pr-repo">${_escapeHtml('$owner/$repo')}</div>');
    buffer.writeln('<div class="pr-number">#$prNumber</div>');
    buffer.writeln('</div>');
    buffer.writeln(
      '<div class="pr-progress-bar"><div class="pr-progress-fill" style="width: $progressPercent%"></div></div>',
    );
    buffer.writeln(
      '<div class="pr-progress-text">${_progressBadge(_sections)}</div>',
    );
    buffer.writeln('</div>');
    if (_agentContextBySectionId.isNotEmpty) {
      buffer.writeln(_renderAgentContextSummary());
    }
    buffer.writeln(_renderFileNav(visibleFilePaths, allFilePaths));
    if (persistReviewState && supabase.auth.currentUser != null) {
      buffer.writeln(_renderReviewerAccount());
    }
    buffer.writeln('</aside>');

    buffer.writeln('<main class="main-content review-main-content">');
    buffer.writeln('<div class="review-layout">');
    buffer.writeln('<div class="review-workspace">');
    buffer.writeln(_renderReviewToolbar());
    buffer.writeln(
      '<section id="review-panel-files" class="review-tab-panel review-files-panel" '
      'data-review-panel="files" ${_workspaceTab == ReviewWorkspaceTab.files ? '' : 'hidden'}>',
    );
    buffer.writeln(_renderContextFilters());
    buffer.writeln(_renderSplitGroupBanner());
    buffer.writeln(_renderNarrateEntryButton());
    buffer.writeln(_renderSplitEntryButton());

    // Group files by folder (everything before the last "/") so related
    // files sit together and can be collapsed as one unit — the point is
    // to let you skip past a whole folder you don't need right now instead
    // of scrolling past every file in it one at a time.
    final filesByFolder = <String, List<String>>{};
    for (final filePath in visibleFilePaths) {
      filesByFolder.putIfAbsent(_folderOf(filePath), () => []).add(filePath);
    }

    if (visibleSections.isEmpty) {
      buffer.writeln(
        '<div class="empty-filter-state">'
        '<div class="empty-filter-mark"></div>'
        '<h2>No matching changes</h2>'
        '<p>Try another filter to continue reviewing this PR.</p>'
        '<button class="clear-filter-btn" data-filter="all" data-kind-filter="all">Show all changes</button>'
        '</div>',
      );
    }

    for (final folder in filesByFolder.keys) {
      final folderFilePaths = filesByFolder[folder]!;
      final folderSections = visibleSections
          .where((s) => folderFilePaths.contains(s.filePath))
          .toList();
      final collapsed = _collapsedGroups.contains(folder);

      buffer.writeln('<div class="folder-group">');
      buffer.writeln(
        '<button class="folder-group-header" data-group="${_escapeHtml(folder)}">'
        '<span class="folder-group-chevron">${collapsed ? '▸' : '▾'}</span>'
        '<span class="folder-group-path">${_escapeHtml(folder)}</span>'
        '${_progressBadge(folderSections)}'
        '</button>',
      );
      buffer.writeln(
        '<div class="folder-group-body${collapsed ? ' folder-group-body-collapsed' : ''}">',
      );

      for (final filePath in folderFilePaths) {
        final i = allFilePaths.indexOf(filePath);
        final fileSections = visibleSections
            .where((s) => s.filePath == filePath)
            .toList();
        final allFileSections = _sections
            .where((s) => s.filePath == filePath)
            .toList();

        buffer.writeln('<section class="file-block" id="${_fileAnchorId(i)}">');
        buffer.writeln(
          '<div class="file-block-header">${_escapeHtml(filePath)} '
          '${_progressBadge(allFileSections)}</div>',
        );
        for (final section in fileSections) {
          buffer.write(_renderSection(section));
        }
        buffer.write(_renderOpenSelectionPanelsForFile(filePath));
        buffer.writeln('</section>');
      }

      buffer.writeln('</div>'); // folder-group-body
      buffer.writeln('</div>'); // folder-group
    }
    buffer.writeln('</section>'); // review-panel-files
    buffer.writeln(_renderChangeMapPanel());
    buffer.writeln(
      '<section id="review-panel-split" class="review-tab-panel" '
      'data-review-panel="split" ${_workspaceTab == ReviewWorkspaceTab.split ? '' : 'hidden'}>'
      '${_renderSplitPanel()}</section>',
    );
    buffer.writeln(
      '<section id="review-panel-narrate" class="review-tab-panel" '
      'data-review-panel="narrate" ${_workspaceTab == ReviewWorkspaceTab.narrate ? '' : 'hidden'}>'
      '${_renderNarratePanel()}</section>',
    );
    buffer.writeln(
      '<section id="review-panel-discussion" class="review-tab-panel" '
      'data-review-panel="discussion" ${_workspaceTab == ReviewWorkspaceTab.discussion ? '' : 'hidden'}>'
      '${_renderDiscussionContent()}</section>',
    );
    buffer.writeln(
      '<section id="review-panel-validation" class="review-tab-panel" '
      'data-review-panel="validation" ${_workspaceTab == ReviewWorkspaceTab.validation ? '' : 'hidden'}>'
      '${_renderValidationContent()}</section>',
    );
    buffer.writeln('</div>'); // review-workspace
    buffer.writeln(_renderPullRequestControl());
    buffer.writeln('</div>'); // review-layout
    buffer.writeln('</main>');

    if (_openAgentContextSectionId != null) {
      final context = _agentContextBySectionId[_openAgentContextSectionId!];
      if (context != null) {
        final section = _sections.firstWhere(
          (item) => item.id == _openAgentContextSectionId,
        );
        buffer.writeln(_renderAgentContextDrawer(section, context));
        buffer.writeln(
          '<div class="drawer-backdrop" aria-hidden="true"></div>',
        );
      }
    }

    buffer.writeln('</div>');

    _setHtml(outputElement, buffer.toString());
    _attachButtonListeners();
    _attachGroupToggleListeners();
    _attachAgentContextListeners();
    _attachExplainListeners();
    _attachCommentListeners();
    _attachNoteListeners();
    _attachDryRunListeners();
    _attachSplitListeners();
    _attachNarrateListeners();
    _attachFilterListeners();
    _attachWorkspaceTabListeners();
    _attachReviewerAccountListeners();
    _attachPullRequestControlListeners();
    _attachFileTrackingListeners();
  }

  String _renderPullRequestControl() =>
      '<aside id="pull-request-control" class="pull-request-control" '
      'aria-label="GitHub merge center">${_renderPullRequestControlContents()}</aside>';

  String _renderPullRequestControlContents() {
    final buffer = StringBuffer();
    buffer.writeln('<div class="merge-center-header">');
    buffer.writeln(
      '<div class="merge-center-title"><span class="github-connection-mark"></span>'
      '<div><h2>Pull request</h2><span>Live GitHub status</span></div></div>',
    );
    buffer.writeln(
      '<button id="refresh-pr-control" class="icon-button" type="button" '
      'title="Refresh GitHub status" aria-label="Refresh GitHub status" '
      '${_pullRequestControlLoading ? 'disabled' : ''}>&#8635;</button>',
    );
    buffer.writeln('</div>');

    if (supabase.auth.currentSession == null) {
      buffer.writeln(
        '<div class="merge-center-empty"><strong>Connect your review</strong>'
        '<p>Keep checks, approvals, and merge readiness in sync with GitHub.</p>'
        '<button id="connect-pr-control" class="control-primary" type="button">Continue with GitHub</button></div>',
      );
      return buffer.toString();
    }

    final snapshot = _pullRequestSnapshot;
    if (snapshot == null) {
      if (_pullRequestControlLoading) {
        buffer.writeln(
          '<div class="control-loading" aria-live="polite">'
          '<span class="spinner-small"></span><span>Syncing live gates</span></div>'
          '<div class="control-skeleton"></div><div class="control-skeleton control-skeleton-short"></div>',
        );
      } else {
        buffer.writeln(
          '<div class="merge-center-empty"><strong>Status unavailable</strong>'
          '<p>${_escapeHtml(_pullRequestControlError ?? 'GitHub status could not be loaded.')}</p>'
          '<button id="${_pullRequestReconnectRequired ? 'connect-pr-control' : 'refresh-pr-control-empty'}" '
          'class="control-secondary" type="button">'
          '${_pullRequestReconnectRequired ? 'Reconnect GitHub' : 'Try again'}</button></div>',
        );
      }
      return buffer.toString();
    }

    final pull = snapshot.pullRequest;
    final ready = snapshot.viewer.canMerge;
    final readinessLabel = pull.merged
        ? 'Merged'
        : pull.state != 'open'
        ? 'Closed'
        : ready
        ? 'Ready to merge'
        : !snapshot.viewer.writeScopeGranted
        ? 'GitHub access needed'
        : pull.mergeable == null
        ? 'Calculating'
        : 'Needs attention';
    final readinessClass = pull.merged
        ? 'ready'
        : ready
        ? 'ready'
        : !snapshot.viewer.writeScopeGranted
        ? 'attention'
        : pull.mergeable == null
        ? 'pending'
        : 'blocked';

    buffer.writeln('<section class="control-section control-summary">');
    buffer.writeln(
      '<a class="control-pr-title" href="${_escapeHtml(pull.url)}" target="_blank" rel="noopener">'
      '<span>#${pull.number}</span><strong>${_escapeHtml(pull.title)}</strong>'
      '<i aria-hidden="true">&#8599;</i></a>',
    );
    buffer.writeln(
      '<div class="control-branches"><code>${_escapeHtml(pull.baseRef)}</code>'
      '<span>&larr;</span><code>${_escapeHtml(pull.headRef)}</code></div>',
    );
    buffer.writeln(
      '<div class="merge-readiness $readinessClass"><i></i><strong>$readinessLabel</strong>'
      '<span>${!snapshot.viewer.writeScopeGranted ? 'Reconnect to continue' : '${_escapeHtml(snapshot.viewer.permission)} access'}</span></div>',
    );
    final visibleBlockers = snapshot.blockedReasons
        .where((reason) => !reason.toLowerCase().contains('reconnect github'))
        .toList();
    if (visibleBlockers.isNotEmpty && !pull.merged) {
      buffer.writeln('<ul class="merge-blockers">');
      for (final reason in visibleBlockers) {
        buffer.writeln('<li>${_escapeHtml(reason)}</li>');
      }
      buffer.writeln('</ul>');
    }
    buffer.writeln('</section>');

    final requirements = snapshot.reviewRequirements;
    final approvalTarget = requirements.requiredApprovals == null
        ? '${requirements.approvalCount} approved'
        : '${requirements.approvalCount}/${requirements.requiredApprovals} approved';
    final successfulChecks = snapshot.gates
        .where((gate) => gate.state == GitHubGateState.success)
        .length;

    buffer.writeln('<section class="control-section control-overview">');
    buffer.writeln(
      '<div class="control-section-heading"><h3>Review status</h3>'
      '<span>Live</span></div><div class="control-status-group">',
    );
    buffer.writeln(
      '<div class="control-status-row"><i class="control-status-icon checks">&#10003;</i>'
      '<span><strong>Checks</strong><em>${snapshot.gates.isEmpty ? 'None reported yet' : '$successfulChecks of ${snapshot.gates.length} passing'}</em></span>'
      '<b>${snapshot.gates.isEmpty ? '&mdash;' : snapshot.gates.length}</b></div>',
    );
    if (snapshot.gates.isNotEmpty) {
      buffer.writeln('<div class="gate-list control-detail-list">');
      for (final gate in snapshot.gates) {
        final state = gate.state.name;
        final required = gate.required == true
            ? '<small>Required</small>'
            : gate.required == false
            ? '<small>Optional</small>'
            : '';
        final content =
            '<i class="gate-icon gate-$state"></i>'
            '<span><strong>${_escapeHtml(gate.name)}</strong>'
            '${gate.description == null ? '' : '<em>${_escapeHtml(gate.description!)}</em>'}</span>$required';
        if (gate.detailsUrl == null) {
          buffer.writeln('<div class="gate-item">$content</div>');
        } else {
          buffer.writeln(
            '<a class="gate-item" href="${_escapeHtml(gate.detailsUrl!)}" '
            'target="_blank" rel="noopener">$content</a>',
          );
        }
      }
      buffer.writeln('</div>');
    }
    if (!snapshot.gateRequirementsKnown) {
      buffer.writeln(
        '<p class="control-context-note" title="Required-check rules are not exposed to this installation.">Showing checks visible to SapphireAI</p>',
      );
    }
    buffer.writeln(
      '<div class="control-status-row"><i class="control-status-icon reviews">&#9679;</i>'
      '<span><strong>Reviews</strong><em>${snapshot.reviews.isEmpty && snapshot.requestedReviewers.isEmpty ? 'No activity yet' : approvalTarget}</em></span>'
      '<b>${requirements.approvalCount}</b></div>',
    );
    final reviewedLogins = snapshot.reviews
        .map((review) => review.login.toLowerCase())
        .toSet();
    if (snapshot.reviews.isNotEmpty || snapshot.requestedReviewers.isNotEmpty) {
      buffer.writeln('<div class="control-detail-list review-detail-list">');
    }
    for (final review in snapshot.reviews) {
      buffer.writeln(
        '<div class="review-state-row">${_reviewerAvatar(review.login, review.avatarUrl)}'
        '<span><strong>${_escapeHtml(review.login)}</strong><em>${_reviewStateLabel(review.state)}</em></span>'
        '<i class="review-state-${_escapeHtml(review.state)}"></i></div>',
      );
    }
    for (final reviewer in snapshot.requestedReviewers) {
      if (reviewedLogins.contains(reviewer.login.toLowerCase())) continue;
      buffer.writeln(
        '<div class="review-state-row">${_reviewerAvatar(reviewer.login, reviewer.avatarUrl)}'
        '<span><strong>${_escapeHtml(reviewer.login)}</strong><em>Review requested</em></span>'
        '<i class="review-state-pending"></i></div>',
      );
    }
    if (snapshot.reviews.isNotEmpty || snapshot.requestedReviewers.isNotEmpty) {
      buffer.writeln('</div>');
    }
    buffer.writeln(
      '<div class="control-status-row"><i class="control-status-icon stack">&#8627;</i>'
      '<span><strong>Stack</strong><em>${snapshot.stack.length <= 1 ? 'Standalone pull request' : '${snapshot.stack.length} linked pull requests'}</em></span>'
      '<b>${snapshot.stack.length <= 1 ? '1' : snapshot.stack.length}</b></div>',
    );
    if (snapshot.stack.length > 1) {
      buffer.writeln('<div class="stack-list control-detail-list">');
      for (final item in snapshot.stack) {
        final current = item.relation == 'current';
        final route = _stackPullRequestRoute(item.number);
        buffer.writeln(
          '<a class="stack-item${current ? ' stack-item-current' : ''}" '
          'href="${_escapeHtml(route.toString())}"><i></i><span>'
          '<small>${_stackRelationLabel(item.relation)}</small>'
          '<strong>#${item.number} ${_escapeHtml(item.title)}</strong>'
          '<em>${_escapeHtml(item.baseRef)} &larr; ${_escapeHtml(item.headRef)}</em>'
          '</span></a>',
        );
      }
      buffer.writeln('</div>');
      if (snapshot.stack.any((item) => item.relation == 'downstack')) {
        buffer.writeln(
          '<p class="control-footnote">Stacks merge bottom-up to preserve branch ancestry.</p>',
        );
      }
    }
    buffer.writeln('</div>');
    buffer.writeln('</section>');

    if (_pullRequestActionNotice != null) {
      buffer.writeln(
        '<p class="control-notice" role="status">${_escapeHtml(_pullRequestActionNotice!)}</p>',
      );
    }
    if (_pullRequestActionError != null) {
      buffer.writeln(
        '<p class="control-error" role="alert">${_escapeHtml(_pullRequestActionError!)}</p>',
      );
    }

    buffer.writeln('<section class="control-section control-actions">');
    buffer.writeln(
      '<div class="control-section-heading"><h3>Actions</h3></div>',
    );
    if (!snapshot.viewer.writeScopeGranted) {
      buffer.writeln(
        '<div class="control-access-copy"><span aria-hidden="true">GH</span>'
        '<p><strong>Reconnect to review as @${_escapeHtml(snapshot.viewer.login)}</strong>'
        '<em>Your review progress is saved. GitHub needs renewed permission only to submit actions.</em></p></div>'
        '<button id="connect-pr-control" class="control-primary control-full" type="button">Continue with GitHub</button>',
      );
    } else if (pull.merged || pull.state != 'open') {
      final nextPullRequest = _nextStackPullRequestAfterMerge;
      if (pull.merged && nextPullRequest != null) {
        final nextRoute = _stackPullRequestRoute(nextPullRequest.number);
        buffer.writeln(
          '<div class="stack-continue"><span class="stack-continue-mark" aria-hidden="true">&#10003;</span>'
          '<p><strong>#${pull.number} merged</strong><em>The next layer is ready for review.</em></p>'
          '<a href="${_escapeHtml(nextRoute.toString())}">Open #${nextPullRequest.number}</a></div>',
        );
      }
      buffer.writeln(
        '<a class="control-secondary control-link" href="${_escapeHtml(pull.url)}" target="_blank" rel="noopener">Open on GitHub</a>',
      );
    } else {
      final pending = _pullRequestAction != null;
      final downstackPullRequest = snapshot.nextDownstackPullRequest;
      final upstackPullRequest = snapshot.nextUpstackPullRequest;
      final isAuthor =
          snapshot.viewer.login.toLowerCase() == pull.authorLogin.toLowerCase();
      final viewerReview = snapshot.viewerReview;
      final viewerApproved = viewerReview?.state == 'approved';
      final viewerRequestedChanges = viewerReview?.state == 'changes_requested';
      final viewerReviewRequested = snapshot.viewerReviewRequested;
      final viewerDecisionCurrent =
          !viewerReviewRequested && (viewerApproved || viewerRequestedChanges);
      final reviewHeading = isAuthor
          ? 'Author'
          : viewerReviewRequested
          ? 'Review requested'
          : viewerApproved
          ? 'Approved on GitHub'
          : viewerRequestedChanges
          ? 'Changes requested on GitHub'
          : 'Submit to GitHub';

      if (snapshot.viewer.canRequestReview) {
        buffer.writeln(_renderReviewerRequestControl(snapshot, pending));
      }

      buffer.writeln('<div class="control-action-block">');
      buffer.writeln(
        '<div class="control-action-heading"><span>Your review</span>'
        '<small>$reviewHeading</small></div>',
      );
      if (viewerDecisionCurrent) {
        final stateClass = viewerApproved ? 'approved' : 'changes';
        final stateTitle = viewerApproved
            ? 'You approved this pull request'
            : 'You requested changes';
        final stateDetail = viewerApproved
            ? 'Your approval is recorded on the current GitHub review.'
            : 'Your latest GitHub review is blocking merge until the decision changes.';
        buffer.writeln(
          '<div class="control-current-review $stateClass"><i aria-hidden="true">${viewerApproved ? '&#10003;' : '!'}</i>'
          '<span><strong>$stateTitle</strong><em>$stateDetail</em></span></div>',
        );
      }
      buffer.writeln(
        '<div class="review-action-row${viewerDecisionCurrent ? ' review-action-row-single' : ''}">',
      );
      if (!viewerApproved || viewerReviewRequested) {
        buffer.writeln(
          '<button id="approve-pr" class="control-approve" type="button" '
          '${pending || !snapshot.viewer.canReview ? 'disabled' : ''}>'
          '${viewerRequestedChanges
              ? 'Approve instead'
              : viewerReviewRequested
              ? 'Approve new changes'
              : 'Approve'}</button>',
        );
      }
      if (!viewerRequestedChanges || viewerReviewRequested) {
        buffer.writeln(
          '<button id="open-change-request" class="control-secondary" type="button" '
          '${pending || !snapshot.viewer.canReview ? 'disabled' : ''}>'
          '${viewerApproved && !viewerReviewRequested ? 'Change to request changes' : 'Request changes'}</button>',
        );
      }
      buffer.writeln('</div>');
      if (!snapshot.viewer.canReview && isAuthor) {
        buffer.writeln(
          '<p class="control-action-hint">Authors cannot review their own pull request.</p>',
        );
        if (!snapshot.viewer.canRequestReview) {
          buffer.writeln(
            '<p class="control-action-hint">GitHub requires repository write access to request another reviewer.</p>',
          );
        }
      }
      if (_showChangeRequestForm) {
        buffer.writeln(
          '<div class="action-confirmation"><label for="change-request-message">What must change?</label>'
          '<textarea id="change-request-message" maxlength="5000" rows="4" '
          'placeholder="Give the author a specific, actionable change."></textarea>'
          '<div><button id="cancel-change-request" class="control-tertiary" type="button">Cancel</button>'
          '<button id="submit-change-request" class="control-danger" type="button" ${pending ? 'disabled' : ''}>'
          '${_pullRequestAction == 'request_changes' ? 'Sending...' : 'Send to GitHub'}</button></div></div>',
        );
      }
      buffer.writeln('</div>');

      if (pull.mergeableState == 'behind' && snapshot.viewer.canUpdateBranch) {
        buffer.writeln(
          '<button id="update-pr-branch" class="control-secondary control-full" type="button" ${pending ? 'disabled' : ''}>'
          '${_pullRequestAction == 'update_branch' ? 'Updating branch...' : 'Update with ${_escapeHtml(pull.baseRef)}'}</button>',
        );
      }
      if (snapshot.repository.mergeMethods.isNotEmpty) {
        final selectedMethod =
            _selectedMergeMethod ?? snapshot.repository.mergeMethods.first;
        buffer.writeln(
          '<div class="control-action-block control-merge-block">',
        );
        buffer.writeln(
          '<div class="control-action-heading"><span>Merge</span>'
          '<small>${snapshot.stack.length > 1 ? '${snapshot.stack.length} PR stack' : 'When gates pass'}</small></div>',
        );
        buffer.writeln(
          '<fieldset class="merge-method-picker"><legend>Merge method</legend>',
        );
        for (final method in snapshot.repository.mergeMethods) {
          buffer.writeln(
            '<label><input class="merge-method-input" type="radio" name="merge-method" '
            'value="${_escapeHtml(method)}" ${method == selectedMethod ? 'checked' : ''} '
            '${pending ? 'disabled' : ''}><span>${_escapeHtml(_mergeMethodShortLabel(method))}</span></label>',
          );
        }
        buffer.writeln('</fieldset>');

        if (downstackPullRequest != null) {
          final downstackRoute = _stackPullRequestRoute(
            downstackPullRequest.number,
          );
          buffer.writeln(
            '<div class="stack-merge-guide"><span class="stack-guide-line" aria-hidden="true"></span>'
            '<p><strong>Start with #${downstackPullRequest.number}</strong>'
            '<em>Merge the lowest open layer before this pull request.</em></p>'
            '<a href="${_escapeHtml(downstackRoute.toString())}">Review next <span aria-hidden="true">&#8594;</span></a></div>',
          );
        } else {
          final mergeLabel =
              '${_mergeMethodLabel(selectedMethod)} #${pull.number}';
          buffer.writeln(
            '<button id="open-merge-confirmation" class="control-merge control-full control-merge-submit" type="button" '
            '${pending || !snapshot.viewer.canMerge ? 'disabled' : ''}>${_escapeHtml(mergeLabel)}</button>',
          );
          if (!snapshot.viewer.canMerge) {
            buffer.writeln(
              '<p class="control-action-hint control-merge-hint">Clear the blockers above to enable merge.</p>',
            );
          } else if (upstackPullRequest != null) {
            buffer.writeln(
              '<p class="control-action-hint control-merge-hint">After this lands, continue with #${upstackPullRequest.number}.</p>',
            );
          }
        }
        if (_showMergeConfirmation) {
          buffer.writeln(
            '<div class="action-confirmation merge-confirmation"><strong>Merge #${pull.number} now?</strong>'
            '<p>This will ${_escapeHtml(_mergeMethodLabel(selectedMethod).toLowerCase())} '
            '<code>${_escapeHtml(pull.headSha.substring(0, 7))}</code> into <code>${_escapeHtml(pull.baseRef)}</code>.</p>'
            '<div><button id="cancel-merge" class="control-tertiary" type="button">Cancel</button>'
            '<button id="confirm-merge" class="control-merge" type="button" ${pending ? 'disabled' : ''}>'
            '${_pullRequestAction == 'merge' ? 'Merging...' : 'Confirm merge'}</button></div></div>',
          );
        }
        buffer.writeln('</div>');
      }
    }
    buffer.writeln('</section>');
    buffer.writeln(
      '<div class="control-sync-time">Synced ${_relativeTime(snapshot.fetchedAt)}</div>',
    );
    return buffer.toString();
  }

  String _reviewerAvatar(String login, String? avatarUrl) {
    final uri = avatarUrl == null ? null : Uri.tryParse(avatarUrl);
    if (uri != null && uri.scheme == 'https') {
      return '<img class="control-avatar" src="${_escapeHtml(avatarUrl!)}" alt="">';
    }
    final initial = login.isEmpty ? '?' : login.substring(0, 1).toUpperCase();
    return '<span class="control-avatar control-avatar-fallback">${_escapeHtml(initial)}</span>';
  }

  String _renderReviewerRequestControl(
    GitHubPullRequestSnapshot snapshot,
    bool pending,
  ) {
    final requested = snapshot.requestedReviewers
        .map((reviewer) => reviewer.login.toLowerCase())
        .toSet();
    final selectedCount = _selectedReviewerLogins.length;
    final buffer = StringBuffer()
      ..writeln('<div class="control-action-block reviewer-request-block">')
      ..writeln(
        '<div class="control-action-heading"><span>Reviewers</span>'
        '<small>${requested.isEmpty ? 'No pending requests' : '${requested.length} pending'}</small></div>',
      );

    buffer.writeln(
      '<div id="reviewer-request-summary" class="reviewer-request-summary" ${_showReviewerPicker ? 'hidden' : ''}>'
      '<p><strong>${requested.isEmpty ? 'Bring in another reviewer' : 'Add another reviewer'}</strong>'
      '<em>Choose people with access to this repository.</em></p>'
      '<button id="open-reviewer-picker" class="control-secondary" type="button" '
      'aria-expanded="${_showReviewerPicker ? 'true' : 'false'}" ${pending ? 'disabled' : ''}>Choose reviewers</button></div>',
    );
    buffer.writeln(
      '<div id="reviewer-picker" class="reviewer-picker" ${_showReviewerPicker ? '' : 'hidden'}>'
      '<label class="reviewer-search" for="reviewer-search-input">'
      '<span>Find a repo member</span><input id="reviewer-search-input" type="search" '
      'autocomplete="off" placeholder="Search by GitHub username"></label>',
    );
    if (snapshot.assignableReviewers.isEmpty) {
      buffer.writeln(
        '<p class="reviewer-picker-empty">No other eligible repository members were found.</p>',
      );
    } else {
      buffer.writeln(
        '<div class="reviewer-options" role="group" aria-label="Eligible reviewers">',
      );
      for (final reviewer in snapshot.assignableReviewers) {
        final normalized = reviewer.login.toLowerCase();
        final isRequested = requested.contains(normalized);
        final review = snapshot.reviewBy(reviewer.login);
        final detail = isRequested
            ? 'Review already requested'
            : review == null
            ? 'Repository member'
            : '${_reviewStateLabel(review.state)} previously';
        final isSelected = _selectedReviewerLogins.contains(normalized);
        buffer.writeln(
          '<label class="reviewer-option${isRequested ? ' reviewer-option-pending' : ''}" '
          'data-reviewer-search="${_escapeHtml(normalized)}">'
          '<input class="reviewer-candidate-input" type="checkbox" value="${_escapeHtml(reviewer.login)}" '
          '${isRequested || isSelected ? 'checked' : ''} ${isRequested || pending ? 'disabled' : ''}>'
          '${_reviewerAvatar(reviewer.login, reviewer.avatarUrl)}'
          '<span><strong>${_escapeHtml(reviewer.login)}</strong><em>${_escapeHtml(detail)}</em></span>'
          '<i aria-hidden="true">&#10003;</i></label>',
        );
      }
      buffer.writeln('</div>');
      buffer.writeln(
        '<p id="reviewer-search-empty" class="reviewer-picker-empty" hidden>No matching repository members.</p>',
      );
    }
    buffer.writeln(
      '<div class="reviewer-picker-footer"><span id="reviewer-selection-count">$selectedCount selected</span>'
      '<div><button id="cancel-reviewer-picker" class="control-tertiary" type="button">Cancel</button>'
      '<button id="submit-reviewer-request" class="control-primary" type="button" '
      '${pending || selectedCount == 0 ? 'disabled' : ''}>'
      '${_pullRequestAction == 'request_reviewers'
          ? 'Requesting...'
          : selectedCount == 0
          ? 'Request reviews'
          : 'Request $selectedCount ${selectedCount == 1 ? 'review' : 'reviews'}'}</button></div></div></div>',
    );
    buffer.writeln('</div>');
    return buffer.toString();
  }

  String _reviewStateLabel(String state) => switch (state) {
    'approved' => 'Approved',
    'changes_requested' => 'Changes requested',
    'dismissed' => 'Dismissed',
    _ => 'Commented',
  };

  String _stackRelationLabel(String relation) => switch (relation) {
    'downstack' => 'Merges first',
    'upstack' => 'Depends on this',
    _ => 'Current pull request',
  };

  String _mergeMethodLabel(String method) => switch (method) {
    'squash' => 'Squash and merge',
    'rebase' => 'Rebase and merge',
    _ => 'Create merge commit',
  };

  String _mergeMethodShortLabel(String method) => switch (method) {
    'squash' => 'Squash',
    'rebase' => 'Rebase',
    _ => 'Merge commit',
  };

  Uri _stackPullRequestRoute(int number) => reviewRoute(
    current: Uri.base,
    owner: owner,
    repo: repo,
    prNumber: number,
    previewMode: !persistReviewState,
    returnScope: Uri.base.queryParameters['return_scope'],
    returnOwner: Uri.base.queryParameters['return_owner'],
  );

  String _relativeTime(DateTime time) {
    final age = DateTime.now().toUtc().difference(time.toUtc());
    if (age.inSeconds < 30) return 'just now';
    if (age.inMinutes < 60) return '${age.inMinutes}m ago';
    return '${age.inHours}h ago';
  }

  Future<void> _loadPullRequestControl({bool forceRefresh = false}) async {
    _pullRequestControlLoading = true;
    _pullRequestControlError = null;
    _pullRequestReconnectRequired = false;
    _refreshPullRequestControlSurface();
    try {
      final snapshot = await _pullRequestControlClient.fetch(
        owner: owner,
        repo: repo,
        number: prNumber,
        forceRefresh: forceRefresh,
      );
      _pullRequestSnapshot = snapshot;
      if (_selectedMergeMethod == null ||
          !snapshot.repository.mergeMethods.contains(_selectedMergeMethod)) {
        _selectedMergeMethod = snapshot.repository.mergeMethods.firstOrNull;
      }
    } on GitHubPullRequestControlException catch (error) {
      _pullRequestControlError = error.message;
      _pullRequestReconnectRequired = error.reconnectRequired;
    } catch (error) {
      _pullRequestControlError = 'Live GitHub status could not be read.';
      web.console.error('Pull request controls failed: $error'.toJS);
    } finally {
      _pullRequestControlLoading = false;
      _refreshPullRequestControlSurface();
      _refreshReviewIntelligenceSurfaces();
    }
  }

  /// Loads every comment thread on this PR at once -- general and inline
  /// alike -- since both render from the same `_commentThreads` list (see
  /// [_renderCommentsSection] and [_renderInlineCommentsForLine]). Called
  /// again after any post/reply/resolve action instead of trying to patch
  /// the in-memory list by hand, so it always ends up matching GitHub
  /// exactly rather than drifting from a locally-guessed shape.
  Future<void> _loadCommentThreads() async {
    _commentThreadsLoading = true;
    _commentThreadsError = null;
    _render();
    try {
      _commentThreads = await _pullRequestCommentsClient.list(
        owner: owner,
        repo: repo,
        number: prNumber,
      );
    } on PullRequestCommentsException catch (error) {
      _commentThreadsError = error.message;
    } catch (error) {
      _commentThreadsError = 'Comments could not be loaded.';
      web.console.error('Pull request comments failed: $error'.toJS);
    } finally {
      _commentThreadsLoading = false;
      _render();
    }
  }

  /// Posts a brand-new inline comment from the compose box at [key]
  /// (opened via the selection toolbar's Comment button). Needs the PR's
  /// current head commit, so this waits on `_pullRequestSnapshot` the same
  /// way every other write action already does.
  Future<void> _postInlineComment(
    String key, {
    required String filePath,
    required int line,
    required String body,
  }) async {
    final snapshot = _pullRequestSnapshot;
    if (snapshot == null) {
      _commentPostErrorsByKey[key] = 'Reconnect GitHub to post comments.';
      _render();
      return;
    }
    _commentPostingKeys.add(key);
    _commentPostErrorsByKey.remove(key);
    _render();
    try {
      await _pullRequestCommentsClient.createInlineComment(
        owner: owner,
        repo: repo,
        number: prNumber,
        body: body,
        filePath: filePath,
        line: line,
        side: 'RIGHT',
        commitSha: snapshot.pullRequest.headSha,
      );
      _commentComposeOpenKeys.remove(key);
      _commentComposeTargetsByKey.remove(key);
      await _loadCommentThreads();
    } on PullRequestCommentsException catch (error) {
      _commentPostErrorsByKey[key] = error.message;
    } catch (error) {
      _commentPostErrorsByKey[key] = 'Could not post this comment.';
      web.console.error('Post inline comment failed: $error'.toJS);
    } finally {
      _commentPostingKeys.remove(key);
      _render();
    }
  }

  /// Posts a new top-level PR comment from the Discussion tab's compose
  /// box -- not tied to any file, so unlike an inline comment this needs
  /// no commit SHA.
  Future<void> _postGeneralComment(String body) async {
    _generalCommentPosting = true;
    _generalCommentError = null;
    _render();
    try {
      await _pullRequestCommentsClient.createGeneralComment(
        owner: owner,
        repo: repo,
        number: prNumber,
        body: body,
      );
      _generalCommentComposeOpen = false;
      await _loadCommentThreads();
    } on PullRequestCommentsException catch (error) {
      _generalCommentError = error.message;
    } catch (error) {
      _generalCommentError = 'Could not post this comment.';
      web.console.error('Post general comment failed: $error'.toJS);
    } finally {
      _generalCommentPosting = false;
      _render();
    }
  }

  /// Replies into an existing inline thread. [commentId] is that thread's
  /// opening comment's real GitHub id (`replyTargetCommentId`) -- general
  /// PR comments have no reply endpoint on GitHub's side, so this is only
  /// ever called for an inline thread.
  Future<void> _postReply(
    String threadId, {
    required int commentId,
    required String body,
  }) async {
    _replyPostingThreadIds.add(threadId);
    _replyErrorsByThreadId.remove(threadId);
    _render();
    try {
      await _pullRequestCommentsClient.reply(
        owner: owner,
        repo: repo,
        number: prNumber,
        commentId: commentId,
        body: body,
      );
      _openReplyThreadIds.remove(threadId);
      await _loadCommentThreads();
    } on PullRequestCommentsException catch (error) {
      _replyErrorsByThreadId[threadId] = error.message;
    } catch (error) {
      _replyErrorsByThreadId[threadId] = 'Could not post this reply.';
      web.console.error('Post reply failed: $error'.toJS);
    } finally {
      _replyPostingThreadIds.remove(threadId);
      _render();
    }
  }

  /// Resolves or reopens an inline thread on GitHub -- needs that
  /// thread's GraphQL node id (`graphqlThreadId`), not its REST comment
  /// id, since resolution is a GraphQL-only concept (see
  /// `github-pr-comments`'s own comment on this).
  Future<void> _toggleThreadResolved(
    String threadId, {
    required bool currentlyResolved,
  }) async {
    final graphqlThreadId = _threadById(threadId)?.graphqlThreadId;
    if (graphqlThreadId == null) return;
    _resolvingThreadIds.add(threadId);
    _render();
    try {
      if (currentlyResolved) {
        await _pullRequestCommentsClient.unresolveThread(
          owner: owner,
          repo: repo,
          number: prNumber,
          threadId: graphqlThreadId,
        );
      } else {
        await _pullRequestCommentsClient.resolveThread(
          owner: owner,
          repo: repo,
          number: prNumber,
          threadId: graphqlThreadId,
        );
      }
      await _loadCommentThreads();
    } on PullRequestCommentsException catch (error) {
      web.console.error('Toggle thread resolved failed: ${error.message}'.toJS);
    } catch (error) {
      web.console.error('Toggle thread resolved failed: $error'.toJS);
    } finally {
      _resolvingThreadIds.remove(threadId);
      _render();
    }
  }

  void _refreshPullRequestControlSurface() {
    final surface = outputElement.querySelector('#pull-request-control');
    if (surface == null) return;
    _setHtml(surface as web.HTMLElement, _renderPullRequestControlContents());
    _attachPullRequestControlListeners();
  }

  void _attachPullRequestControlListeners() {
    void listen(String selector, void Function() action) {
      final element = outputElement.querySelector(selector);
      element?.addEventListener('click', ((web.Event _) => action()).toJS);
    }

    listen('#refresh-pr-control', () {
      unawaited(_loadPullRequestControl(forceRefresh: true));
    });
    listen('#refresh-pr-control-empty', () {
      unawaited(_loadPullRequestControl(forceRefresh: true));
    });
    listen('#connect-pr-control', () {
      unawaited(signInWithGitHub());
    });
    listen('#approve-pr', () {
      unawaited(_approvePullRequest());
    });
    listen('#open-reviewer-picker', () {
      _showReviewerPicker = true;
      _showChangeRequestForm = false;
      _showMergeConfirmation = false;
      _selectedReviewerLogins.clear();
      final summary = outputElement.querySelector(
        '#reviewer-request-summary',
      ) as web.HTMLElement?;
      final picker =
          outputElement.querySelector('#reviewer-picker') as web.HTMLElement?;
      if (summary != null) summary.hidden = true.toJS;
      if (picker != null) picker.hidden = false.toJS;
      (outputElement.querySelector(
        '#reviewer-search-input',
      ) as web.HTMLInputElement?)?.focus();
    });
    listen('#cancel-reviewer-picker', () {
      _showReviewerPicker = false;
      _selectedReviewerLogins.clear();
      _refreshPullRequestControlSurface();
    });
    listen('#submit-reviewer-request', () {
      unawaited(_requestPullRequestReviewers());
    });
    listen('#open-change-request', () {
      _showChangeRequestForm = true;
      _showMergeConfirmation = false;
      _refreshPullRequestControlSurface();
    });
    listen('#cancel-change-request', () {
      _showChangeRequestForm = false;
      _refreshPullRequestControlSurface();
    });
    listen('#submit-change-request', () {
      final input = outputElement.querySelector(
        '#change-request-message',
      ) as web.HTMLTextAreaElement?;
      unawaited(_requestPullRequestChanges(input?.value ?? ''));
    });
    listen('#update-pr-branch', () {
      unawaited(_updatePullRequestBranch());
    });
    listen('#open-merge-confirmation', () {
      _showMergeConfirmation = true;
      _showChangeRequestForm = false;
      _refreshPullRequestControlSurface();
    });
    listen('#cancel-merge', () {
      _showMergeConfirmation = false;
      _refreshPullRequestControlSurface();
    });
    listen('#confirm-merge', () {
      unawaited(_mergePullRequest());
    });
    final methodInputs = outputElement.querySelectorAll('.merge-method-input');
    for (var index = 0; index < methodInputs.length; index += 1) {
      final input = methodInputs.item(index) as web.HTMLInputElement;
      input.addEventListener(
        'change',
        ((web.Event _) {
          if (!input.checked) return;
          _selectedMergeMethod = input.value;
          _refreshPullRequestControlSurface();
        }).toJS,
      );
    }
    final reviewerInputs = outputElement.querySelectorAll(
      '.reviewer-candidate-input',
    );
    final reviewerSearch = outputElement.querySelector(
      '#reviewer-search-input',
    ) as web.HTMLInputElement?;
    final reviewerOptions = outputElement.querySelectorAll('.reviewer-option');
    final reviewerSearchEmpty = outputElement.querySelector(
      '#reviewer-search-empty',
    ) as web.HTMLElement?;
    void updateReviewerSelection() {
      final submit = outputElement.querySelector(
        '#submit-reviewer-request',
      ) as web.HTMLButtonElement?;
      final count = outputElement.querySelector('#reviewer-selection-count');
      final selectedCount = _selectedReviewerLogins.length;
      if (count != null) count.textContent = '$selectedCount selected';
      if (submit != null) {
        submit.disabled = selectedCount == 0;
        submit.textContent = selectedCount == 0
            ? 'Request reviews'
            : 'Request $selectedCount ${selectedCount == 1 ? 'review' : 'reviews'}';
      }
    }

    for (var index = 0; index < reviewerInputs.length; index += 1) {
      final input = reviewerInputs.item(index) as web.HTMLInputElement;
      input.addEventListener(
        'change',
        ((web.Event _) {
          final login = input.value.toLowerCase();
          if (input.checked && _selectedReviewerLogins.length >= 15) {
            input.checked = false;
            updateReviewerSelection();
            final count = outputElement.querySelector(
              '#reviewer-selection-count',
            );
            if (count != null) count.textContent = '15 selected - maximum';
            return;
          }
          if (input.checked) {
            _selectedReviewerLogins.add(login);
          } else {
            _selectedReviewerLogins.remove(login);
          }
          updateReviewerSelection();
        }).toJS,
      );
    }
    reviewerSearch?.addEventListener(
      'input',
      ((web.Event _) {
        final query = reviewerSearch.value.trim().toLowerCase();
        var matches = 0;
        for (var index = 0; index < reviewerOptions.length; index += 1) {
          final option = reviewerOptions.item(index) as web.HTMLElement;
          final visible = (option.getAttribute('data-reviewer-search') ?? '')
              .contains(query);
          option.hidden = (!visible).toJS;
          if (visible) matches += 1;
        }
        if (reviewerSearchEmpty != null) {
          reviewerSearchEmpty.hidden = (matches != 0).toJS;
        }
      }).toJS,
    );
  }

  Future<void> _approvePullRequest() async {
    final snapshot = _pullRequestSnapshot;
    if (snapshot == null) return;
    await _runPullRequestAction('approve', () {
      return _pullRequestControlClient.approve(
        owner: owner,
        repo: repo,
        number: prNumber,
        expectedHeadSha: snapshot.pullRequest.headSha,
      );
    });
  }

  Future<void> _requestPullRequestChanges(String message) async {
    final snapshot = _pullRequestSnapshot;
    final normalized = message.trim();
    if (snapshot == null) return;
    if (normalized.isEmpty) {
      _pullRequestActionError = 'Add a specific change request before sending.';
      _refreshPullRequestControlSurface();
      return;
    }
    await _runPullRequestAction('request_changes', () {
      return _pullRequestControlClient.requestChanges(
        owner: owner,
        repo: repo,
        number: prNumber,
        expectedHeadSha: snapshot.pullRequest.headSha,
        message: normalized,
      );
    });
  }

  Future<void> _requestPullRequestReviewers() async {
    final snapshot = _pullRequestSnapshot;
    if (snapshot == null || _selectedReviewerLogins.isEmpty) return;
    final logins = snapshot.assignableReviewers
        .where(
          (reviewer) =>
              _selectedReviewerLogins.contains(reviewer.login.toLowerCase()),
        )
        .map((reviewer) => reviewer.login)
        .toList();
    if (logins.isEmpty) return;
    await _runPullRequestAction('request_reviewers', () {
      return _pullRequestControlClient.requestReviewers(
        owner: owner,
        repo: repo,
        number: prNumber,
        expectedHeadSha: snapshot.pullRequest.headSha,
        reviewerLogins: logins,
      );
    });
  }

  Future<void> _updatePullRequestBranch() async {
    final snapshot = _pullRequestSnapshot;
    if (snapshot == null) return;
    await _runPullRequestAction('update_branch', () {
      return _pullRequestControlClient.updateBranch(
        owner: owner,
        repo: repo,
        number: prNumber,
        expectedHeadSha: snapshot.pullRequest.headSha,
      );
    });
  }

  Future<void> _mergePullRequest() async {
    final snapshot = _pullRequestSnapshot;
    final method = _selectedMergeMethod;
    if (snapshot == null || method == null) return;
    _nextStackPullRequestAfterMerge = snapshot.nextUpstackPullRequest;
    final result = await _runPullRequestAction('merge', () {
      return _pullRequestControlClient.merge(
        owner: owner,
        repo: repo,
        number: prNumber,
        expectedHeadSha: snapshot.pullRequest.headSha,
        mergeMethod: method,
      );
    });
    if (result?.merged == true) {
      _showMergeConfirmation = false;
      await _loadPullRequestControl(forceRefresh: true);
    } else {
      _nextStackPullRequestAfterMerge = null;
    }
  }

  Future<GitHubPullRequestActionResult?> _runPullRequestAction(
    String action,
    Future<GitHubPullRequestActionResult> Function() operation,
  ) async {
    if (_pullRequestAction != null) return null;
    _pullRequestAction = action;
    _pullRequestActionError = null;
    _pullRequestActionNotice = null;
    _refreshPullRequestControlSurface();
    try {
      final result = await operation();
      if (result.snapshot != null) _pullRequestSnapshot = result.snapshot;
      _pullRequestActionNotice = result.message;
      if (action == 'request_changes') _showChangeRequestForm = false;
      if (action == 'request_reviewers') {
        _showReviewerPicker = false;
        _selectedReviewerLogins.clear();
      }
      return result;
    } on GitHubPullRequestControlException catch (error) {
      _pullRequestActionError = error.message;
      _pullRequestReconnectRequired = error.reconnectRequired;
      return null;
    } catch (error) {
      _pullRequestActionError = 'GitHub could not complete this action.';
      web.console.error('Pull request action failed: $error'.toJS);
      return null;
    } finally {
      _pullRequestAction = null;
      _refreshPullRequestControlSurface();
    }
  }

  /// Returns unique file paths in their existing review order.
  List<String> _filePathsFor(List<Section> sections) {
    final paths = <String>[];
    for (final section in sections) {
      if (!paths.contains(section.filePath)) paths.add(section.filePath);
    }
    return paths;
  }

  /// Renders the compact provenance summary above the file navigation.
  String _renderAgentContextSummary() {
    final contexts = _agentContextBySectionId.values;
    final humanEdited = contexts
        .where(
          (context) =>
              context.provenance == CodeProvenance.humanEdited ||
              context.provenance == CodeProvenance.mixed,
        )
        .length;
    final disagreements = contexts
        .where((context) => context.disagreementDetected)
        .length;

    return '<div class="agent-summary">'
        '<div class="agent-summary-heading">Agent context</div>'
        '<div class="agent-summary-grid">'
        '<div><strong>${contexts.length}</strong><span>captured</span></div>'
        '<div><strong>$humanEdited</strong><span>human edited</span></div>'
        '<div><strong>$disagreements</strong><span>disagreement</span></div>'
        '</div>'
        '</div>';
  }

  /// Renders the current reviewer separately from the repository identity.
  String _renderReviewerAccount() {
    final user = supabase.auth.currentUser!;
    final identity = _profile == null
        ? ReviewerIdentity.fromMetadata(
            metadata: user.userMetadata,
            email: user.email,
          )
        : ReviewerIdentity.fromProfile(_profile!);
    final avatar = identity.avatarUrl == null
        ? '<span>${_escapeHtml(identity.initials)}</span>'
        : '<img src="${_escapeHtml(identity.avatarUrl!)}" alt="">';
    final error = _accountError == null
        ? ''
        : '<p class="account-error" role="alert">${_escapeHtml(_accountError!)}</p>';

    return '<div class="reviewer-account">'
        '<div class="reviewer-account-row">'
        '<div class="reviewer-avatar">$avatar</div>'
        '<a class="reviewer-copy" href="${_escapeHtml(profileRoute(current: Uri.base).toString())}">'
        '<span>Reviewer</span>'
        '<strong>${_escapeHtml(identity.displayName)}</strong>'
        '<small>${_escapeHtml(_reviewerSupportingText(identity))}</small>'
        '</a>'
        '<button class="sign-out-btn" aria-label="Sign out ${_escapeHtml(identity.displayName)}">Sign out</button>'
        '</div>'
        '$error'
        '</div>';
  }

  String _reviewerSupportingText(ReviewerIdentity identity) {
    final entitlement = _entitlement;
    if (entitlement == null) return identity.supportingText;
    final access = entitlement.isPaid
        ? 'Team plan'
        : '${entitlement.daysRemainingAt(DateTime.now())} days left';
    return '${identity.supportingText} - $access';
  }

  /// Renders the queue heading and filters used to focus agent-backed work.
  String _renderReviewToolbar() {
    final snapshot = _pullRequestSnapshot;
    final title = snapshot?.pullRequest.title ?? 'Pull request #$prNumber';
    final fileCount = _filePathsFor(_sections).length;
    final arcCount = buildReviewChangeArcs(
      _sections,
      _agentContextBySectionId,
    ).length;
    final discussionCount = snapshot == null
        ? 0
        : snapshot.reviews.length + snapshot.requestedReviewers.length;
    final validationCount = snapshot?.gates.length ?? 0;
    final splitCount = _splitResult?.groups.length ?? 0;
    final narrateCount = _narrateResult?.features.length ?? 0;
    final buffer = StringBuffer();
    buffer.writeln(
      '<header id="review-workspace-header" class="review-toolbar review-workspace-header">',
    );
    buffer.writeln('<div class="review-heading review-identity-heading">');
    buffer.writeln(
      '<span class="review-eyebrow">${_escapeHtml('$owner/$repo')} <i></i> #$prNumber</span>',
    );
    buffer.writeln('<h1 id="review-pr-title">${_escapeHtml(title)}</h1>');
    buffer.writeln(
      '<p>$fileCount changed ${fileCount == 1 ? 'file' : 'files'} <i></i> '
      '${_sections.length} review sections <i></i> '
      '${_agentContextBySectionId.length} with agent context</p>',
    );
    buffer.writeln('</div>');
    buffer.writeln(
      '<nav class="review-workspace-tabs" role="tablist" aria-label="Pull request views">',
    );
    for (final tab in ReviewWorkspaceTab.values) {
      // The Split and Walkthrough tabs are only shown once explicitly
      // requested (see `_splitViewRequested`'s doc comment) -- neither
      // ever just appears in the tab bar on its own for every PR.
      if (tab == ReviewWorkspaceTab.split && !_splitViewRequested) continue;
      if (tab == ReviewWorkspaceTab.narrate && !_narrateViewRequested) {
        continue;
      }
      final selected = tab == _workspaceTab;
      final count = switch (tab) {
        ReviewWorkspaceTab.changeMap => arcCount,
        ReviewWorkspaceTab.files => fileCount,
        ReviewWorkspaceTab.split => splitCount,
        ReviewWorkspaceTab.narrate => narrateCount,
        ReviewWorkspaceTab.discussion => discussionCount,
        ReviewWorkspaceTab.validation => validationCount,
      };
      buffer.writeln(
        '<button class="review-workspace-tab${selected ? ' review-workspace-tab-active' : ''}" '
        'type="button" role="tab" data-review-tab="${tab.value}" '
        'aria-selected="$selected" tabindex="${selected ? '0' : '-1'}">'
        '<span>${tab.label}</span><b data-tab-count="${tab.value}">$count</b></button>',
      );
    }
    buffer.writeln('</nav>');
    buffer.writeln('</header>');
    return buffer.toString();
  }

  String _renderContextFilters() {
    if (_agentContextBySectionId.isEmpty) return '';
    final buffer = StringBuffer(
      '<div class="review-files-toolbar"><span>Review focus</span>'
      '<div class="context-filters" role="group" aria-label="Filter review sections">',
    );
    for (final filter in AgentContextFilter.values) {
      final selected = filter == _agentContextFilter;
      buffer.writeln(
        '<button class="context-filter${selected ? ' context-filter-active' : ''}" '
        'data-filter="${filter.value}" aria-pressed="$selected">${filter.label}</button>',
      );
    }
    buffer.writeln('</div></div>');
    return buffer.toString();
  }

  /// The only way the Walkthrough tab becomes visible at all -- a
  /// prominent entry point above the file list, shown only while the
  /// walkthrough hasn't been requested yet. Deliberately placed and
  /// styled as the primary action here (this is the feature meant to
  /// directly cut review time), with Split's own entry point right below
  /// it as a secondary action -- explicit-trigger-only either way, same
  /// rule as everything else in this project.
  String _renderNarrateEntryButton() {
    if (_narrateViewRequested || _pullRequestId == null) return '';
    return '<div class="narrate-entry">'
        '<button class="narrate-entry-btn">Walk me through this PR</button>'
        '</div>';
  }

  /// The only way the Split tab becomes visible at all -- a small,
  /// discoverable entry point in the Files toolbar, shown only while the
  /// Split view hasn't been requested yet. Not shown in preview mode
  /// either, since splitting isn't available there (see
  /// `_renderSplitPanel`). Clicking it is the one "request" that
  /// [_splitViewRequested] gates on.
  String _renderSplitEntryButton() {
    if (_splitViewRequested || _pullRequestId == null) return '';
    return '<div class="split-entry">'
        '<button class="split-entry-btn">Split this PR into smaller pieces</button>'
        '</div>';
  }

  /// A small banner shown atop the Files tab while it's filtered down to
  /// one split group ([_activeSplitGroupFilePaths] non-null) -- names
  /// which group and offers a one-click way back to the full PR. Empty
  /// string (nothing rendered) when there's no active filter.
  String _renderSplitGroupBanner() {
    final title = _activeSplitGroupTitle;
    if (title == null) return '';
    return '<div class="split-group-banner">'
        '<span>Reviewing split group: <strong>${_escapeHtml(title)}</strong></span>'
        '<button class="split-clear-filter-btn">Show the whole PR</button>'
        '</div>';
  }

  String _renderChangeMapPanel() {
    final arcs = buildReviewChangeArcs(_sections, _agentContextBySectionId);
    final resolved = _sections
        .where((section) => section.status != null)
        .length;
    final disagreements = _agentContextBySectionId.values
        .where((context) => context.disagreementDetected)
        .length;
    final filePaths = _filePathsFor(_sections);
    final buffer = StringBuffer(
      '<section id="review-panel-change-map" class="review-tab-panel" '
      'data-review-panel="change-map" ${_workspaceTab == ReviewWorkspaceTab.changeMap ? '' : 'hidden'}>',
    );
    buffer.writeln(
      '<div class="review-panel-heading"><div><span class="review-panel-kicker">Change intelligence</span>'
      '<h2>A review plan shaped around the code</h2>'
      '<p>Related files are grouped into review arcs, with agent evidence and human decisions kept visible.</p></div>'
      '<span class="live-data-pill"><i></i>Derived live</span></div>',
    );
    buffer.writeln(
      '<div class="change-map-metrics">'
      '<div><span>Review arcs</span><strong>${arcs.length}</strong><small>Grouped by code area</small></div>'
      '<div><span>Decisions</span><strong>$resolved/${_sections.length}</strong><small>Section progress</small></div>'
      '<div><span>Agent context</span><strong>${_agentContextBySectionId.length}</strong><small>Captured sections</small></div>'
      '<div><span>Disagreements</span><strong>$disagreements</strong><small>Need human attention</small></div>'
      '</div>',
    );
    buffer.writeln('<div class="change-arc-list">');
    for (var index = 0; index < arcs.length; index++) {
      final arc = arcs[index];
      final complete = arc.pendingCount == 0;
      final attention = arc.disagreementCount > 0;
      final stateClass = attention
          ? ' change-arc-attention'
          : complete
          ? ' change-arc-complete'
          : '';
      final summary =
          arc.outcomeSummary ??
          'Review ${arc.sectionCount} related ${arc.sectionCount == 1 ? 'section' : 'sections'} across ${arc.filePaths.length} ${arc.filePaths.length == 1 ? 'file' : 'files'}.';
      buffer.writeln(
        '<article class="change-arc$stateClass">'
        '<div class="change-arc-index"><span>${index + 1}</span><i></i></div>'
        '<div class="change-arc-body"><div class="change-arc-heading">'
        '<div><small>Arc ${index + 1} of ${arcs.length}</small><h3>${_escapeHtml(arc.title)}</h3></div>'
        '<span>${complete ? 'Reviewed' : '${arc.pendingCount} pending'}</span></div>'
        '<p>${_escapeHtml(summary)}</p>'
        '<div class="change-arc-signals"><span>${arc.agentContextCount} agent-backed</span>'
        '${attention ? '<span class="change-arc-warning">${arc.disagreementCount} disagreement</span>' : ''}'
        '<span>${arc.sectionCount} sections</span></div>'
        '<div class="change-arc-files">',
      );
      for (final path in arc.filePaths) {
        final fileIndex = filePaths.indexOf(path);
        buffer.writeln(
          '<button type="button" data-open-review-file="$fileIndex">'
          '<span>${_escapeHtml(path)}</span><i aria-hidden="true">&rarr;</i></button>',
        );
      }
      buffer.writeln('</div></div></article>');
    }
    buffer.writeln('</div></section>');
    return buffer.toString();
  }

  /// Renders the "Split" tab: a call-to-action if no split has been
  /// computed yet, a loading/error state while one's in flight, or the
  /// proposed groups (title, summary, file list) once there's a result.
  /// Every group carries a "Review this group" button that filters the
  /// Files tab down to just that group (see [_renderSplitGroupBanner]).
  String _renderSplitPanel() {
    final buffer = StringBuffer(
      '<div class="review-panel-heading"><div><span class="review-panel-kicker">Internal only</span>'
      '<h2>Split this PR into smaller pieces</h2>'
      '<p>A proposed grouping for your own review process -- nothing here is ever pushed back to GitHub as real '
      'pull requests.</p></div></div>',
    );

    if (_pullRequestId == null) {
      buffer.writeln(
        '<p class="split-empty">Splitting isn\'t available in preview mode.</p>',
      );
      return buffer.toString();
    }

    if (_splitLoading) {
      buffer.writeln(
        '<div class="explain-loading split-loading"><span class="spinner-small"></span>Splitting this PR…</div>',
      );
      return buffer.toString();
    }

    final error = _splitError;
    if (error != null) {
      buffer.writeln(
        '<p class="explain-error split-error">${_escapeHtml(error)} '
        '<button class="split-retry">Try again</button></p>',
      );
      return buffer.toString();
    }

    final result = _splitResult;
    if (result == null || result.groups.isEmpty) {
      buffer.writeln('<button class="split-run-btn">Split this PR</button>');
      return buffer.toString();
    }

    if (result.overallSummary.isNotEmpty) {
      buffer.writeln(
        '<div class="split-overall-summary"><h3>What this PR does</h3>'
        '<p>${_escapeHtml(result.overallSummary)}</p></div>',
      );
    }

    buffer.writeln(
      '<div class="split-actions"><button class="split-recompute-btn">Recompute</button></div>',
    );
    buffer.writeln(
      '<h3 class="split-group-list-heading">Suggested review order</h3>',
    );
    buffer.writeln('<div class="split-group-list">');
    for (var i = 0; i < result.groups.length; i++) {
      final group = result.groups[i];
      final sectionsInGroup = _sections
          .where((s) => group.filePaths.contains(s.filePath))
          .toList();
      final resolvedInGroup = sectionsInGroup
          .where((s) => s.status != null)
          .length;
      buffer.writeln(
        '<article class="split-group">'
        '<div class="split-group-heading"><span>Review ${i + 1} of ${result.groups.length}</span>'
        '<h3>${_escapeHtml(group.title)}</h3></div>'
        '<p>${_escapeHtml(group.summary)}</p>'
        '<div class="split-group-meta">$resolvedInGroup/${sectionsInGroup.length} sections reviewed '
        '<i></i> ${group.filePaths.length} ${group.filePaths.length == 1 ? 'file' : 'files'}</div>'
        '<ul class="split-group-files">',
      );
      for (final path in group.filePaths) {
        buffer.writeln('<li>${_escapeHtml(path)}</li>');
      }
      buffer.writeln(
        '</ul>'
        '<button class="split-review-group-btn" data-split-group-index="$i">Review this group</button>'
        '</article>',
      );
    }
    buffer.writeln('</div>');
    return buffer.toString();
  }

  /// The Walkthrough tab's content: a hook and summary, then one feature
  /// at a time (Prev/Next), scoped to just that feature's real sections
  /// rather than the full diff. Same loading/error/empty state shape as
  /// [_renderSplitPanel].
  String _renderNarratePanel() {
    final buffer = StringBuffer(
      '<div class="review-panel-heading"><div><span class="review-panel-kicker">Guided recap</span>'
      '<h2>Walk me through this PR</h2>'
      '<p>A short story, one feature at a time -- not the full diff.</p></div></div>',
    );

    if (_pullRequestId == null) {
      buffer.writeln(
        '<p class="split-empty">Walkthroughs aren\'t available in preview mode.</p>',
      );
      return buffer.toString();
    }

    if (_narrateLoading) {
      buffer.writeln(
        '<div class="explain-loading split-loading"><span class="spinner-small"></span>Walking through this PR…</div>',
      );
      return buffer.toString();
    }

    final error = _narrateError;
    if (error != null) {
      buffer.writeln(
        '<p class="explain-error split-error">${_escapeHtml(error)} '
        '<button class="narrate-retry">Try again</button></p>',
      );
      return buffer.toString();
    }

    final result = _narrateResult;
    if (result == null || result.features.isEmpty) {
      buffer.writeln(
        '<button class="narrate-run-btn">Walk me through this PR</button>',
      );
      return buffer.toString();
    }

    if (result.hook.isNotEmpty) {
      buffer.writeln(
        '<div class="narrate-hook"><p>${_escapeHtml(result.hook)}</p></div>',
      );
    }
    if (result.overallSummary.isNotEmpty) {
      buffer.writeln(
        '<div class="split-overall-summary"><h3>What this PR does</h3>'
        '<p>${_escapeHtml(result.overallSummary)}</p></div>',
      );
    }
    buffer.writeln(
      '<div class="split-actions"><button class="narrate-recompute-btn">Recompute</button></div>',
    );

    final featureIndex = _narrateFeatureIndex.clamp(
      0,
      result.features.length - 1,
    );
    buffer.write(
      _renderNarrateFeatureCard(
        result.features[featureIndex],
        featureIndex,
        result.features.length,
      ),
    );
    return buffer.toString();
  }

  /// One beat of the walkthrough: title + risk badge, before/after/why,
  /// then the real diff for exactly this feature's sections (which can
  /// span more than one file). Diffs render read-only here
  /// (`interactive: false` on `_renderDiffLines`) -- the Files tab
  /// remains the one place selection, Show usage, and inline comments
  /// actually attach, so the same line never gets two live anchors in
  /// the DOM at once.
  String _renderNarrateFeatureCard(
    NarrateFeature feature,
    int index,
    int total,
  ) {
    final buffer = StringBuffer('<article class="narrate-feature">');
    buffer.writeln(
      '<div class="narrate-feature-heading"><span>Feature ${index + 1} of $total</span>'
      '<h3>${_escapeHtml(feature.title)}</h3>'
      '${feature.risk == null ? '' : '<span class="narrate-risk-badge narrate-risk-${feature.risk!.name}">${_narrateRiskLabel(feature.risk!)}</span>'}'
      '</div>',
    );
    buffer.writeln(
      '<div class="narrate-before-after">'
      '<div><span>Before</span><p>${_escapeHtml(feature.before)}</p></div>'
      '<div><span>After</span><p>${_escapeHtml(feature.after)}</p></div>'
      '</div>',
    );
    if (feature.why.isNotEmpty) {
      buffer.writeln('<p class="narrate-why">${_escapeHtml(feature.why)}</p>');
    }

    buffer.writeln('<div class="narrate-feature-sections">');
    for (final sectionId in feature.sectionIds) {
      final section = _sections.where((s) => s.id == sectionId).firstOrNull;
      if (section == null) continue;
      final diffText = _diffTextBySectionId[section.id] ?? '';
      buffer.writeln(
        '<div class="narrate-section-file">${_escapeHtml(section.filePath)}</div>'
        '<pre class="diff narrate-diff">'
        '${_renderDiffLines(diffText, section.startLine, section.filePath, interactive: false)}'
        '</pre>',
      );
    }
    buffer.writeln('</div>');

    buffer.writeln(
      '<div class="narrate-nav">'
      '<button class="narrate-prev"${index == 0 ? ' disabled' : ''}>← Prev</button>'
      '<button class="narrate-next"${index == total - 1 ? ' disabled' : ''}>Next →</button>'
      '</div>',
    );
    buffer.writeln('</article>');
    return buffer.toString();
  }

  String _narrateRiskLabel(FeatureRisk level) => switch (level) {
    FeatureRisk.low => 'Low risk',
    FeatureRisk.medium => 'Medium risk',
    FeatureRisk.high => 'High risk',
  };

  String _renderDiscussionContent() {
    final snapshot = _pullRequestSnapshot;
    final buffer = StringBuffer(
      '<div class="review-panel-heading"><div><span class="review-panel-kicker">Decision record</span>'
      '<h2>Discussion and review activity</h2>'
      '<p>Human decisions and pending review requests stay aligned with GitHub.</p></div>'
      '<span class="live-data-pill"><i></i>GitHub live</span></div>',
    );
    if (snapshot == null) {
      buffer.writeln(
        '<div class="review-live-empty"><span class="spinner-small"></span>'
        '<p><strong>Syncing review activity</strong><em>GitHub decisions will appear here.</em></p></div>',
      );
    } else {
      final reviewedLogins = snapshot.reviews
          .map((review) => review.login.toLowerCase())
          .toSet();
      final activityCount =
          snapshot.reviews.length +
          snapshot.requestedReviewers
              .where(
                (reviewer) =>
                    !reviewedLogins.contains(reviewer.login.toLowerCase()),
              )
              .length;
      buffer.writeln(
        '<div class="discussion-summary"><strong>$activityCount</strong>'
        '<span>${activityCount == 1 ? 'active reviewer' : 'active reviewers'}</span>'
        '<small>${snapshot.reviewRequirements.approvalCount} approved</small></div>',
      );
      if (activityCount == 0) {
        buffer.writeln(
          '<div class="review-live-empty"><p><strong>No review activity yet</strong>'
          '<em>Request a reviewer from the GitHub control rail.</em></p></div>',
        );
      } else {
        buffer.writeln('<div class="discussion-list">');
        for (final review in snapshot.reviews) {
          buffer.writeln(
            '<article>${_reviewerAvatar(review.login, review.avatarUrl)}<div>'
            '<span>${_escapeHtml(review.login)}</span><strong>${_reviewStateLabel(review.state)}</strong>'
            '<small>${review.submittedAt == null ? 'Submitted on GitHub' : _relativeTime(review.submittedAt!)}</small>'
            '</div><i class="review-state-${_escapeHtml(review.state)}"></i></article>',
          );
        }
        for (final reviewer in snapshot.requestedReviewers) {
          if (reviewedLogins.contains(reviewer.login.toLowerCase())) continue;
          buffer.writeln(
            '<article>${_reviewerAvatar(reviewer.login, reviewer.avatarUrl)}<div>'
            '<span>${_escapeHtml(reviewer.login)}</span><strong>Review requested</strong>'
            '<small>Waiting for a decision</small></div><i class="review-state-pending"></i></article>',
          );
        }
        buffer.writeln('</div>');
      }
    }
    buffer.write(_renderCommentsSection());
    return buffer.toString();
  }

  /// The Discussion tab's real comments section: general PR comments in a
  /// flat list (with a compose box to add one), plus a note pointing at
  /// how many inline comments exist -- those render next to their diff
  /// lines instead (see [_renderInlineCommentsForLine]), not duplicated
  /// here.
  String _renderCommentsSection() {
    final buffer = StringBuffer(
      '<div class="discussion-comments"><h3>Comments</h3>',
    );
    if (_commentThreadsLoading) {
      buffer.write(
        '<div class="review-live-empty"><span class="spinner-small"></span>'
        '<p><strong>Loading comments</strong></p></div>',
      );
    } else if (_commentThreadsError != null) {
      buffer.write(
        '<p class="comment-error">${_escapeHtml(_commentThreadsError!)} '
        '<button id="retry-comment-threads">Try again</button></p>',
      );
    } else {
      final general = _commentThreads
          .where((thread) => thread.kind == PullRequestCommentKind.general)
          .toList();
      final inlineCount = _commentThreads.length - general.length;
      if (general.isEmpty && inlineCount == 0) {
        buffer.write(
          '<p class="review-live-empty-inline">No comments yet.</p>',
        );
      } else {
        if (inlineCount > 0) {
          buffer.write(
            '<p class="discussion-inline-comment-hint">$inlineCount inline '
            '${inlineCount == 1 ? 'comment' : 'comments'} on the diff, shown next to the relevant lines.</p>',
          );
        }
        for (final thread in general) {
          buffer.write(
            '<div class="comment-thread" data-thread-id="${_escapeHtml(thread.id)}">'
            '${_renderOneComment(thread.author, thread.body, thread.createdAt, thread.url)}'
            '</div>',
          );
        }
      }
    }
    buffer.write(_renderGeneralCommentCompose());
    buffer.write('</div>');
    return buffer.toString();
  }

  /// The Discussion tab's "Add a comment" control -- a plain entry button
  /// until clicked, then a compose box, matching the same open/compose
  /// pattern as an inline comment.
  String _renderGeneralCommentCompose() {
    if (!_generalCommentComposeOpen) {
      return '<button id="open-general-comment" class="control-secondary">Add a comment</button>';
    }
    final buffer = StringBuffer(
      '<div class="comment-compose" data-compose-key="general">',
    );
    if (_generalCommentError != null) {
      buffer.write(
        '<p class="comment-error">${_escapeHtml(_generalCommentError!)}</p>',
      );
    }
    buffer.write(
      '<textarea id="general-comment-input" rows="3" '
      'placeholder="Leave a comment on this pull request…"></textarea>'
      '<div class="comment-compose-actions">'
      '<button id="cancel-general-comment">Cancel</button>'
      '<button id="submit-general-comment" ${_generalCommentPosting ? 'disabled' : ''}>'
      '${_generalCommentPosting ? 'Posting…' : 'Comment'}</button>'
      '</div></div>',
    );
    return buffer.toString();
  }

  String _renderValidationContent() {
    final snapshot = _pullRequestSnapshot;
    final surfaces = inferValidationSurfaces(_filePathsFor(_sections));
    final buffer = StringBuffer(
      '<div class="review-panel-heading"><div><span class="review-panel-kicker">Release confidence</span>'
      '<h2>Validation plan and live gates</h2>'
      '<p>Connect changed surfaces to the checks and evidence needed before merge.</p></div>'
      '<span class="live-data-pill"><i></i>GitHub live</span></div>',
    );
    buffer.writeln(
      _backendDataNote(
        'Authored test plan',
        'Structured manual steps, expected results, and CI annotations.',
      ),
    );
    buffer.writeln(
      '<section class="validation-section"><div class="validation-heading"><h3>Changed surfaces</h3><span>${surfaces.length}</span></div>',
    );
    buffer.writeln('<div class="validation-surface-grid">');
    for (final surface in surfaces) {
      buffer.writeln(
        '<article><div class="validation-surface-mark${surface.hasDirectTestChanges ? ' validation-surface-tested' : ''}"></div>'
        '<div><strong>${_escapeHtml(surface.label)}</strong><p>${_escapeHtml(surface.detail)}</p>'
        '<small>${surface.fileCount} changed ${surface.fileCount == 1 ? 'file' : 'files'}${surface.hasDirectTestChanges ? ' · test changes detected' : ''}</small></div></article>',
      );
    }
    buffer.writeln('</div></section>');
    buffer.writeln(
      '<section class="validation-section"><div class="validation-heading"><h3>Automated checks</h3><span>${snapshot?.gates.length ?? 0}</span></div>',
    );
    if (snapshot == null) {
      buffer.writeln(
        '<div class="review-live-empty"><span class="spinner-small"></span>'
        '<p><strong>Syncing checks</strong><em>GitHub gates will appear here.</em></p></div>',
      );
    } else if (snapshot.gates.isEmpty) {
      buffer.writeln(
        '<div class="review-live-empty"><p><strong>No checks reported</strong>'
        '<em>This commit has no visible GitHub checks yet.</em></p></div>',
      );
    } else {
      buffer.writeln('<div class="validation-check-list">');
      for (final gate in snapshot.gates) {
        final content =
            '<i class="gate-icon gate-${gate.state.name}"></i><span>'
            '<strong>${_escapeHtml(gate.name)}</strong>'
            '<small>${_escapeHtml(gate.description ?? gate.state.name)}</small></span>'
            '${gate.required == true ? '<b>Required</b>' : ''}';
        if (gate.detailsUrl == null) {
          buffer.writeln('<div>$content</div>');
        } else {
          buffer.writeln(
            '<a href="${_escapeHtml(gate.detailsUrl!)}" target="_blank" rel="noopener">$content</a>',
          );
        }
      }
      buffer.writeln('</div>');
    }
    buffer.writeln('</section>');
    return buffer.toString();
  }

  String _backendDataNote(String title, String detail) =>
      '<div class="backend-data-note"><span>Needs backend data</span>'
      '<p><strong>${_escapeHtml(title)}</strong><em>${_escapeHtml(detail)}</em></p></div>';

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
    final hasNeedsChanges = sections.any(
      (s) => s.status == ReviewStatus.needsChanges,
    );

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
  /// beyond grouping — see DESIGN.md). The links remain native anchors, while
  /// [_attachFileTrackingListeners] keeps selection and scrolling immediate.
  ///
  /// Grouped into three sections so it's obvious at a glance what needs
  /// attention: a file with any "Needs changes" section always surfaces
  /// first, regardless of how much of it is otherwise done.
  String _renderFileNav(List<String> filePaths, List<String> allFilePaths) {
    final needsAttention = <String>[];
    final pending = <String>[];
    final reviewed = <String>[];

    for (final filePath in filePaths) {
      final fileSections = _sections
          .where((s) => s.filePath == filePath)
          .toList();
      final hasNeedsChanges = fileSections.any(
        (s) => s.status == ReviewStatus.needsChanges,
      );
      final allReviewed = fileSections.every((s) => s.status != null);

      if (hasNeedsChanges) {
        needsAttention.add(filePath);
      } else if (allReviewed) {
        reviewed.add(filePath);
      } else {
        pending.add(filePath);
      }
    }

    final buffer = StringBuffer();
    buffer.writeln('<nav class="file-nav">');
    _renderFileNavGroup(
      buffer,
      'Needs attention',
      needsAttention,
      allFilePaths,
    );
    _renderFileNavGroup(buffer, 'Pending', pending, allFilePaths);
    _renderFileNavGroup(buffer, 'Reviewed', reviewed, allFilePaths);
    buffer.writeln('</nav>');
    return buffer.toString();
  }

  /// Adds one status group to the sidebar file navigation.
  void _renderFileNavGroup(
    StringBuffer buffer,
    String label,
    List<String> filePaths,
    List<String> allFilePaths,
  ) {
    if (filePaths.isEmpty) return;

    buffer.writeln('<div class="file-nav-group-label">$label</div>');
    for (final filePath in filePaths) {
      final fileIndex = allFilePaths.indexOf(filePath);
      final fileSections = _sections
          .where((s) => s.filePath == filePath)
          .toList();
      final fileResolved = fileSections.where((s) => s.status != null).length;
      final hasNeedsChanges = fileSections.any(
        (s) => s.status == ReviewStatus.needsChanges,
      );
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
      final activeModifier = fileIndex == _activeFileIndex
          ? ' file-nav-item-active'
          : '';
      buffer.writeln(
        '<a href="#${_fileAnchorId(fileIndex)}" data-file-index="$fileIndex" '
        'class="file-nav-item$itemModifier$activeModifier">'
        '<span class="file-nav-dot $dotClass"></span>'
        '<span class="file-nav-name">${_escapeHtml(filePath)}</span>'
        '<span class="file-nav-progress">${allResolved ? 'Done' : '$left left'}</span>'
        '</a>',
      );
    }
  }

  String _renderSection(Section section) {
    final diffText = _diffTextBySectionId[section.id] ?? '';
    final agentContext = _agentContextBySectionId[section.id];
    final resolvedClass = section.status != null ? 'section-resolved' : '';
    final statusClass = section.status != null
        ? 'section-status-${section.status!.dbValue}'
        : '';
    final contextClass = agentContext == null
        ? ''
        : ' section-with-agent-context';

    final buffer = StringBuffer();
    buffer.writeln(
      '<div class="section $resolvedClass $statusClass$contextClass" id="section-${section.id}">',
    );
    buffer.writeln('<div class="section-topline">');
    buffer.writeln('<div class="section-labels">');
    if (section.isSimple) {
      buffer.writeln('<span class="simple-badge">quick</span>');
    }
    if (agentContext != null) {
      buffer.writeln(
        '<span class="provenance-badge provenance-${agentContext.provenance.value}">'
        '${agentContext.provenance.label}</span>',
      );
      if (agentContext.disagreementDetected) {
        buffer.writeln('<span class="disagreement-badge">Disagreement</span>');
      }
    }
    buffer.writeln('</div>');
    // A compact row of icon-only buttons -- same classes/data attributes
    // as before (nothing about how these are wired up changed, just how
    // they look), so a PR with many sections doesn't repeat a wall of
    // full-text buttons for every one of them. Each keeps a `title` for
    // the tooltip a text label used to provide directly.
    buffer.writeln('<div class="section-icon-actions">');
    if (agentContext != null) {
      final selected = _openAgentContextSectionId == section.id;
      buffer.writeln(
        '<button class="agent-context-btn${selected ? ' agent-context-btn-active' : ''}" '
        'data-context-section-id="${section.id}" aria-expanded="$selected" '
        'title="Agent context"><span class="agent-context-pulse"></span>🤖</button>',
      );
    }
    final explainOpen = _openExplainSectionIds.contains(section.id);
    if (_hasResolvableContent(section.filePath)) {
      buffer.writeln(
        '<button class="explain-btn${explainOpen ? ' explain-btn-active' : ''}" '
        'data-explain-section-id="${section.id}" aria-expanded="$explainOpen" '
        'title="Explain">💡</button>',
      );
    }
    final noteOpen = _openNoteSectionIds.contains(section.id);
    final hasNote = (_reviewerNotesBySectionId[section.id] ?? '').isNotEmpty;
    if (_pullRequestId != null) {
      buffer.writeln(
        '<button class="note-btn${noteOpen ? ' note-btn-active' : ''}${hasNote ? ' note-btn-has-note' : ''}" '
        'data-note-section-id="${section.id}" aria-expanded="$noteOpen" '
        'title="Private note -- only you can see this">📝</button>',
      );
    }
    buffer.writeln('</div>');
    buffer.writeln('</div>');
    buffer.writeln(
      '<pre class="diff" data-file="${_escapeHtml(section.filePath)}">'
      '${_renderDiffLines(diffText, section.startLine, section.filePath)}'
      '</pre>',
    );
    if (explainOpen) {
      buffer.writeln(_renderExplainPanel(section.id));
    }
    if (noteOpen) {
      buffer.writeln(_renderNoteEditor(section.id));
    }
    buffer.writeln('<div class="section-actions">');
    if (section.isSimple && section.status == null) {
      // One-click shortcut for trivial sections — skips picking through the
      // segmented control below, which stays available in case someone
      // wants to mark a trivial section "Needs changes" instead (rare,
      // but possible).
      buffer.writeln(
        '<button class="status-btn quick-approve-btn" '
        'data-section-id="${section.id}" data-status="${ReviewStatus.lgtm.dbValue}">'
        '⚡ Quick approve</button>',
      );
    }
    // One pill, three segments -- same three buttons/data attributes as
    // before, just visually grouped into a single unit instead of sitting
    // as loose, separately-boxed buttons.
    buffer.writeln('<div class="status-segmented">');
    for (final status in ReviewStatus.values) {
      final activeClass = section.status == status
          ? 'active-${status.dbValue}'
          : '';
      buffer.writeln(
        '<button class="status-btn $activeClass" '
        'data-section-id="${section.id}" data-status="${status.dbValue}">'
        '${_statusIcon(status)} ${status.label}</button>',
      );
    }
    buffer.writeln('</div>');
    buffer.writeln('</div>');
    buffer.writeln('</div>');
    return buffer.toString();
  }

  String _statusIcon(ReviewStatus status) => switch (status) {
    ReviewStatus.lgtm => '✓',
    ReviewStatus.needsChanges => '✗',
    ReviewStatus.deferred => '⏸',
  };

  /// Renders the detail drawer for the selected section's captured activity.
  String _renderAgentContextDrawer(Section section, AgentContext context) {
    final buffer = StringBuffer();
    buffer.writeln(
      '<aside class="context-drawer" role="dialog" aria-modal="true" '
      'aria-label="Change context" tabindex="-1">',
    );
    buffer.writeln('<div class="context-drawer-header">');
    buffer.writeln('<div class="drawer-title">');
    buffer.writeln('<span class="drawer-eyebrow">Change context</span>');
    buffer.writeln('<h2>${_escapeHtml(_basename(section.filePath))}</h2>');
    buffer.writeln(
      '<p>${_escapeHtml(section.filePath)} &middot; lines ${section.startLine}-${section.endLine}</p>',
    );
    buffer.writeln('</div>');
    buffer.writeln(
      '<button class="drawer-close" type="button" title="Close" '
      'aria-label="Close change context">&times;</button>',
    );
    buffer.writeln('</div>');

    buffer.writeln('<div class="context-drawer-body">');
    buffer.writeln('<div class="agent-run-meta">');
    buffer.writeln(
      '<div class="agent-avatar">${_escapeHtml(context.agentName.substring(0, 1).toUpperCase())}</div>',
    );
    buffer.writeln('<div><strong>${_escapeHtml(context.agentName)}</strong>');
    buffer.writeln(
      '<span>${_escapeHtml(context.modelName)} &middot; ${_escapeHtml(context.capturedAtLabel)}</span></div>',
    );
    buffer.writeln(
      '<span class="confidence confidence-${context.confidenceLabel.toLowerCase()}">'
      '${_escapeHtml(context.confidenceLabel)}</span>',
    );
    buffer.writeln('</div>');

    buffer.writeln('<section class="context-summary">');
    buffer.writeln('<span class="context-summary-label">What changed</span>');
    buffer.writeln('<h3>${_escapeHtml(context.outcomeSummary)}</h3>');
    buffer.writeln('<div class="context-summary-reason">');
    buffer.writeln('<span>Why this approach</span>');
    buffer.writeln('<p>${_escapeHtml(context.reasoningSummary)}</p>');
    buffer.writeln('</div>');
    buffer.writeln('</section>');

    if (context.disagreementDetected && context.disagreementSummary != null) {
      buffer.writeln('<section class="context-alert">');
      buffer.writeln('<span>Reviewer attention</span>');
      buffer.writeln('<p>${_escapeHtml(context.disagreementSummary!)}</p>');
      buffer.writeln('</section>');
    }

    if (context.evidence.isNotEmpty) {
      buffer.writeln('<section class="context-section evidence-section">');
      buffer.writeln(
        '<div class="context-section-heading"><h3>Evidence</h3><span>${context.evidence.length}</span></div>',
      );
      buffer.writeln('<div class="evidence-list">');
      for (final evidence in context.evidence) {
        buffer.writeln('<div class="evidence-item">');
        buffer.writeln('<div>');
        buffer.writeln('<strong>${_escapeHtml(evidence.label)}</strong>');
        buffer.writeln('<p>${_escapeHtml(evidence.detail)}</p>');
        buffer.writeln('</div>');
        buffer.writeln(
          '<code>${_escapeHtml(evidence.filePath)}:${_escapeHtml(evidence.locationLabel)}</code>',
        );
        buffer.writeln('</div>');
      }
      buffer.writeln('</div>');
      buffer.writeln('</section>');
    }

    buffer.writeln('<details class="context-details">');
    buffer.writeln(
      '<summary><span><strong>Prompt and activity</strong>'
      '<small>${context.activities.length} recorded steps</small></span>'
      '<i aria-hidden="true">&#8964;</i></summary>',
    );
    buffer.writeln('<div class="context-details-body">');
    buffer.writeln('<div class="prompt-detail">');
    buffer.writeln(
      '<div><span>Originating prompt</span><small>v${context.promptVersion}</small></div>',
    );
    buffer.writeln('<p>${_escapeHtml(context.prompt)}</p>');
    buffer.writeln('</div>');
    buffer.writeln('<div class="activity-timeline">');
    for (final activity in context.activities) {
      buffer.writeln(
        '<div class="activity-item activity-${activity.kind.value}">',
      );
      buffer.writeln('<div class="activity-marker"></div>');
      buffer.writeln('<div class="activity-content">');
      buffer.writeln(
        '<div class="activity-meta"><span>${activity.kind.label}</span><time>${_escapeHtml(activity.timeLabel)}</time></div>',
      );
      buffer.writeln('<strong>${_escapeHtml(activity.title)}</strong>');
      buffer.writeln('<p>${_escapeHtml(activity.detail)}</p>');
      if (activity.command != null) {
        buffer.writeln(
          '<code class="activity-command">${_escapeHtml(activity.command!)}</code>',
        );
      }
      buffer.writeln('</div>');
      buffer.writeln('</div>');
    }
    buffer.writeln('</div>');
    buffer.writeln('</div>');
    buffer.writeln('</details>');

    buffer.writeln('</div>');
    buffer.writeln('</aside>');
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
    final headers = outputElement.querySelectorAll(
      'button.folder-group-header',
    );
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

  /// Wires the per-section context buttons and drawer close controls.
  void _attachAgentContextListeners() {
    final contextButtons = outputElement.querySelectorAll(
      'button.agent-context-btn',
    );
    for (var i = 0; i < contextButtons.length; i++) {
      final button = contextButtons.item(i) as web.HTMLButtonElement;
      final sectionId = button.getAttribute('data-context-section-id')!;
      button.addEventListener(
        'click',
        ((web.Event _) {
          _openAgentContextSectionId = _openAgentContextSectionId == sectionId
              ? null
              : sectionId;
          _render();
        }).toJS,
      );
    }

    final closeControls = outputElement.querySelectorAll(
      '.drawer-close, .drawer-backdrop',
    );
    for (var i = 0; i < closeControls.length; i++) {
      final control = closeControls.item(i) as web.HTMLElement;
      control.addEventListener(
        'click',
        ((web.Event _) {
          _openAgentContextSectionId = null;
          _render();
        }).toJS,
      );
    }

    final drawer =
        outputElement.querySelector('.context-drawer') as web.HTMLElement?;
    if (drawer != null) {
      drawer.focus();
      drawer.addEventListener(
        'keydown',
        ((web.KeyboardEvent event) {
          if (event.key != 'Escape') return;
          _openAgentContextSectionId = null;
          _render();
        }).toJS,
      );
    }
  }

  /// Wires the per-section "Note" toggle and its Save button. A note is
  /// only ever read back for the signed-in reviewer themselves (see
  /// `reviewer_notes`' row-level security), so unlike comments there's no
  /// list to refresh from anyone else's writes -- saving just updates
  /// this reviewer's own in-memory copy directly.
  void _attachNoteListeners() {
    final noteButtons = outputElement.querySelectorAll('button.note-btn');
    for (var i = 0; i < noteButtons.length; i++) {
      final button = noteButtons.item(i) as web.HTMLButtonElement;
      final sectionId = button.getAttribute('data-note-section-id')!;
      button.addEventListener(
        'click',
        ((web.Event _) {
          if (_openNoteSectionIds.contains(sectionId)) {
            _openNoteSectionIds.remove(sectionId);
          } else {
            _openNoteSectionIds.add(sectionId);
          }
          _render();
        }).toJS,
      );
    }

    final saveButtons = outputElement.querySelectorAll(
      'button.note-editor-save',
    );
    for (var i = 0; i < saveButtons.length; i++) {
      final button = saveButtons.item(i) as web.HTMLButtonElement;
      final sectionId = button.getAttribute('data-note-section-id')!;
      button.addEventListener(
        'click',
        ((web.Event _) {
          final textarea = outputElement.querySelector(
            'textarea.note-editor-input[data-note-section-id="${_cssEscape(sectionId)}"]',
          ) as web.HTMLTextAreaElement?;
          unawaited(_saveNote(sectionId, textarea?.value ?? ''));
        }).toJS,
      );
    }
  }

  /// Saves the signed-in reviewer's note for one section, then updates
  /// the in-memory copy directly (trimmed, or removed entirely if now
  /// empty) rather than reloading from Supabase -- there's nothing else
  /// that could have changed this row since only this reviewer can ever
  /// write to it.
  Future<void> _saveNote(String sectionId, String body) async {
    _noteSavingSectionIds.add(sectionId);
    _noteSaveErrorsBySectionId.remove(sectionId);
    _render();
    try {
      await saveReviewerNote(sectionId: sectionId, body: body);
      final trimmed = body.trim();
      if (trimmed.isEmpty) {
        _reviewerNotesBySectionId.remove(sectionId);
      } else {
        _reviewerNotesBySectionId[sectionId] = trimmed;
      }
    } catch (error) {
      _noteSaveErrorsBySectionId[sectionId] = 'Could not save this note.';
      web.console.error('Save reviewer note failed: $error'.toJS);
    } finally {
      _noteSavingSectionIds.remove(sectionId);
      _render();
    }
  }

  /// Wires the "Explain" button, its retry action, and the per-variable
  /// trace buttons inside an open explain panel.
  void _attachExplainListeners() {
    final explainButtons = outputElement.querySelectorAll('button.explain-btn');
    for (var i = 0; i < explainButtons.length; i++) {
      final button = explainButtons.item(i) as web.HTMLButtonElement;
      final sectionId = button.getAttribute('data-explain-section-id')!;
      button.addEventListener(
        'click',
        ((web.Event _) {
          final opening = !_openExplainSectionIds.contains(sectionId);
          if (opening) {
            _openExplainSectionIds.add(sectionId);
            if (!_explainResultsBySectionId.containsKey(sectionId)) {
              final section = _sections.firstWhere((s) => s.id == sectionId);
              unawaited(
                _fetchExplanation(
                  sectionId,
                  filePath: section.filePath,
                  startLine: section.startLine,
                  endLine: section.endLine,
                ),
              );
            }
          } else {
            _openExplainSectionIds.remove(sectionId);
          }
          _render();
        }).toJS,
      );
    }

    final retryButtons = outputElement.querySelectorAll('button.explain-retry');
    for (var i = 0; i < retryButtons.length; i++) {
      final button = retryButtons.item(i) as web.HTMLButtonElement;
      final key = button.getAttribute('data-explain-section-id')!;
      button.addEventListener(
        'click',
        ((web.Event _) {
          final target = _explainTargetsByKey[key];
          if (target == null) return;
          unawaited(
            _fetchExplanation(
              key,
              filePath: target.filePath,
              startLine: target.startLine,
              endLine: target.endLine,
            ),
          );
        }).toJS,
      );
    }

    final usageChipButtons = outputElement.querySelectorAll(
      'button.explain-usage-chip',
    );
    for (var i = 0; i < usageChipButtons.length; i++) {
      final button = usageChipButtons.item(i) as web.HTMLButtonElement;
      final key = button.getAttribute('data-explain-section-id')!;
      final variableName = button.getAttribute('data-variable-name')!;
      button.addEventListener(
        'click',
        ((web.Event _) => unawaited(
          _fetchUsage(key, variableName: variableName),
        )).toJS,
      );
    }

    final usageRetryButtons = outputElement.querySelectorAll(
      'button.usage-retry',
    );
    for (var i = 0; i < usageRetryButtons.length; i++) {
      final button = usageRetryButtons.item(i) as web.HTMLButtonElement;
      final key = button.getAttribute('data-explain-section-id')!;
      button.addEventListener(
        'click',
        ((web.Event _) {
          final variableName = _usageVariableByKey[key];
          if (variableName == null) return;
          unawaited(_fetchUsage(key, variableName: variableName));
        }).toJS,
      );
    }

    final usageJumpButtons = outputElement.querySelectorAll(
      'button.usage-jump',
    );
    for (var i = 0; i < usageJumpButtons.length; i++) {
      final button = usageJumpButtons.item(i) as web.HTMLButtonElement;
      final filePath = button.getAttribute('data-usage-file')!;
      final line = int.parse(button.getAttribute('data-usage-line')!);
      button.addEventListener(
        'click',
        ((web.Event _) => _highlightDiffLine(filePath, line)).toJS,
      );
    }

    final closeButtons = outputElement.querySelectorAll(
      'button.explain-panel-close',
    );
    for (var i = 0; i < closeButtons.length; i++) {
      final button = closeButtons.item(i) as web.HTMLButtonElement;
      final key = button.getAttribute('data-explain-section-id')!;
      button.addEventListener(
        'click',
        ((web.Event _) {
          _openExplainSectionIds.remove(key);
          _render();
        }).toJS,
      );
    }
  }

  /// Wires up every comment control: posting a new inline comment or
  /// general PR comment, cancelling either compose box, opening/posting a
  /// reply, and resolving/reopening a thread. Re-queried and reattached on
  /// every [_render] the same way [_attachExplainListeners] is, since
  /// [_render] replaces `outputElement`'s whole innerHTML each time.
  void _attachCommentListeners() {
    final composeSubmitButtons = outputElement.querySelectorAll(
      'button.comment-compose-submit',
    );
    for (var i = 0; i < composeSubmitButtons.length; i++) {
      final button = composeSubmitButtons.item(i) as web.HTMLButtonElement;
      final key = button.getAttribute('data-compose-key')!;
      button.addEventListener(
        'click',
        ((web.Event _) {
          final textarea = outputElement.querySelector(
            'textarea.comment-compose-input[data-compose-key="${_cssEscape(key)}"]',
          ) as web.HTMLTextAreaElement?;
          final body = textarea?.value.trim() ?? '';
          if (body.isEmpty) return;
          final target = _commentComposeTargetsByKey[key];
          if (target == null) return;
          unawaited(
            _postInlineComment(
              key,
              filePath: target.filePath,
              line: target.line,
              body: body,
            ),
          );
        }).toJS,
      );
    }

    final composeCancelButtons = outputElement.querySelectorAll(
      'button.comment-compose-cancel',
    );
    for (var i = 0; i < composeCancelButtons.length; i++) {
      final button = composeCancelButtons.item(i) as web.HTMLButtonElement;
      final key = button.getAttribute('data-compose-key')!;
      button.addEventListener(
        'click',
        ((web.Event _) {
          _commentComposeOpenKeys.remove(key);
          _commentComposeTargetsByKey.remove(key);
          _commentPostErrorsByKey.remove(key);
          _render();
        }).toJS,
      );
    }

    final replyToggleButtons = outputElement.querySelectorAll(
      'button.comment-reply-toggle',
    );
    for (var i = 0; i < replyToggleButtons.length; i++) {
      final button = replyToggleButtons.item(i) as web.HTMLButtonElement;
      final threadId = button.getAttribute('data-thread-id')!;
      button.addEventListener(
        'click',
        ((web.Event _) {
          if (_openReplyThreadIds.contains(threadId)) {
            _openReplyThreadIds.remove(threadId);
          } else {
            _openReplyThreadIds.add(threadId);
          }
          _render();
        }).toJS,
      );
    }

    final replySubmitButtons = outputElement.querySelectorAll(
      'button.comment-reply-submit',
    );
    for (var i = 0; i < replySubmitButtons.length; i++) {
      final button = replySubmitButtons.item(i) as web.HTMLButtonElement;
      final threadId = button.getAttribute('data-thread-id')!;
      final commentId = int.parse(button.getAttribute('data-comment-id')!);
      button.addEventListener(
        'click',
        ((web.Event _) {
          final textarea = outputElement.querySelector(
            'textarea.comment-reply-input[data-thread-id="${_cssEscape(threadId)}"]',
          ) as web.HTMLTextAreaElement?;
          final body = textarea?.value.trim() ?? '';
          if (body.isEmpty) return;
          unawaited(_postReply(threadId, commentId: commentId, body: body));
        }).toJS,
      );
    }

    final resolveButtons = outputElement.querySelectorAll(
      'button.comment-resolve-toggle',
    );
    for (var i = 0; i < resolveButtons.length; i++) {
      final button = resolveButtons.item(i) as web.HTMLButtonElement;
      final threadId = button.getAttribute('data-thread-id')!;
      final currentlyResolved = button.getAttribute('data-resolved') == 'true';
      button.addEventListener(
        'click',
        ((web.Event _) => unawaited(
          _toggleThreadResolved(threadId, currentlyResolved: currentlyResolved),
        )).toJS,
      );
    }

    outputElement
        .querySelector('#retry-comment-threads')
        ?.addEventListener(
          'click',
          ((web.Event _) => unawaited(_loadCommentThreads())).toJS,
        );

    outputElement
        .querySelector('#open-general-comment')
        ?.addEventListener(
          'click',
          ((web.Event _) {
            _generalCommentComposeOpen = true;
            _render();
          }).toJS,
        );

    outputElement
        .querySelector('#cancel-general-comment')
        ?.addEventListener(
          'click',
          ((web.Event _) {
            _generalCommentComposeOpen = false;
            _generalCommentError = null;
            _render();
          }).toJS,
        );

    outputElement
        .querySelector('#submit-general-comment')
        ?.addEventListener(
          'click',
          ((web.Event _) {
            final textarea = outputElement.querySelector(
              '#general-comment-input',
            ) as web.HTMLTextAreaElement?;
            final body = textarea?.value.trim() ?? '';
            if (body.isEmpty) return;
            unawaited(_postGeneralComment(body));
          }).toJS,
        );
  }

  /// Wires every control inside a "dry run" section: running with typed
  /// or AI-generated inputs, retrying after a failure, stepping through
  /// an already-fetched result, and clearing a result to edit inputs.
  void _attachDryRunListeners() {
    final runButtons = outputElement.querySelectorAll('button.dryrun-run-btn');
    for (var i = 0; i < runButtons.length; i++) {
      final button = runButtons.item(i) as web.HTMLButtonElement;
      final key = button.getAttribute('data-dryrun-key')!;
      button.addEventListener(
        'click',
        ((web.Event _) {
          final input = outputElement.querySelector(
            'input.dryrun-input[data-dryrun-key="${_cssEscape(key)}"]',
          ) as web.HTMLInputElement?;
          final text = input?.value.trim();
          _runDryRun(
            key,
            inputsText: (text == null || text.isEmpty) ? null : text,
          );
        }).toJS,
      );
    }

    final generateButtons = outputElement.querySelectorAll(
      'button.dryrun-generate-btn',
    );
    for (var i = 0; i < generateButtons.length; i++) {
      final button = generateButtons.item(i) as web.HTMLButtonElement;
      final key = button.getAttribute('data-dryrun-key')!;
      button.addEventListener(
        'click',
        ((web.Event _) => _runDryRun(key, inputsText: null)).toJS,
      );
    }

    final retryButtons = outputElement.querySelectorAll('button.dryrun-retry');
    for (var i = 0; i < retryButtons.length; i++) {
      final button = retryButtons.item(i) as web.HTMLButtonElement;
      final key = button.getAttribute('data-dryrun-key')!;
      button.addEventListener(
        'click',
        ((web.Event _) => _runDryRun(
          key,
          inputsText: _dryRunInputsTextByKey[key],
        )).toJS,
      );
    }

    final prevButtons = outputElement.querySelectorAll('button.dryrun-prev');
    for (var i = 0; i < prevButtons.length; i++) {
      final button = prevButtons.item(i) as web.HTMLButtonElement;
      final key = button.getAttribute('data-dryrun-key')!;
      button.addEventListener(
        'click',
        ((web.Event _) => _stepDryRun(key, -1)).toJS,
      );
    }

    final nextButtons = outputElement.querySelectorAll('button.dryrun-next');
    for (var i = 0; i < nextButtons.length; i++) {
      final button = nextButtons.item(i) as web.HTMLButtonElement;
      final key = button.getAttribute('data-dryrun-key')!;
      button.addEventListener(
        'click',
        ((web.Event _) => _stepDryRun(key, 1)).toJS,
      );
    }

    final resetButtons = outputElement.querySelectorAll('button.dryrun-reset');
    for (var i = 0; i < resetButtons.length; i++) {
      final button = resetButtons.item(i) as web.HTMLButtonElement;
      final key = button.getAttribute('data-dryrun-key')!;
      button.addEventListener(
        'click',
        ((web.Event _) => _resetDryRun(key)).toJS,
      );
    }
  }

  /// Wires the Split tab: revealing it in the first place, starting/
  /// retrying/recomputing a split, opening one group as a filtered
  /// review view, and clearing that filter.
  void _attachSplitListeners() {
    final entryButtons = outputElement.querySelectorAll(
      'button.split-entry-btn',
    );
    for (var i = 0; i < entryButtons.length; i++) {
      (entryButtons.item(i) as web.HTMLButtonElement).addEventListener(
        'click',
        ((web.Event _) => _activateSplitView()).toJS,
      );
    }

    final runButtons = outputElement.querySelectorAll(
      'button.split-run-btn, button.split-recompute-btn, button.split-retry',
    );
    for (var i = 0; i < runButtons.length; i++) {
      (runButtons.item(i) as web.HTMLButtonElement).addEventListener(
        'click',
        ((web.Event _) => unawaited(_splitThisPr())).toJS,
      );
    }

    final reviewGroupButtons = outputElement.querySelectorAll(
      'button.split-review-group-btn',
    );
    for (var i = 0; i < reviewGroupButtons.length; i++) {
      final button = reviewGroupButtons.item(i) as web.HTMLButtonElement;
      final index = int.tryParse(
        button.getAttribute('data-split-group-index') ?? '',
      );
      button.addEventListener(
        'click',
        ((web.Event _) {
          final result = _splitResult;
          if (result == null ||
              index == null ||
              index >= result.groups.length) {
            return;
          }
          final group = result.groups[index];
          _activeSplitGroupFilePaths = group.filePaths.toSet();
          _activeSplitGroupTitle = group.title;
          _showWorkspaceTab(ReviewWorkspaceTab.files);
          _render();
        }).toJS,
      );
    }

    final clearFilterButtons = outputElement.querySelectorAll(
      'button.split-clear-filter-btn',
    );
    for (var i = 0; i < clearFilterButtons.length; i++) {
      (clearFilterButtons.item(i) as web.HTMLButtonElement).addEventListener(
        'click',
        ((web.Event _) {
          _activeSplitGroupFilePaths = null;
          _activeSplitGroupTitle = null;
          _render();
        }).toJS,
      );
    }
  }

  /// Wires the Walkthrough tab: revealing it, starting/retrying/
  /// recomputing a narrative, and stepping Prev/Next through its
  /// features. Same shape as [_attachSplitListeners].
  void _attachNarrateListeners() {
    final entryButtons = outputElement.querySelectorAll(
      'button.narrate-entry-btn',
    );
    for (var i = 0; i < entryButtons.length; i++) {
      (entryButtons.item(i) as web.HTMLButtonElement).addEventListener(
        'click',
        ((web.Event _) => _activateNarrateView()).toJS,
      );
    }

    final runButtons = outputElement.querySelectorAll(
      'button.narrate-run-btn, button.narrate-recompute-btn, button.narrate-retry',
    );
    for (var i = 0; i < runButtons.length; i++) {
      (runButtons.item(i) as web.HTMLButtonElement).addEventListener(
        'click',
        ((web.Event _) => unawaited(_narratePr())).toJS,
      );
    }

    final prevButtons = outputElement.querySelectorAll('button.narrate-prev');
    for (var i = 0; i < prevButtons.length; i++) {
      (prevButtons.item(i) as web.HTMLButtonElement).addEventListener(
        'click',
        ((web.Event _) {
          if (_narrateFeatureIndex > 0) _narrateFeatureIndex--;
          _render();
        }).toJS,
      );
    }

    final nextButtons = outputElement.querySelectorAll('button.narrate-next');
    for (var i = 0; i < nextButtons.length; i++) {
      (nextButtons.item(i) as web.HTMLButtonElement).addEventListener(
        'click',
        ((web.Event _) {
          final total = _narrateResult?.features.length ?? 0;
          if (_narrateFeatureIndex < total - 1) _narrateFeatureIndex++;
          _render();
        }).toJS,
      );
    }
  }

  /// Scrolls the diff line at [filePath]/[line] into view and briefly
  /// flashes it -- how clicking a "show usage" result actually points a
  /// reviewer at the real code, rather than just naming a file and line
  /// number in text. Looks the element up directly by its `data-file`/
  /// `data-line` attributes (the same ones a text selection resolves back
  /// to), so this works for any file's diff regardless of which one is
  /// currently scrolled to.
  void _highlightDiffLine(String filePath, int line) {
    final selector =
        'pre.diff[data-file="${_cssEscape(filePath)}"] .diff-line[data-line="$line"]';
    final element = outputElement.querySelector(selector) as web.HTMLElement?;
    if (element == null) return;

    element.scrollIntoView(
      web.ScrollIntoViewOptions(behavior: 'smooth', block: 'center'),
    );
    element.classList.add('diff-line-highlighted');
    Timer(const Duration(seconds: 2), () {
      element.classList.remove('diff-line-highlighted');
    });
  }

  /// Escapes a string for safe use inside a CSS attribute selector (e.g.
  /// `[data-file="..."]`) -- a file path can contain characters (quotes
  /// are the only realistic one here, but this is defensive) that would
  /// otherwise break out of the selector.
  String _cssEscape(String value) => value.replaceAll('"', r'\"');

  /// Attaches the one listener that detects a text selection inside a
  /// diff -- attached exactly once (guarded by [_selectionListenerAttached]),
  /// not on every [_render], since [outputElement] itself is never
  /// replaced (only its innerHTML), so a listener on it survives every
  /// re-render without needing to be reattached.
  void _ensureSelectionListenerAttached() {
    if (_selectionListenerAttached) return;
    _selectionListenerAttached = true;
    outputElement.addEventListener(
      'mouseup',
      ((web.Event _) => _handleSelectionChange()).toJS,
    );
  }

  /// Reads the browser's current text selection and, if it's entirely
  /// within one file's diff and spans at least one real (non-removed)
  /// line, shows the floating selection toolbar positioned near it.
  /// Otherwise hides the toolbar. Never calls [_render] -- doing so
  /// would destroy the DOM nodes the live selection is anchored to,
  /// wiping out the very selection this is reacting to.
  void _handleSelectionChange() {
    final selection = web.window.getSelection();
    if (selection == null ||
        selection.isCollapsed ||
        selection.rangeCount == 0) {
      _hideSelectionToolbar();
      return;
    }
    final selectedText = selection.toString().trim();
    if (selectedText.isEmpty) {
      _hideSelectionToolbar();
      return;
    }

    final range = selection.getRangeAt(0);
    final startFile = _filePathFromNode(range.startContainer);
    final endFile = _filePathFromNode(range.endContainer);
    final lineA = _lineNumberFromNode(range.startContainer);
    final lineB = _lineNumberFromNode(range.endContainer);
    if (startFile == null ||
        startFile != endFile ||
        lineA == null ||
        lineB == null) {
      _hideSelectionToolbar();
      return;
    }

    _pendingSelection = (
      filePath: startFile,
      startLine: lineA < lineB ? lineA : lineB,
      endLine: lineA < lineB ? lineB : lineA,
      selectedText: selectedText,
    );
    _showSelectionToolbar(
      range.getBoundingClientRect(),
      isIdentifier: looksLikeIdentifier(selectedText),
    );
  }

  /// A selection endpoint from the Selection API can be a text node (most
  /// common) or an element -- this normalizes either to the element to
  /// start walking up from. `nodeType == ELEMENT_NODE` is the real DOM
  /// way to tell them apart; a Dart `is` check between raw JS interop
  /// types like [web.Node] and [web.Element] doesn't reliably distinguish
  /// them the way a normal Dart type check would.
  web.Element? _startingElementFor(web.Node? node) {
    if (node == null) return null;
    return node.nodeType == web.Node.ELEMENT_NODE
        ? node as web.Element
        : node.parentElement;
  }

  /// Walks up from [node] to the nearest ancestor carrying a real
  /// `data-line` -- a removed diff line has none (it doesn't exist in
  /// the current file), so a selection touching only removed lines
  /// correctly resolves to null here.
  int? _lineNumberFromNode(web.Node? node) {
    web.Element? element = _startingElementFor(node);
    while (element != null) {
      final raw = element.getAttribute('data-line');
      if (raw != null) return int.tryParse(raw);
      element = element.parentElement;
    }
    return null;
  }

  /// Walks up from [node] to the nearest ancestor carrying `data-file`
  /// -- set once per diff block in [_renderSection].
  String? _filePathFromNode(web.Node? node) {
    web.Element? element = _startingElementFor(node);
    while (element != null) {
      final raw = element.getAttribute('data-file');
      if (raw != null) return raw;
      element = element.parentElement;
    }
    return null;
  }

  /// Creates the floating selection toolbar the first time it's needed
  /// and appends it directly to `document.body` -- not inside
  /// [outputElement], so it's never destroyed by a full-page [_render].
  /// Its buttons' click listeners are attached here, once, for the same
  /// reason.
  void _ensureSelectionToolbar() {
    if (_selectionToolbarElement != null) return;
    final toolbar = web.document.createElement('div') as web.HTMLDivElement;
    toolbar.className = 'selection-toolbar';
    _setHtml(
      toolbar,
      '<button class="selection-toolbar-btn" data-selection-action="explain">Explain</button>'
      '<button class="selection-toolbar-btn" data-selection-action="dryrun">Dry run</button>'
      '<button class="selection-toolbar-btn selection-toolbar-usage" data-selection-action="usage">Show usage</button>'
      '<button class="selection-toolbar-btn" data-selection-action="comment">Comment</button>',
    );
    web.document.body?.appendChild(toolbar);

    final explainBtn = toolbar.querySelector(
      '[data-selection-action="explain"]',
    ) as web.HTMLButtonElement;
    final dryRunBtn = toolbar.querySelector(
      '[data-selection-action="dryrun"]',
    ) as web.HTMLButtonElement;
    final usageBtn = toolbar.querySelector(
      '[data-selection-action="usage"]',
    ) as web.HTMLButtonElement;
    final commentBtn = toolbar.querySelector(
      '[data-selection-action="comment"]',
    ) as web.HTMLButtonElement;
    explainBtn.addEventListener(
      'click',
      ((web.Event _) => _actOnSelection(_SelectionAction.explain)).toJS,
    );
    dryRunBtn.addEventListener(
      'click',
      ((web.Event _) => _actOnSelection(_SelectionAction.dryRun)).toJS,
    );
    usageBtn.addEventListener(
      'click',
      ((web.Event _) => _actOnSelection(_SelectionAction.usage)).toJS,
    );
    commentBtn.addEventListener(
      'click',
      ((web.Event _) => _actOnSelection(_SelectionAction.comment)).toJS,
    );

    _selectionToolbarElement = toolbar;
  }

  void _showSelectionToolbar(web.DOMRect rect, {required bool isIdentifier}) {
    _ensureSelectionToolbar();
    final toolbar = _selectionToolbarElement!;
    final usageBtn = toolbar.querySelector('.selection-toolbar-usage');
    if (usageBtn != null) {
      (usageBtn as web.HTMLElement).style.display = isIdentifier
          ? 'inline-flex'
          : 'none';
    }
    toolbar.style
      ..display = 'flex'
      ..left = '${rect.left}px'
      ..top = '${rect.bottom + 6}px';
  }

  void _hideSelectionToolbar() {
    _pendingSelection = null;
    _selectionToolbarElement?.style.display = 'none';
  }

  /// Runs whatever the reviewer just clicked in the selection toolbar.
  /// "Explain" and "Show usage" both fire their request immediately;
  /// "Dry run" only opens the panel's sample-input form -- the actual
  /// simulation waits for an explicit "Run" or "Generate sample data"
  /// click (see [_runDryRun]), since unlike the other two, it depends on
  /// input the reviewer hasn't provided yet. Clears the browser's visual
  /// selection either way, since it's now been acted on.
  ///
  /// "Comment" is handled separately from the other three: those open a
  /// panel keyed by the selected range, rendered at the end of the file
  /// (see `_renderOpenSelectionPanelsForFile`); a comment instead opens a
  /// compose box keyed by file+line, rendered inline right next to that
  /// line (see `_renderInlineCommentsForLine`) -- the same place an
  /// already-posted thread on that line shows up.
  void _actOnSelection(_SelectionAction action) {
    final pending = _pendingSelection;
    if (pending == null) return;
    _hideSelectionToolbar();
    web.window.getSelection()?.removeAllRanges();

    if (action == _SelectionAction.comment) {
      final lineKey = _commentLineKey(pending.filePath, pending.endLine);
      _commentComposeOpenKeys.add(lineKey);
      _commentComposeTargetsByKey[lineKey] = (
        filePath: pending.filePath,
        line: pending.endLine,
      );
      _render();
      _highlightDiffLine(pending.filePath, pending.endLine);
      return;
    }

    final key = _selectionKey(
      pending.filePath,
      pending.startLine,
      pending.endLine,
    );
    _explainTargetsByKey[key] = (
      filePath: pending.filePath,
      startLine: pending.startLine,
      endLine: pending.endLine,
    );
    _openExplainSectionIds.add(key);
    switch (action) {
      case _SelectionAction.explain:
        unawaited(
          _fetchExplanation(
            key,
            filePath: pending.filePath,
            startLine: pending.startLine,
            endLine: pending.endLine,
          ),
        );
      case _SelectionAction.usage:
        unawaited(_fetchUsage(key, variableName: pending.selectedText));
      case _SelectionAction.dryRun:
        _dryRunRequestedKeys.add(key);
      case _SelectionAction.comment:
        break; // Handled above, before this switch.
    }
    _render();
    _scrollToPanel(key);
  }

  /// Scrolls a just-opened selection panel into view -- it's rendered at
  /// the end of its file's whole diff block (see
  /// `_renderOpenSelectionPanelsForFile`), which for a large file can be
  /// well below the current scroll position. Without this, the panel
  /// still renders correctly (even the loading state, immediately), but
  /// a reviewer who doesn't happen to scroll down sees no visible change
  /// at all -- found live, this is exactly what made "Show usage" look
  /// like it wasn't doing anything.
  void _scrollToPanel(String key) {
    final panel = outputElement.querySelector(
      '[data-panel-key="${_cssEscape(key)}"]',
    ) as web.HTMLElement?;
    panel?.scrollIntoView(
      web.ScrollIntoViewOptions(behavior: 'smooth', block: 'nearest'),
    );
  }

  /// Whether [filePath] has any chance of resolving real content --
  /// false for a file removed in this PR (no content exists for it at
  /// the PR's head commit, so there's nothing to explain). Checked
  /// before showing the "Explain" button at all, rather than showing a
  /// button that's guaranteed to fail: found live, a reviewer clicking
  /// "Explain" on a removed file's section got a generic error with no
  /// real network request ever happening (nothing to resolve), which
  /// looked like a broken backend rather than what it actually was.
  ///
  /// Best-effort, not a guarantee either way: an unrecognized file path
  /// (shouldn't happen, but shouldn't block the button if it does) and a
  /// public-repo file with a raw content URL that later 404s both fall
  /// through to the normal fetch-time error instead.
  bool _hasResolvableContent(String filePath) {
    for (final file in _files) {
      if (file.path == filePath) {
        return file.rawContent != null || file.rawContentUrl != null;
      }
    }
    return true;
  }

  /// Fetches (or re-fetches, for a variable-trace follow-up) an
  /// explanation. Not tied to a pre-existing [Section] -- [key] is
  /// whatever the caller wants to store the result under (a section id
  /// for the per-section "Explain" button, or a synthetic
  /// `file:start:end` key for an ad-hoc text-selection request), and
  /// [filePath]/[startLine]/[endLine] name exactly what to explain.
  /// Resolves that file's content lazily -- only when a reviewer
  /// actually asks, never up front for every file, per this feature's
  /// on-demand-only rule.
  Future<void> _fetchExplanation(
    String key, {
    required String filePath,
    required int startLine,
    required int endLine,
  }) async {
    _explainTargetsByKey[key] = (
      filePath: filePath,
      startLine: startLine,
      endLine: endLine,
    );
    _explainLoadingSectionIds.add(key);
    _explainErrorsBySectionId.remove(key);
    _renderPreservingScroll();

    try {
      final file = _files.firstWhere(
        (f) => f.path == filePath,
        orElse: () => throw StateError('file not found'),
      );
      final content = await resolveRawContent(file);
      if (content == null) {
        throw const ExplainBlockUnavailable(
          'This file\'s content could not be loaded.',
        );
      }
      final result = await _explainBlockClient.explain(
        filePath: filePath,
        content: content,
        startLine: startLine,
        endLine: endLine,
      );
      _explainResultsBySectionId[key] = result;
    } on ExplainBlockUnavailable catch (e) {
      _explainErrorsBySectionId[key] = e.message;
    } catch (_) {
      _explainErrorsBySectionId[key] =
          'Could not get an explanation right now.';
    } finally {
      _explainLoadingSectionIds.remove(key);
      _renderPreservingScroll();
    }
  }

  /// Finds and explains every real place [variableName] is used across
  /// the whole PR, under [key] (a section id or synthetic selection key --
  /// same scheme [_fetchExplanation] uses). The search itself
  /// ([findUsages]) is a plain deterministic text match, not an LLM call,
  /// so an empty result short-circuits before ever reaching the network --
  /// there's nothing for the LLM to explain, and every LLM call spends
  /// real, scarce quota (Gemini's free tier caps at 20 requests/day).
  Future<void> _fetchUsage(String key, {required String variableName}) async {
    _usageVariableByKey[key] = variableName;
    _usageLoadingKeys.add(key);
    _usageErrorsByKey.remove(key);
    _renderPreservingScroll();

    try {
      final matches = findUsages(
        variableName: variableName,
        sections: _sections,
        diffTextBySectionId: _diffTextBySectionId,
      );
      if (matches.isEmpty) {
        _usageResultsByKey[key] = UsageResult(
          variableName: variableName,
          usages: const [],
          flowSummary: '',
        );
        return;
      }
      final result = await _findUsageClient.findUsage(
        variableName: variableName,
        matches: matches,
      );
      _usageResultsByKey[key] = result;
    } on FindUsageUnavailable catch (e) {
      _usageErrorsByKey[key] = e.message;
    } catch (_) {
      _usageErrorsByKey[key] = 'Could not find usages right now.';
    } finally {
      _usageLoadingKeys.remove(key);
      _renderPreservingScroll();
    }
  }

  /// Starts a dry-run simulation for [key] -- looks up what it's actually
  /// about via [_explainTargetsByKey] (set once, the moment the panel was
  /// opened, regardless of which action first opened it), records
  /// [inputsText] so a later retry can reuse it, and kicks off the fetch.
  /// Does nothing if [key] isn't a real open panel, which shouldn't
  /// happen but guards against a stale button reference.
  void _runDryRun(String key, {String? inputsText}) {
    final target = _explainTargetsByKey[key];
    if (target == null) return;
    _dryRunInputsTextByKey[key] = inputsText;
    unawaited(
      _fetchDryRun(
        key,
        filePath: target.filePath,
        startLine: target.startLine,
        endLine: target.endLine,
        inputsText: inputsText,
      ),
    );
  }

  Future<void> _fetchDryRun(
    String key, {
    required String filePath,
    required int startLine,
    required int endLine,
    String? inputsText,
  }) async {
    _dryRunLoadingKeys.add(key);
    _dryRunErrorsByKey.remove(key);
    _renderPreservingScroll();

    try {
      final file = _files.firstWhere(
        (f) => f.path == filePath,
        orElse: () => throw StateError('file not found'),
      );
      final content = await resolveRawContent(file);
      if (content == null) {
        throw const DryRunUnavailable(
          'This file\'s content could not be loaded.',
        );
      }
      final result = await _dryRunClient.dryRun(
        filePath: filePath,
        content: content,
        startLine: startLine,
        endLine: endLine,
        inputsText: inputsText,
      );
      _dryRunResultsByKey[key] = result;
      _dryRunStepIndexByKey[key] = 0;
    } on DryRunUnavailable catch (e) {
      _dryRunErrorsByKey[key] = e.message;
    } catch (_) {
      _dryRunErrorsByKey[key] = 'Could not run a simulation right now.';
    } finally {
      _dryRunLoadingKeys.remove(key);
      _renderPreservingScroll();
    }
  }

  /// Moves the currently-shown step of an already-fetched dry run by
  /// [delta] (+1/-1 for Next/Prev) -- never re-fetches, just changes
  /// which pre-computed step is displayed, then highlights that step's
  /// real line the same way a "show usage" result does.
  void _stepDryRun(String key, int delta) {
    final result = _dryRunResultsByKey[key];
    if (result == null || result.steps.isEmpty) return;
    final current = _dryRunStepIndexByKey[key] ?? 0;
    final next = (current + delta).clamp(0, result.steps.length - 1);
    if (next == current) return;
    _dryRunStepIndexByKey[key] = next;
    final target = _explainTargetsByKey[key];
    _renderPreservingScroll();
    if (target != null) {
      _highlightDiffLine(target.filePath, result.steps[next].line);
    }
  }

  /// Clears an already-fetched dry-run result for [key] so the
  /// sample-input form reappears -- lets a reviewer try different inputs
  /// without losing their place elsewhere on the page.
  void _resetDryRun(String key) {
    _dryRunResultsByKey.remove(key);
    _dryRunStepIndexByKey.remove(key);
    _render();
  }

  /// Wires the segmented queue filters and the empty-state reset button.
  void _attachFilterListeners() {
    final filterButtons = outputElement.querySelectorAll('button[data-filter]');
    for (var i = 0; i < filterButtons.length; i++) {
      final button = filterButtons.item(i) as web.HTMLButtonElement;
      final filterValue = button.getAttribute('data-filter')!;
      button.addEventListener(
        'click',
        ((web.Event _) {
          _agentContextFilter = AgentContextFilterDetails.fromValue(
            filterValue,
          );
          _closeOpenDrawerIfNowFiltered();
          _render();
        }).toJS,
      );
    }
  }

  void _attachWorkspaceTabListeners() {
    final buttons = outputElement.querySelectorAll('button[data-review-tab]');
    for (var i = 0; i < buttons.length; i++) {
      final button = buttons.item(i) as web.HTMLButtonElement;
      final tab = ReviewWorkspaceTabDetails.fromValue(
        button.getAttribute('data-review-tab') ?? '',
      );
      button.addEventListener(
        'click',
        ((web.Event _) => _showWorkspaceTab(tab)).toJS,
      );
      button.addEventListener(
        'keydown',
        ((web.Event event) {
          final keyboardEvent = event as web.KeyboardEvent;
          if (keyboardEvent.key != 'ArrowLeft' &&
              keyboardEvent.key != 'ArrowRight') {
            return;
          }
          keyboardEvent.preventDefault();
          final delta = keyboardEvent.key == 'ArrowRight' ? 1 : -1;
          final next = (i + delta + buttons.length) % buttons.length;
          (buttons.item(next) as web.HTMLButtonElement).click();
        }).toJS,
      );
    }

    final fileButtons = outputElement.querySelectorAll(
      'button[data-open-review-file]',
    );
    for (var i = 0; i < fileButtons.length; i++) {
      final button = fileButtons.item(i) as web.HTMLButtonElement;
      button.addEventListener(
        'click',
        ((web.Event _) {
          final fileIndex = int.tryParse(
            button.getAttribute('data-open-review-file') ?? '',
          );
          if (fileIndex == null) return;
          _showWorkspaceTab(ReviewWorkspaceTab.files);
          _scrollToReviewFile(fileIndex);
        }).toJS,
      );
    }
  }

  void _showWorkspaceTab(ReviewWorkspaceTab tab) {
    _workspaceTab = tab;
    final panels = outputElement.querySelectorAll('[data-review-panel]');
    for (var i = 0; i < panels.length; i++) {
      final panel = panels.item(i) as web.HTMLElement;
      panel.hidden =
          (panel.getAttribute('data-review-panel') != tab.value).toJS;
    }
    final buttons = outputElement.querySelectorAll('button[data-review-tab]');
    for (var i = 0; i < buttons.length; i++) {
      final button = buttons.item(i) as web.HTMLButtonElement;
      final selected = button.getAttribute('data-review-tab') == tab.value;
      button.classList.toggle('review-workspace-tab-active', selected);
      button.setAttribute('aria-selected', '$selected');
      button.tabIndex = selected ? 0 : -1;
    }
    final workspace =
        outputElement.querySelector('.review-workspace') as web.HTMLElement?;
    if (workspace != null) workspace.scrollTop = 0;
  }

  void _scrollToReviewFile(int fileIndex) {
    _activeFileIndex = fileIndex;
    final fileLinks = outputElement.querySelectorAll('a.file-nav-item');
    for (var i = 0; i < fileLinks.length; i++) {
      final link = fileLinks.item(i) as web.HTMLAnchorElement;
      link.classList.toggle(
        'file-nav-item-active',
        link.getAttribute('data-file-index') == '$fileIndex',
      );
    }
    web.window.requestAnimationFrame(
      ((num _) {
        final target = outputElement.querySelector(
          '#${_fileAnchorId(fileIndex)}',
        );
        target?.scrollIntoView(
          web.ScrollIntoViewOptions(
            behavior: 'instant',
            block: 'start',
            inline: 'nearest',
          ),
        );
      }).toJS,
    );
  }

  void _refreshReviewIntelligenceSurfaces() {
    final snapshot = _pullRequestSnapshot;
    if (snapshot == null) return;
    outputElement.querySelector('#review-pr-title')?.textContent =
        snapshot.pullRequest.title;
    outputElement.querySelector('[data-tab-count="discussion"]')?.textContent =
        '${snapshot.reviews.length + snapshot.requestedReviewers.length}';
    outputElement.querySelector('[data-tab-count="validation"]')?.textContent =
        '${snapshot.gates.length}';
    final discussion = outputElement.querySelector('#review-panel-discussion');
    final validation = outputElement.querySelector('#review-panel-validation');
    if (discussion != null) {
      _setHtml(discussion as web.HTMLElement, _renderDiscussionContent());
    }
    if (validation != null) {
      _setHtml(validation as web.HTMLElement, _renderValidationContent());
    }
  }

  /// Closes the open agent-context drawer if the section it belongs to
  /// no longer matches the current filters -- otherwise a drawer could
  /// stay open for a section that just disappeared from the visible list.
  void _closeOpenDrawerIfNowFiltered() {
    final openSectionId = _openAgentContextSectionId;
    if (openSectionId == null) return;
    final openContext = _agentContextBySectionId[openSectionId];
    final stillMatches = matchesAgentContextFilter(
      openContext,
      _agentContextFilter,
    );
    if (!stillMatches) {
      _openAgentContextSectionId = null;
    }
  }

  /// Wires the account footer's sign-out action when a reviewer is present.
  void _attachReviewerAccountListeners() {
    final button = outputElement.querySelector('button.sign-out-btn');
    if (button == null) return;
    button.addEventListener(
      'click',
      ((web.Event _) {
        _signOut();
      }).toJS,
    );
  }

  /// Keeps the sidebar selection aligned with the file nearest the viewport.
  void _attachFileTrackingListeners() {
    final scrollSurface = outputElement.querySelector('.review-workspace');
    if (scrollSurface == null) return;

    final links = outputElement.querySelectorAll('a.file-nav-item');

    void setActiveFile(int nextIndex) {
      _activeFileIndex = nextIndex;
      for (var i = 0; i < links.length; i++) {
        final link = links.item(i) as web.HTMLElement;
        final isActive = link.getAttribute('data-file-index') == '$nextIndex';
        link.classList.toggle('file-nav-item-active', isActive);
      }
    }

    void updateActiveFile() {
      final fileBlocks = outputElement.querySelectorAll('.file-block');
      if (fileBlocks.length == 0) return;
      final mainTop = scrollSurface.getBoundingClientRect().top;
      final atBottom =
          scrollSurface.scrollTop + scrollSurface.clientHeight >=
          scrollSurface.scrollHeight - 2;
      var nextIndex =
          int.tryParse(
            (fileBlocks.item(0) as web.HTMLElement).id.replaceFirst(
              'file-',
              '',
            ),
          ) ??
          _activeFileIndex;
      for (var i = 0; i < fileBlocks.length; i++) {
        final block = fileBlocks.item(i) as web.HTMLElement;
        final hasReachedActivationLine =
            block.getBoundingClientRect().top <= mainTop + 120;
        if (!hasReachedActivationLine && !atBottom) break;
        nextIndex =
            int.tryParse(block.id.replaceFirst('file-', '')) ?? nextIndex;
      }
      if (nextIndex == _activeFileIndex) return;
      setActiveFile(nextIndex);
    }

    int? navigationTargetIndex;
    for (var i = 0; i < links.length; i++) {
      final link = links.item(i) as web.HTMLAnchorElement;
      link.addEventListener(
        'click',
        ((web.Event event) {
          final fileIndex = int.tryParse(
            link.getAttribute('data-file-index') ?? '',
          );
          if (fileIndex == null) return;
          final target = outputElement.querySelector(
            '#${_fileAnchorId(fileIndex)}',
          );
          if (target == null) return;

          event.preventDefault();
          _showWorkspaceTab(ReviewWorkspaceTab.files);
          navigationTargetIndex = fileIndex;
          setActiveFile(fileIndex);
          target.scrollIntoView(
            web.ScrollIntoViewOptions(
              behavior: 'instant',
              block: 'start',
              inline: 'nearest',
            ),
          );
          web.window.history.replaceState(
            null,
            '',
            '#${_fileAnchorId(fileIndex)}',
          );
        }).toJS,
      );
    }

    void releaseNavigationTarget() {
      navigationTargetIndex = null;
    }

    for (final eventName in ['wheel', 'touchstart', 'pointerdown']) {
      scrollSurface.addEventListener(
        eventName,
        ((web.Event _) {
          releaseNavigationTarget();
        }).toJS,
      );
    }

    var trackingFramePending = false;
    void scheduleActiveFileUpdate() {
      if (trackingFramePending) return;
      trackingFramePending = true;
      web.window.requestAnimationFrame(
        ((num _) {
          trackingFramePending = false;
          final navigationTarget = navigationTargetIndex;
          if (navigationTarget != null) {
            setActiveFile(navigationTarget);
            return;
          }
          updateActiveFile();
        }).toJS,
      );
    }

    scrollSurface.addEventListener(
      'scroll',
      ((web.Event _) {
        scheduleActiveFileUpdate();
      }).toJS,
    );
  }

  /// Clears the local reviewer session and returns to the sign-in screen.
  Future<void> _signOut() async {
    _accountError = null;
    final button = outputElement.querySelector(
      'button.sign-out-btn',
    ) as web.HTMLButtonElement?;
    button?.disabled = true;

    try {
      await signOutOfSapphireAI();
      _sections = [];
      _diffTextBySectionId.clear();
      _agentContextBySectionId.clear();
      _renderSignInPrompt();
    } catch (error) {
      _accountError = 'Could not sign out. Please try again.';
      web.console.error('Failed to sign out: $error'.toJS);
      _render();
    }
  }

  /// Updates one review decision and persists it for real PRs.
  void _setStatus(String sectionId, ReviewStatus status) {
    final section = _sections.firstWhere((s) => s.id == sectionId);
    section.status = status;
    _render(); // update the UI immediately, don't wait on the network round-trip

    if (!persistReviewState) return;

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
  /// Renders diff text with every real (non-removed) line wrapped in its
  /// own element carrying the line number it actually has in the file's
  /// current (head) version -- [startLine] is this chunk's first line
  /// number, exactly as GitHub's own hunk header reports it (see
  /// `diff.dart`, which reads the same `@@ ... +c,d @@` value). This is
  /// what lets a reviewer's raw text selection inside this element get
  /// mapped back to real line numbers (see `_attachSelectionListener`),
  /// the same numbers `explain-block` already expects.
  ///
  /// A removed line has no line number in the current file -- it's still
  /// shown, just without a `data-line`, so a selection touching only
  /// removed lines has nothing to anchor an on-demand action to.
  /// [filePath] is only needed to look up whether any line in this diff
  /// has a real comment thread (or an open compose box) attached to it --
  /// when one does, the run of same-colored lines is split right after
  /// that line so the thread can render as its own block in between (see
  /// [_renderInlineCommentsForLine]), the same way GitHub's own diff view
  /// breaks up a hunk around an inline comment.
  /// [interactive] (default true) controls whether lines get a real
  /// `data-line` anchor and inline comment threads at all -- turned off
  /// for a read-only copy of a diff rendered somewhere *other* than its
  /// one real place in the Files tab (see "Walk me through this PR"'s
  /// per-feature diff, `_renderNarrateFeatureCard`), so the same line
  /// doesn't end up with two live `data-line`/comment-thread elements in
  /// the DOM at once -- selection, Show usage, and inline comments all
  /// stay anchored to the Files tab's one real copy.
  String _renderDiffLines(
    String diffText,
    int startLine,
    String filePath, {
    bool interactive = true,
  }) {
    final lines = diffText.split('\n');
    final buffer = StringBuffer();
    String? currentClass;
    final currentEntries = <String>[];
    var lineNumber = startLine;

    void flushGroup() {
      if (currentClass == null || currentEntries.isEmpty) return;
      buffer.write('<div class="$currentClass">');
      buffer.write(currentEntries.join('\n'));
      buffer.write('</div>');
      currentEntries.clear();
    }

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final isHeaderLine = i == 0; // the "@@ ... @@" line itself
      final cssClass = isHeaderLine
          ? 'diff-header'
          : line.startsWith('+')
          ? 'diff-added'
          : line.startsWith('-')
          ? 'diff-removed'
          : 'diff-context';

      if (cssClass != currentClass) {
        flushGroup();
        currentClass = cssClass;
      }

      if (isHeaderLine || cssClass == 'diff-removed' || !interactive) {
        currentEntries.add(
          '<span class="diff-line">${_escapeHtml(line)}</span>',
        );
        if (!isHeaderLine && cssClass != 'diff-removed') lineNumber++;
        continue;
      }
      currentEntries.add(
        '<span class="diff-line" data-line="$lineNumber">${_escapeHtml(line)}</span>',
      );
      final inlineComments = _renderInlineCommentsForLine(filePath, lineNumber);
      if (inlineComments.isNotEmpty) {
        flushGroup();
        buffer.write(inlineComments);
      }
      lineNumber++;
    }
    flushGroup();

    return buffer.toString();
  }

  /// A stable key for an ad-hoc text-selection explain request, distinct
  /// from a real [Section.id] by its `sel:` prefix -- lets rendering and
  /// click handlers tell the two kinds of key apart without needing a
  /// separate parallel set of state for selections.
  String _selectionKey(String filePath, int startLine, int endLine) =>
      'sel:$filePath|$startLine|$endLine';

  /// A stable key for one diff line's "start a new inline comment" compose
  /// box -- keyed by file+line rather than a range, since a real GitHub
  /// inline comment attaches to exactly one line.
  String _commentLineKey(String filePath, int line) => 'line:$filePath|$line';

  PullRequestCommentThread? _threadById(String threadId) {
    for (final thread in _commentThreads) {
      if (thread.id == threadId) return thread;
    }
    return null;
  }

  /// Renders every real inline comment thread already posted on
  /// [filePath]:[line], plus a compose box if the reviewer just opened one
  /// there via the selection toolbar's Comment button -- both live right
  /// next to that exact diff line (see [_renderDiffLines]), not tucked
  /// away at the end of the file the way Explain/Show usage panels are.
  /// Returns an empty string when there's nothing to show here at all, so
  /// most lines cost nothing extra to render.
  String _renderInlineCommentsForLine(String filePath, int line) {
    final threads = _commentThreads
        .where(
          (thread) =>
              thread.kind == PullRequestCommentKind.inline &&
              thread.filePath == filePath &&
              thread.line == line,
        )
        .toList();
    final composeKey = _commentLineKey(filePath, line);
    final composeOpen = _commentComposeOpenKeys.contains(composeKey);
    if (threads.isEmpty && !composeOpen) return '';

    final buffer = StringBuffer('<div class="inline-comment-thread-list">');
    for (final thread in threads) {
      buffer.write(_renderCommentThread(thread));
    }
    if (composeOpen) {
      buffer.write(
        _renderCommentComposeBox(composeKey, filePath: filePath, line: line),
      );
    }
    buffer.writeln('</div>');
    return buffer.toString();
  }

  /// One inline comment thread: the opening comment, every reply under
  /// it, and (when applicable) a resolve/reopen toggle and a reply box.
  String _renderCommentThread(PullRequestCommentThread thread) {
    final buffer = StringBuffer(
      '<div class="comment-thread${thread.resolved == true ? ' comment-thread-resolved' : ''}" '
      'data-thread-id="${_escapeHtml(thread.id)}">',
    );
    buffer.write(
      _renderOneComment(
        thread.author,
        thread.body,
        thread.createdAt,
        thread.url,
      ),
    );
    for (final reply in thread.replies) {
      buffer.write(
        '<div class="comment-reply">'
        '${_renderOneComment(reply.author, reply.body, reply.createdAt, reply.url)}'
        '</div>',
      );
    }

    buffer.write('<div class="comment-thread-actions">');
    if (thread.canToggleResolved) {
      final resolving = _resolvingThreadIds.contains(thread.id);
      buffer.write(
        '<button class="comment-resolve-toggle" data-thread-id="${_escapeHtml(thread.id)}" '
        'data-resolved="${thread.resolved == true}" ${resolving ? 'disabled' : ''}>'
        '${resolving ? 'Working…' : (thread.resolved == true ? 'Reopen' : 'Resolve')}</button>',
      );
      if (thread.resolved == true && thread.resolvedBy != null) {
        buffer.write(
          '<small class="comment-resolved-by">Resolved by ${_escapeHtml(thread.resolvedBy!)}</small>',
        );
      }
    }
    final replyTargetCommentId = thread.replyTargetCommentId;
    if (replyTargetCommentId != null) {
      final replyOpen = _openReplyThreadIds.contains(thread.id);
      buffer.write(
        '<button class="comment-reply-toggle" data-thread-id="${_escapeHtml(thread.id)}">'
        '${replyOpen ? 'Cancel reply' : 'Reply'}</button>',
      );
      if (replyOpen) {
        final posting = _replyPostingThreadIds.contains(thread.id);
        final error = _replyErrorsByThreadId[thread.id];
        buffer.write('<div class="comment-reply-box">');
        if (error != null) {
          buffer.write('<p class="comment-error">${_escapeHtml(error)}</p>');
        }
        buffer.write(
          '<textarea class="comment-reply-input" data-thread-id="${_escapeHtml(thread.id)}" '
          'rows="2" placeholder="Reply…"></textarea>'
          '<button class="comment-reply-submit" data-thread-id="${_escapeHtml(thread.id)}" '
          'data-comment-id="$replyTargetCommentId" ${posting ? 'disabled' : ''}>'
          '${posting ? 'Posting…' : 'Reply'}</button>',
        );
        buffer.write('</div>');
      }
    }
    buffer.write('</div>'); // comment-thread-actions
    buffer.write('</div>'); // comment-thread
    return buffer.toString();
  }

  /// One comment or reply's author line, body, and a link back to the
  /// real comment on GitHub -- shared by every place a single comment
  /// renders (an inline thread's opening comment, its replies, and a
  /// general PR comment in the Discussion tab).
  String _renderOneComment(
    PullRequestCommentAuthor author,
    String body,
    DateTime createdAt,
    String url,
  ) =>
      '<div class="comment-item">${_reviewerAvatar(author.login, author.avatarUrl)}'
      '<div><span>${_escapeHtml(author.login)}</span>'
      '<small>${_relativeTime(createdAt)}</small>'
      '<p>${_escapeHtml(body)}</p></div>'
      '<a class="comment-github-link" href="${_escapeHtml(url)}" target="_blank" '
      'rel="noopener" title="View on GitHub">↗</a></div>';

  /// The textarea + Comment/Cancel buttons for starting a brand new
  /// inline comment on [filePath]:[line], opened via the selection
  /// toolbar's Comment button (see [_actOnSelection]).
  String _renderCommentComposeBox(
    String key, {
    required String filePath,
    required int line,
  }) {
    final posting = _commentPostingKeys.contains(key);
    final error = _commentPostErrorsByKey[key];
    final buffer = StringBuffer(
      '<div class="comment-compose" data-compose-key="${_escapeHtml(key)}">',
    );
    if (error != null) {
      buffer.write('<p class="comment-error">${_escapeHtml(error)}</p>');
    }
    buffer.write(
      '<textarea class="comment-compose-input" data-compose-key="${_escapeHtml(key)}" '
      'rows="2" placeholder="Leave a comment on this line…"></textarea>'
      '<div class="comment-compose-actions">'
      '<button class="comment-compose-cancel" data-compose-key="${_escapeHtml(key)}">Cancel</button>'
      '<button class="comment-compose-submit" data-compose-key="${_escapeHtml(key)}" ${posting ? 'disabled' : ''}>'
      '${posting ? 'Posting…' : 'Comment'}</button>'
      '</div></div>',
    );
    return buffer.toString();
  }

  /// Renders every currently-open selection-based explain panel that
  /// belongs to [filePath] -- placed at the end of that file's block, so
  /// each one appears near the relevant diff without needing exact
  /// pixel-level positioning against wherever the original selection was.
  String _renderOpenSelectionPanelsForFile(String filePath) {
    final buffer = StringBuffer();
    for (final key in _openExplainSectionIds) {
      if (!key.startsWith('sel:')) continue;
      final target = _explainTargetsByKey[key];
      if (target == null || target.filePath != filePath) continue;
      final label = target.startLine == target.endLine
          ? '${_basename(filePath)}:${target.startLine}'
          : '${_basename(filePath)}:${target.startLine}-${target.endLine}';
      buffer.write(_renderExplainPanel(key, headerLabel: label));
    }
    return buffer.toString();
  }

  /// Renders the on-demand explain/usage panel for one [key] -- the
  /// "explain this block" result (loading/error/explanation) if any was
  /// requested for this key, followed independently by the "show usage"
  /// result (loading/error/usages) if any was requested for it -- either,
  /// both, or neither can be present at once, since a reviewer can ask
  /// for just one (e.g. clicking "Show usage" directly in the selection
  /// toolbar never requests an explanation at all). [headerLabel], when
  /// given (the ad-hoc text-selection case), names what this panel is
  /// about (e.g. "checkout.dart:42-48") -- the per-section button doesn't
  /// need this, since the section itself is already visually anchored
  /// where this panel appears.
  /// A private, per-reviewer note on one section -- visible only to
  /// whoever wrote it, never anyone else (see `reviewer_notes`' row-level
  /// security). Just a textarea and a Save button: no AI, no other
  /// reviewer can ever see or react to it, so there's nothing here beyond
  /// "write something down for yourself, get it back next time."
  String _renderNoteEditor(String sectionId) {
    final saving = _noteSavingSectionIds.contains(sectionId);
    final error = _noteSaveErrorsBySectionId[sectionId];
    final existing = _reviewerNotesBySectionId[sectionId] ?? '';
    final buffer = StringBuffer(
      '<div class="note-editor" data-note-section-id="${_escapeHtml(sectionId)}">',
    );
    if (error != null) {
      buffer.write('<p class="comment-error">${_escapeHtml(error)}</p>');
    }
    buffer.write(
      '<textarea class="note-editor-input" data-note-section-id="${_escapeHtml(sectionId)}" '
      'rows="3" placeholder="Only you can see this note…">${_escapeHtml(existing)}</textarea>'
      '<div class="note-editor-actions">'
      '<button class="note-editor-save" data-note-section-id="${_escapeHtml(sectionId)}" ${saving ? 'disabled' : ''}>'
      '${saving ? 'Saving…' : 'Save'}</button>'
      '</div></div>',
    );
    return buffer.toString();
  }

  String _renderExplainPanel(String key, {String? headerLabel}) {
    final buffer = StringBuffer(
      '<div class="explain-panel" data-panel-key="${_escapeHtml(key)}">',
    );
    if (headerLabel != null) {
      buffer.writeln(
        '<div class="explain-panel-header">'
        '<span>${_escapeHtml(headerLabel)}</span>'
        '<button class="explain-panel-close" data-explain-section-id="$key">&times;</button>'
        '</div>',
      );
    }

    if (_explainLoadingSectionIds.contains(key)) {
      buffer.writeln(
        '<div class="explain-loading"><span class="spinner-small"></span>Explaining…</div>',
      );
    } else {
      final error = _explainErrorsBySectionId[key];
      final result = _explainResultsBySectionId[key];
      if (error != null) {
        buffer.writeln(
          '<p class="explain-error">${_escapeHtml(error)} '
          '<button class="explain-retry" data-explain-section-id="$key">Try again</button></p>',
        );
      } else if (result != null) {
        buffer.write(_renderExplainResult(key, result));
      }
    }

    buffer.write(_renderUsageResult(key));
    buffer.write(_renderDryRunResult(key));

    buffer.writeln('</div>');
    return buffer.toString();
  }

  /// The explanation half of [_renderExplainPanel]: risk badge, the plain
  /// explanation text, and (if any) clickable chips for each variable the
  /// model flagged as worth digging into further -- clicking one runs the
  /// separate "show usage" search for that name, rendered by
  /// [_renderUsageResult] under this same panel.
  String _renderExplainResult(String key, ExplainBlockResult result) {
    final buffer = StringBuffer();
    final risk = result.risk;
    if (risk != null) {
      buffer.writeln(
        '<div class="explain-risk explain-risk-${risk.level.name}">'
        '<span class="explain-risk-badge">${_riskLabel(risk.level)}</span>'
        '<span class="explain-risk-reason">${_escapeHtml(risk.reason)}</span>'
        '</div>',
      );
    }
    buffer.writeln(
      '<p class="explain-text">${_escapeHtml(result.explanation)}</p>',
    );
    if (result.notableVariables.isNotEmpty) {
      buffer.writeln('<div class="explain-variables"><span>Show usage:</span>');
      for (final variable in result.notableVariables) {
        final active = _usageVariableByKey[key] == variable;
        buffer.writeln(
          '<button class="explain-usage-chip${active ? ' explain-usage-chip-active' : ''}" '
          'data-explain-section-id="$key" data-variable-name="${_escapeHtml(variable)}">'
          '${_escapeHtml(variable)}</button>',
        );
      }
      buffer.writeln('</div>');
    }
    return buffer.toString();
  }

  /// The "show usage" half of [_renderExplainPanel]: a loading state, an
  /// error with retry, or the list of real usages (each clickable to jump
  /// to and highlight that exact line) plus the flow summary. Empty (no
  /// output at all) if nothing has been requested for [key] yet.
  String _renderUsageResult(String key) {
    final buffer = StringBuffer();

    if (_usageLoadingKeys.contains(key)) {
      buffer.writeln(
        '<div class="explain-loading usage-loading"><span class="spinner-small"></span>Finding usages…</div>',
      );
      return buffer.toString();
    }

    final error = _usageErrorsByKey[key];
    if (error != null) {
      buffer.writeln(
        '<p class="explain-error usage-error">${_escapeHtml(error)} '
        '<button class="usage-retry" data-explain-section-id="$key">Try again</button></p>',
      );
      return buffer.toString();
    }

    final result = _usageResultsByKey[key];
    if (result == null) return buffer.toString();

    buffer.writeln(
      '<div class="usage-panel"><h4>Where `${_escapeHtml(result.variableName)}` is used</h4>',
    );
    if (result.usages.isEmpty) {
      buffer.writeln(
        '<p class="usage-empty">No other real usages found in this PR\'s changed files.</p>',
      );
    } else {
      buffer.writeln('<ul class="usage-list">');
      for (final usage in result.usages) {
        buffer.writeln(
          '<li><button class="usage-jump" data-usage-file="${_escapeHtml(usage.filePath)}" '
          'data-usage-line="${usage.line}">${_escapeHtml(_basename(usage.filePath))}:${usage.line}</button> '
          '<span class="usage-note">${_escapeHtml(usage.note)}</span></li>',
        );
      }
      buffer.writeln('</ul>');
      if (result.flowSummary.isNotEmpty) {
        buffer.writeln(
          '<p class="usage-flow-summary">${_escapeHtml(result.flowSummary)}</p>',
        );
      }
    }
    buffer.writeln('</div>');
    return buffer.toString();
  }

  /// The "dry run" half of [_renderExplainPanel]: nothing at all unless
  /// this key's panel was opened via the "Dry run" toolbar action; then a
  /// loading state, an error with retry, the sample-input form (before a
  /// simulation has been run), or the current step of an already-fetched
  /// simulation with Prev/Next/Edit-inputs controls. Every simulated
  /// result is explicitly labeled as such -- this is the model narrating
  /// plausible behavior, not real code execution.
  String _renderDryRunResult(String key) {
    if (!_dryRunRequestedKeys.contains(key)) return '';
    final buffer = StringBuffer('<div class="dryrun-panel">');
    buffer.writeln(
      '<h4>Dry run <span class="dryrun-simulated-tag">simulated, not real execution</span></h4>',
    );

    if (_dryRunLoadingKeys.contains(key)) {
      buffer.writeln(
        '<div class="explain-loading dryrun-loading"><span class="spinner-small"></span>Simulating…</div>',
      );
      buffer.writeln('</div>');
      return buffer.toString();
    }

    final error = _dryRunErrorsByKey[key];
    if (error != null) {
      buffer.writeln(
        '<p class="explain-error dryrun-error">${_escapeHtml(error)} '
        '<button class="dryrun-retry" data-dryrun-key="$key">Try again</button></p>',
      );
      buffer.writeln('</div>');
      return buffer.toString();
    }

    final result = _dryRunResultsByKey[key];
    if (result == null) {
      buffer.writeln(
        '<div class="dryrun-input-row">'
        '<input type="text" class="dryrun-input" data-dryrun-key="$key" '
        'placeholder="e.g. amount = &#39;12.50&#39;, count = 3 (optional)">'
        '<button class="dryrun-run-btn" data-dryrun-key="$key">Run</button>'
        '<button class="dryrun-generate-btn" data-dryrun-key="$key">Generate sample data</button>'
        '</div>',
      );
      buffer.writeln('</div>');
      return buffer.toString();
    }

    if (result.inputs.isNotEmpty) {
      buffer.writeln(
        '<p class="dryrun-inputs-used">Using: ${result.inputs.map((i) => '<code>${_escapeHtml(i.name)} = ${_escapeHtml(i.value)}</code>').join(', ')}</p>',
      );
    }

    if (result.steps.isEmpty) {
      buffer.writeln(
        '<p class="usage-empty">The simulation didn\'t produce any steps.</p>',
      );
    } else {
      final stepIndex = (_dryRunStepIndexByKey[key] ?? 0).clamp(
        0,
        result.steps.length - 1,
      );
      final step = result.steps[stepIndex];
      buffer.writeln(
        '<div class="dryrun-step">'
        '<div class="dryrun-step-meta">Step ${stepIndex + 1} of ${result.steps.length} — line ${step.line}</div>'
        '<p class="dryrun-step-note">${_escapeHtml(step.note)}</p>',
      );
      if (step.variables.isNotEmpty) {
        buffer.writeln('<ul class="dryrun-vars">');
        for (final variable in step.variables) {
          buffer.writeln(
            '<li><code>${_escapeHtml(variable.name)}</code> = ${_escapeHtml(variable.value)}</li>',
          );
        }
        buffer.writeln('</ul>');
      }
      buffer.writeln('</div>');
      buffer.writeln(
        '<div class="dryrun-nav">'
        '<button class="dryrun-prev" data-dryrun-key="$key"${stepIndex == 0 ? ' disabled' : ''}>← Prev</button>'
        '<button class="dryrun-next" data-dryrun-key="$key"${stepIndex == result.steps.length - 1 ? ' disabled' : ''}>Next →</button>'
        '<button class="dryrun-reset" data-dryrun-key="$key">Edit inputs</button>'
        '</div>',
      );
    }

    buffer.writeln('</div>');
    return buffer.toString();
  }

  String _riskLabel(RiskLevel level) => switch (level) {
    RiskLevel.low => 'Low risk',
    RiskLevel.medium => 'Medium risk',
    RiskLevel.high => 'High risk',
  };

  /// The last path segment of a file path, e.g. "review_page.dart" for
  /// "lib/review_page.dart" -- used to keep related-section chips short.
  String _basename(String filePath) {
    final slash = filePath.lastIndexOf('/');
    return slash == -1 ? filePath : filePath.substring(slash + 1);
  }

  String _escapeHtml(String text) => text
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');
}
