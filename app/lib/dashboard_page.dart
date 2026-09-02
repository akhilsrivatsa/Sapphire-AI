import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'adapters/code_host.dart';
import 'adapters/github_adapter.dart';
import 'adapters/github_app_pull_request_feed.dart';
import 'auth.dart';
import 'app_router.dart';
import 'brand.dart';
import 'github_workspace.dart';
import 'navigation_routes.dart';
import 'reviewer_identity.dart';
import 'repository_search.dart';
import 'supabase_client.dart';
import 'trial_entitlement.dart';
import 'user_profile.dart';
import 'user_profile_data.dart';
import 'workspace_scope.dart';

/// Sets an element's HTML content. Duplicated from `review_page.dart`
/// rather than shared -- see that file for why (`.toJS` interop detail,
/// small enough not to be worth a shared module yet).
void _setHtml(web.HTMLElement element, String html) {
  element.innerHTML = html.toJS;
}

/// Which subset of open pull requests the dashboard is currently showing.
/// Filtering happens against data already fetched --
/// switching the filter never re-fetches from GitHub.
enum _PrFilter {
  all('All'),
  needsReview('Needs your review'),
  submitted('Submitted by you');

  final String label;
  const _PrFilter(this.label);
}

enum _FeedSource {
  publicGitHub('Public API'),
  githubApp('GitHub App');

  final String label;
  const _FeedSource(this.label);
}

class _RepositoryChoice {
  final String owner;
  final String name;
  final String accessLabel;
  final bool isExternal;

  const _RepositoryChoice({
    required this.owner,
    required this.name,
    required this.accessLabel,
    this.isExternal = false,
  });

  String get slug => '$owner/$name';
  String get searchText => '$owner $name $accessLabel'.toLowerCase();
  String get initial => name.isEmpty ? '?' : name.substring(0, 1).toUpperCase();
}

/// Shows open pull requests from one repository, one account, or every
/// authorized GitHub App installation. The concrete repository in the URL is
/// retained as a public-repository fallback and as the review target.
class DashboardPage {
  final String owner;
  final String repo;
  final web.HTMLElement outputElement;
  final PullRequestFeed publicFeed;
  final PullRequestFeed privateFeed;
  final GitHubWorkspaceClient workspaceClient;
  final bool previewMode;
  final WorkspaceScope workspaceScope;
  final String? workspaceOwner;

  List<PullRequestSummary> _pullRequests = [];
  GitHubWorkspace? _workspace;
  String? _username;
  String? _profileWarning;
  UserProfile? _profile;
  String? _workspaceWarning;
  TrialEntitlement? _entitlement;
  bool _workspaceReconnectRequired = false;
  _PrFilter _filter = _PrFilter.all;
  _FeedSource _feedSource = _FeedSource.publicGitHub;

  DashboardPage({
    required this.owner,
    required this.repo,
    required this.outputElement,
    this.previewMode = false,
    this.workspaceScope = WorkspaceScope.repository,
    this.workspaceOwner,
    PullRequestFeed? publicFeed,
    PullRequestFeed? privateFeed,
    GitHubWorkspaceClient? workspaceClient,
  }) : publicFeed = publicFeed ?? GitHubAdapter(),
       privateFeed = privateFeed ?? GitHubAppPullRequestFeed(),
       workspaceClient = workspaceClient ?? const GitHubWorkspaceClient();

  /// Handles a returning sign-in redirect if there is one, then either
  /// shows a sign-in prompt or loads and renders the PR list.
  Future<void> load() async {
    _profile = cachedCurrentUserProfile;
    _entitlement = cachedTrialEntitlement;
    _workspace = cachedGitHubWorkspace;
    if (_workspace != null &&
        _entitlement?.isActiveAt(DateTime.now()) == true &&
        _selectWorkspacePullRequests()) {
      _feedSource = _FeedSource.githubApp;
      _render();
    } else {
      _renderLoadingShell();
    }

    if (!previewMode) {
      if (supabase.auth.currentSession == null) {
        _renderSignInPrompt();
        return;
      }

      final profileLoad = syncCurrentUserProfile();
      final entitlementLoad = loadTrialEntitlement();
      try {
        _profile = await profileLoad;
      } catch (error) {
        _profileWarning = 'Account profile sync is temporarily unavailable.';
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
          '<div class="sign-in-card"><h1>Trial status unavailable</h1><p>SapphireAI could not verify this workspace right now.</p><a class="button-link" href="/">Return to workspace</a></div>',
        );
        return;
      }

      final metadata = supabase.auth.currentUser?.userMetadata;
      _username =
          (metadata?['user_name'] ?? metadata?['preferred_username'])
              as String?;
      if (_username == null) {
        _renderCentered(
          '<p class="error">Could not read your GitHub username from sign-in. Try signing in again.</p>',
        );
        return;
      }

      try {
        _workspace = await workspaceClient.fetch();
        _username = _workspace!.viewerLogin;
        if (_workspace!.warnings.isNotEmpty) {
          final count = _workspace!.warnings.length;
          _workspaceWarning =
              '$count ${count == 1 ? 'repository' : 'repositories'} could not be synchronized. The rest of the queue is current.';
        }
        if (_workspace!.oauthScopeMetadataAvailable &&
            !_workspace!.grantedScopes.contains('read:org')) {
          _workspaceReconnectRequired = true;
          _workspaceWarning =
              'Reconnect GitHub to include private organization memberships.';
        }
      } on GitHubReconnectRequired {
        _workspaceReconnectRequired = true;
        _workspaceWarning = 'Reconnect GitHub to load organizations and installed repositories.';
      } on GitHubWorkspaceUnavailable {
        _workspaceWarning = 'The organization workspace is temporarily unavailable. Showing the selected repository.';
      } on FormatException catch (error) {
        web.console.error('Invalid SapphireAI workspace response: $error'.toJS);
        _workspaceWarning = 'The organization workspace returned invalid data. Showing the selected repository.';
      }
    }

    if (_workspace != null && _selectWorkspacePullRequests()) {
      _feedSource = _FeedSource.githubApp;
      _render();
      return;
    }

    try {
      try {
        _pullRequests = await publicFeed.fetchOpenPullRequests(
          owner: owner,
          repo: repo,
        );
        _feedSource = _FeedSource.publicGitHub;
      } on RepoNotFoundOrPrivate {
        try {
          _pullRequests = await privateFeed.fetchOpenPullRequests(
            owner: owner,
            repo: repo,
          );
          _feedSource = _FeedSource.githubApp;
        } on PrivatePullRequestFeedUnavailable catch (error) {
          _renderPrivateFeedUnavailable(installUrl: error.installUrl);
          return;
        }
      }
    } catch (e) {
      _renderCentered(
        '<p class="error">Failed to load pull requests: ${_escapeHtml(e.toString())}</p>',
      );
      return;
    }

    _render();
  }

  void _renderLoadingShell() {
    _setHtml(outputElement, '''
<div class="dashboard-shell route-dashboard-loading">
  <aside class="dashboard-rail"><div class="dashboard-brand">$sapphireMarkHtml$sapphireBrandLockupHtml</div><nav class="dashboard-rail-nav"><span class="dashboard-rail-label">Workspace</span><span class="route-skeleton route-skeleton-nav"></span><span class="route-skeleton route-skeleton-nav route-skeleton-short"></span></nav><div class="route-bootstrap-account"><span class="route-skeleton route-skeleton-avatar"></span><span class="route-skeleton route-skeleton-account"></span></div></aside>
  <main class="dashboard-main"><header class="dashboard-topbar"><div class="dashboard-breadcrumb"><span>Workspace</span><i></i><strong>Review queue</strong></div><span class="dashboard-source"><i></i>Syncing</span></header><div class="route-bootstrap-content"><span class="route-skeleton route-skeleton-kicker"></span><span class="route-skeleton route-skeleton-title"></span><span class="route-skeleton route-skeleton-copy"></span><div class="route-skeleton-panel"><span class="route-skeleton route-skeleton-row"></span><span class="route-skeleton route-skeleton-row"></span><span class="route-skeleton route-skeleton-row"></span></div></div></main>
</div>
''');
  }

  void _renderCentered(String innerHtml) {
    _setHtml(outputElement, '<div class="centered-screen">$innerHtml</div>');
  }

  void _renderTrialExpired() {
    _renderCentered(
      '<div class="sign-in-card"><span class="auth-kicker"><i></i>Trial complete</span><h1>Your SapphireAI trial has ended</h1><p>Your GitHub data remains in GitHub. Team access is not enabled for this account.</p><a class="button-link" href="/">Return to workspace</a></div>',
    );
  }

  void _renderSignInPrompt() {
    _setHtml(
      outputElement,
      '<div class="centered-screen auth-screen">'
      '<div class="auth-brand">'
      '$sapphireMarkHtml'
      '$sapphireBrandLockupHtml'
      '</div>'
      '<div class="sign-in-card">'
      '<span class="auth-kicker"><i></i>Pull request dashboard</span>'
      '<h1>Review with your GitHub identity</h1>'
      '<p class="auth-intro">Sign in or create a SapphireAI account with GitHub. New accounts are provisioned automatically.</p>'
      '<div class="auth-review-target">'
      '<span>Repository</span>'
      '<strong>${_escapeHtml('$owner/$repo')}</strong>'
      '</div>'
      '${_repositoryPickerHtml(compact: true)}'
      '<button id="sign-in-btn">Continue with GitHub</button>'
      '<p id="auth-error" class="auth-error" role="alert"></p>'
      '<div class="auth-permission-note">'
      '<span class="auth-permission-dot"></span>'
      '<span><strong>Identity and organizations</strong>No repository contents requested</span>'
      '</div>'
      '</div>'
      '</div>',
    );
    final button =
        outputElement.querySelector('#sign-in-btn') as web.HTMLButtonElement;
    button.addEventListener(
      'click',
      ((web.Event _) {
        unawaited(_startGitHubSignIn(button));
      }).toJS,
    );
    _attachRepositoryPicker();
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

  String? get _effectiveWorkspaceOwner {
    final workspace = _workspace;
    if (workspace == null || workspace.accounts.isEmpty) return null;
    final requested = workspaceOwner?.trim();
    if (requested != null &&
        workspace.accounts.any(
          (account) => account.login.toLowerCase() == requested.toLowerCase(),
        )) {
      return workspace.accounts
          .firstWhere(
            (account) => account.login.toLowerCase() == requested.toLowerCase(),
          )
          .login;
    }
    return workspace.accounts.first.login;
  }

  GitHubWorkspaceAccount? get _activeWorkspaceAccount {
    final workspace = _workspace;
    final selectedOwner = _effectiveWorkspaceOwner;
    if (workspace == null ||
        workspaceScope != WorkspaceScope.owner ||
        selectedOwner == null) {
      return null;
    }
    for (final account in workspace.accounts) {
      if (account.login.toLowerCase() == selectedOwner.toLowerCase()) {
        return account;
      }
    }
    return null;
  }

  bool _selectWorkspacePullRequests() {
    final workspace = _workspace;
    if (workspace == null) return false;

    switch (workspaceScope) {
      case WorkspaceScope.all:
        _pullRequests = List.of(workspace.pullRequests);
        return true;
      case WorkspaceScope.owner:
        final selectedOwner = _effectiveWorkspaceOwner;
        if (selectedOwner == null) {
          _pullRequests = [];
          return true;
        }
        _pullRequests = workspace.pullRequests
            .where(
              (pr) =>
                  pr.repositoryOwner?.toLowerCase() ==
                  selectedOwner.toLowerCase(),
            )
            .toList();
        return true;
      case WorkspaceScope.repository:
        final repositoryIsInstalled = workspace.repositories.any(
          (repository) =>
              repository.owner.toLowerCase() == owner.toLowerCase() &&
              repository.name.toLowerCase() == repo.toLowerCase(),
        );
        if (!repositoryIsInstalled) return false;
        _pullRequests = workspace.pullRequests
            .where(
              (pr) =>
                  pr.repositoryOwner?.toLowerCase() == owner.toLowerCase() &&
                  pr.repositoryName?.toLowerCase() == repo.toLowerCase(),
            )
            .toList();
        return true;
    }
  }

  String get _scopeTitle => switch (workspaceScope) {
    WorkspaceScope.all => 'All accessible repositories',
    WorkspaceScope.owner => _effectiveWorkspaceOwner ?? owner,
    WorkspaceScope.repository => '$owner/$repo',
  };

  int get _visibleRepositoryCount => switch (workspaceScope) {
    WorkspaceScope.repository => 1,
    WorkspaceScope.owner =>
      _workspace?.repositories
              .where(
                (repository) =>
                    repository.owner.toLowerCase() ==
                    _effectiveWorkspaceOwner?.toLowerCase(),
              )
              .length ??
          1,
    WorkspaceScope.all => _workspace?.repositories.length ?? 1,
  };

  String get _repositoryCountText =>
      '$_visibleRepositoryCount ${_visibleRepositoryCount == 1 ? 'repository' : 'repositories'}';

  /// Every pull request matching the currently selected filter, already
  /// sorted newest-updated first (the order [fetchOpenPullRequests]
  /// returned them in).
  List<PullRequestSummary> get _visiblePullRequests {
    switch (_filter) {
      case _PrFilter.all:
        return _pullRequests;
      case _PrFilter.needsReview:
        return _pullRequests
            .where((pr) => pr.needsReviewFrom(_username))
            .toList();
      case _PrFilter.submitted:
        return _pullRequests
            .where(
              (pr) => pr.authorLogin.toLowerCase() == _username?.toLowerCase(),
            )
            .toList();
    }
  }

  void _render() {
    final user = supabase.auth.currentUser;
    final identity = _dashboardIdentity(user);
    final buffer = StringBuffer();
    buffer.writeln('<div class="dashboard-shell">');
    _writeDashboardRail(buffer, identity);
    buffer.writeln('<main class="dashboard-main">');
    _writeDashboardTopbar(buffer);
    buffer.writeln('<div class="dashboard-workspace">');

    buffer.writeln('<section class="dashboard-heading">');
    buffer.writeln('<div>');
    buffer.writeln(
      '<span class="review-eyebrow">Pull request dashboard</span>',
    );
    buffer.writeln('<h1>Review queue</h1>');
    buffer.writeln(
      '<p class="dashboard-heading-copy">${_escapeHtml(_scopeTitle)} &middot; $_repositoryCountText &middot; ${_pullRequests.length} open changes</p>',
    );
    buffer.writeln('</div>');
    buffer.writeln(
      _workspace == null
          ? _repositoryPickerHtml()
          : _workspacePickerHtml(_workspace!),
    );
    buffer.writeln('</section>');

    if (_profileWarning != null) {
      buffer.writeln(
        '<p class="account-warning" role="status">${_escapeHtml(_profileWarning!)}</p>',
      );
    }
    if (_workspaceWarning != null) {
      final reconnectAction = _workspaceReconnectRequired
          ? '<button id="workspace-reconnect" type="button">Reconnect GitHub</button>'
          : '';
      buffer.writeln(
        '<div class="workspace-warning" role="status"><span>${_escapeHtml(_workspaceWarning!)}</span>$reconnectAction</div>',
      );
    }
    final activeAccount = _activeWorkspaceAccount;
    if (activeAccount != null && !activeAccount.installed) {
      final hasPublicRepositories = activeAccount.repositoryCount > 0;
      final isShared =
          activeAccount.accessKind == GitHubWorkspaceAccountAccess.shared;
      final message = isShared
          ? '${activeAccount.repositoryCount} public repositories shared from ${activeAccount.login} are available. The repository owner must connect SapphireAI before private repositories can be synchronized.'
          : hasPublicRepositories
          ? '${activeAccount.repositoryCount} public repositories are available for ${activeAccount.login}. Install the GitHub App to include private repositories and full review context.'
          : 'SapphireAI is not installed for ${activeAccount.login}. Connect the GitHub App to load its private repositories and pull requests.';
      final action = hasPublicRepositories
          ? 'Enable private repos'
          : 'Connect GitHub App';
      buffer.writeln(
        '<div class="workspace-warning" role="status">'
        '<span>${_escapeHtml(message)}</span>'
        '${isShared ? '' : '<a class="workspace-warning-action" href="${_escapeHtml(_workspace!.installUrl)}" target="_blank" rel="noopener">$action</a>'}'
        '</div>',
      );
    }

    buffer.writeln(
      '<section class="dashboard-branch-entry" aria-label="Recently pushed branches">'
      '<span class="dashboard-branch-glyph" aria-hidden="true"><i></i><i></i><i></i></span>'
      '<div><strong>Recently pushed branches</strong>'
      '<small>Continue new work before it becomes a pull request.</small></div>'
      '<span class="backend-data-pill">Needs backend data</span>'
      '</section>',
    );

    final contributors = _pullRequests.map((pr) => pr.authorLogin).toSet();
    final reviewRequests = _pullRequests.fold<int>(
      0,
      (total, pr) => total + pr.requestedReviewerLogins.length,
    );
    final latestActivity = _pullRequests.isEmpty
        ? 'No activity'
        : _timeAgo(_pullRequests.first.updatedAt);
    buffer.writeln(
      '<section class="dashboard-metrics" aria-label="Queue overview">'
      '${_metricHtml('Open changes', '${_pullRequests.length}', 'In the current scope')}'
      '${_metricHtml('Contributors', '${contributors.length}', 'With active work')}'
      '${_metricHtml('Review requests', '$reviewRequests', 'Across open changes')}'
      '${_metricHtml('Latest activity', latestActivity, 'GitHub synchronized')}'
      '</section>',
    );

    buffer.writeln('<div class="dashboard-queue-toolbar">');
    if (!previewMode) {
      buffer.writeln('<div class="dashboard-filters">');
      for (final filter in _PrFilter.values) {
        final activeClass = filter == _filter ? 'dashboard-filter-active' : '';
        buffer.writeln(
          '<button class="dashboard-filter $activeClass" data-filter="${filter.name}">${filter.label}</button>',
        );
      }
      buffer.writeln('</div>');
    } else {
      buffer.writeln(
        '<span class="dashboard-preview-note">Preview mode uses the live public queue</span>',
      );
    }
    buffer.writeln('<div class="dashboard-queue-tools">');
    buffer.writeln(
      '<label class="dashboard-pr-search" for="dashboard-pr-search-input">'
      '<span aria-hidden="true"></span><input id="dashboard-pr-search-input" type="search" '
      'autocomplete="off" placeholder="Search pull requests"></label>',
    );
    buffer.writeln('<span class="dashboard-sort">Recent activity</span>');
    buffer.writeln('</div>');
    buffer.writeln('</div>');

    final visible = _visiblePullRequests;
    buffer.writeln('<section class="dashboard-queue">');
    buffer.writeln('<div class="dashboard-queue-heading">');
    buffer.writeln(
      '<div><span class="dashboard-section-kicker">Active work</span>',
    );
    buffer.writeln('<h2>Pull requests</h2></div>');
    buffer.writeln(
      '<span id="dashboard-queue-count" class="dashboard-queue-count">${visible.length} open across $_repositoryCountText</span>',
    );
    buffer.writeln('</div>');
    if (visible.isEmpty) {
      buffer.writeln(
        '<p class="dashboard-empty">${_escapeHtml(_emptyTextFor(_filter))}</p>',
      );
    } else {
      buffer.writeln('<div class="pr-list">');
      for (final pr in visible) {
        final prOwner = pr.repositoryOwner ?? owner;
        final prRepo = pr.repositoryName ?? repo;
        final target = reviewRoute(
          current: Uri.base,
          owner: prOwner,
          repo: prRepo,
          prNumber: pr.number,
          previewMode: previewMode,
          returnScope: workspaceScope.name,
          returnOwner: _effectiveWorkspaceOwner,
        );
        final reviewerCount = pr.requestedReviewerLogins.length;
        final reviewState = _reviewStateLabel(pr);
        final reviewStateClass = _reviewStateClass(pr);
        buffer.writeln(
          '<a class="pr-list-item" data-pr-search="${_escapeHtml('${pr.title} ${pr.authorLogin} $prOwner $prRepo ${pr.number}'.toLowerCase())}" href="${_escapeHtml(target.toString())}">'
          '<span class="pr-list-glyph" aria-hidden="true"><i></i></span>'
          '<span class="pr-list-body">'
          '<span class="pr-list-title-row">'
          '<span class="pr-list-number">#${pr.number}</span>'
          '<span class="pr-list-title">${_escapeHtml(pr.title)}</span>'
          '</span>'
          '<span class="pr-list-meta">'
          '<span class="pr-author-avatar">${_escapeHtml(_avatarInitial(pr.authorLogin))}</span>'
          '<span>${_escapeHtml(pr.authorLogin)}</span>'
          '${workspaceScope == WorkspaceScope.repository ? '' : '<i></i><span class="pr-repository">${_escapeHtml('$prOwner/$prRepo')}</span>'}'
          '<i></i>'
          '<span>${_escapeHtml(_reviewActivityLabel(pr, reviewerCount))}</span>'
          '<i></i>'
          '<span>Updated ${_timeAgo(pr.updatedAt)}</span>'
          '</span>'
          '</span>'
          '<span class="pr-list-trailing">'
          '<span class="pr-list-status $reviewStateClass">$reviewState</span>'
          '<span class="pr-list-open" aria-hidden="true">&rarr;</span>'
          '</span>'
          '</a>',
        );
      }
      buffer.writeln('</div>');
      buffer.writeln(
        '<p id="dashboard-search-empty" class="dashboard-empty dashboard-search-empty" hidden>No pull requests match this search.</p>',
      );
    }

    buffer.writeln('</section>');
    buffer.writeln('</div></main></div>');
    _setHtml(outputElement, buffer.toString());
    _attachFilterListeners();
    _attachQueueSearch();
    _attachRepositoryPicker();
    _attachWorkspacePicker();
    _attachWorkspaceReconnect();
    _attachSignOutListener();
  }

  void _renderPrivateFeedUnavailable({String? installUrl}) {
    final user = supabase.auth.currentUser;
    final identity = _dashboardIdentity(user);
    final buffer = StringBuffer('<div class="dashboard-shell">');
    _writeDashboardRail(buffer, identity);
    buffer.writeln('<main class="dashboard-main">');
    _writeDashboardTopbar(buffer, feedPending: true);
    buffer.writeln('<div class="dashboard-workspace">');
    buffer.writeln('<section class="dashboard-heading">');
    buffer.writeln('<div>');
    buffer.writeln(
      '<span class="review-eyebrow">Pull request dashboard</span>',
    );
    buffer.writeln('<h1>Review queue</h1>');
    buffer.writeln(
      '<p class="dashboard-heading-copy">Connect this repository to bring its private review queue into SapphireAI.</p>',
    );
    buffer.writeln('</div>');
    buffer.writeln(
      _workspace == null
          ? _repositoryPickerHtml()
          : _workspacePickerHtml(_workspace!),
    );
    buffer.writeln('</section>');
    final heading = installUrl == null
        ? 'Repository queue is not connected'
        : 'Install SapphireAI for this repository';
    final detail = installUrl == null
        ? 'GitHub\'s public API cannot access this repository. If it is private, individual pull request links can still work through the existing GitHub App, and this queue will activate when the private PR feed endpoint is deployed.'
        : 'The private pull request queue needs GitHub App access to this repository.';
    final action = installUrl == null
        ? ''
        : '<a class="dashboard-feed-action" href="${_escapeHtml(installUrl)}" target="_blank" rel="noopener">Install GitHub App</a>';
    buffer.writeln(
      '<section class="dashboard-feed-state">'
      '<span class="review-eyebrow">Backend connection required</span>'
      '<h2>$heading</h2>'
      '<p>$detail</p>'
      '$action'
      '</section>',
    );
    buffer.writeln('</div></main></div>');
    _setHtml(outputElement, buffer.toString());
    _attachRepositoryPicker();
    _attachWorkspacePicker();
    _attachWorkspaceReconnect();
    _attachSignOutListener();
  }

  void _writeDashboardRail(StringBuffer buffer, ReviewerIdentity? identity) {
    final queueRoute = previewMode
        ? dashboardRoute(
            current: Uri.base,
            owner: owner,
            repo: repo,
            previewMode: true,
          )
        : workspaceDashboardRoute(
            current: Uri.base,
            owner: owner,
            repo: repo,
            scope: workspaceScope.name,
            workspaceOwner: _effectiveWorkspaceOwner,
          );
    buffer.writeln('<aside class="dashboard-rail">');
    buffer.writeln('<div class="dashboard-brand">');
    buffer.writeln(sapphireMarkHtml);
    buffer.writeln(sapphireBrandLockupHtml);
    buffer.writeln('</div>');
    buffer.writeln('<nav class="dashboard-rail-nav" aria-label="Workspace">');
    buffer.writeln('<span class="dashboard-rail-label">Workspace</span>');
    buffer.writeln(
      '<a class="dashboard-rail-link dashboard-rail-link-active" href="${_escapeHtml(queueRoute.toString())}">'
      '<span class="dashboard-rail-icon" aria-hidden="true"><i></i><i></i><i></i></span>'
      '<span>Review queue</span>'
      '<strong>${_pullRequests.length}</strong>'
      '</a>',
    );
    buffer.writeln(
      '<span class="dashboard-rail-label dashboard-rail-label-secondary">Intelligence</span>',
    );
    buffer.writeln(
      '<span class="dashboard-rail-link dashboard-rail-link-planned" aria-disabled="true">'
      '<span class="dashboard-rail-icon dashboard-rail-icon-branches" aria-hidden="true"><i></i><i></i><i></i></span>'
      '<span>Branches</span><small>Needs data</small></span>',
    );
    buffer.writeln(
      '<span class="dashboard-rail-link dashboard-rail-link-planned" aria-disabled="true">'
      '<span class="dashboard-rail-icon dashboard-rail-icon-agent" aria-hidden="true"><i></i><i></i><i></i></span>'
      '<span>Agent sessions</span><small>Needs data</small></span>',
    );
    buffer.writeln(
      '<span class="dashboard-rail-link dashboard-rail-link-planned" aria-disabled="true">'
      '<span class="dashboard-rail-icon dashboard-rail-icon-tests" aria-hidden="true"><i></i><i></i><i></i></span>'
      '<span>Test insights</span><small>Needs data</small></span>',
    );
    if (identity != null) {
      buffer.writeln(
        '<a class="dashboard-rail-link" href="${_escapeHtml(profileRoute(current: Uri.base).toString())}">'
        '<span class="profile-rail-icon" aria-hidden="true"><i></i></span>'
        '<span>Profile</span>'
        '</a>',
      );
    }
    buffer.writeln('</nav>');
    buffer.writeln('<div class="dashboard-rail-repo">');
    buffer.writeln('<span class="dashboard-rail-label">Current scope</span>');
    buffer.writeln(
      '<strong>${_escapeHtml(_scopeTitle)}</strong><small>$_repositoryCountText</small>',
    );
    buffer.writeln(
      '<span class="dashboard-rail-live"><i></i>Live connection</span>',
    );
    buffer.writeln('</div>');
    buffer.writeln('<div class="dashboard-account">');
    if (identity == null) {
      buffer.writeln('<span>Mode</span>');
      buffer.writeln('<strong>Local preview</strong>');
    } else {
      buffer.writeln(
        '<a class="dashboard-account-profile" href="${_escapeHtml(profileRoute(current: Uri.base).toString())}">',
      );
      buffer.writeln('<span>Reviewer</span>');
      buffer.writeln('<strong>${_escapeHtml(identity.displayName)}</strong>');
      if (_entitlement != null) {
        buffer.writeln(
          '<small class="trial-access-label">${_escapeHtml(_trialAccessLabel)}</small>',
        );
      }
      buffer.writeln('</a>');
      buffer.writeln(
        '<button id="dashboard-sign-out" aria-label="Sign out ${_escapeHtml(identity.displayName)}">Sign out</button>',
      );
    }
    buffer.writeln('</div></aside>');
  }

  String get _trialAccessLabel {
    final entitlement = _entitlement;
    if (entitlement == null) return '';
    if (entitlement.isPaid) return 'Team plan';
    return '${entitlement.daysRemainingAt(DateTime.now())} days left in trial';
  }

  ReviewerIdentity? _dashboardIdentity(dynamic user) {
    if (user == null) return null;
    final profile = _profile;
    if (profile == null) {
      return ReviewerIdentity.fromMetadata(
        metadata: user.userMetadata,
        email: user.email,
      );
    }
    return ReviewerIdentity.fromProfile(profile);
  }

  void _writeDashboardTopbar(StringBuffer buffer, {bool feedPending = false}) {
    final sourceLabel = feedPending ? 'Connection required' : _feedSource.label;
    final sourceClass = feedPending ? ' dashboard-source-pending' : '';
    buffer.writeln('<header class="dashboard-topbar">');
    buffer.writeln(
      '<div class="dashboard-breadcrumb"><span>Workspace</span><i></i><strong>Review queue</strong></div>',
    );
    buffer.writeln(
      '<span class="dashboard-source$sourceClass"><i></i>Live GitHub <b>$sourceLabel</b></span>',
    );
    buffer.writeln('</header>');
  }

  String _metricHtml(String label, String value, String detail) =>
      '<div class="dashboard-metric">'
      '<span>$label</span><strong>${_escapeHtml(value)}</strong><small>$detail</small>'
      '</div>';

  String _avatarInitial(String login) {
    final trimmed = login.trim();
    return trimmed.isEmpty ? '?' : trimmed.substring(0, 1).toUpperCase();
  }

  String _reviewerLabel(int count) => switch (count) {
    0 => 'No reviewers assigned',
    1 => '1 reviewer requested',
    _ => '$count reviewers requested',
  };

  String _reviewActivityLabel(PullRequestSummary pr, int reviewerCount) {
    if (!pr.reviewSyncComplete) return 'Review status syncing';
    if (pr.changesRequestedCount > 0) {
      return pr.changesRequestedCount == 1
          ? '1 change request'
          : '${pr.changesRequestedCount} change requests';
    }
    if (pr.needsReviewFrom(_username)) return _reviewerLabel(reviewerCount);
    if (pr.approvalCount > 0) {
      return pr.approvalCount == 1
          ? '1 approval'
          : '${pr.approvalCount} approvals';
    }
    return _reviewerLabel(reviewerCount);
  }

  String _reviewStateLabel(PullRequestSummary pr) {
    if (!pr.reviewSyncComplete) return 'Syncing reviews';
    if (pr.changesRequestedCount > 0) return 'Changes requested';
    if (pr.needsReviewFrom(_username)) return 'Your review requested';
    if (pr.approvalCount > 0) {
      return pr.reviewBy(_username)?.state == 'approved'
          ? 'Approved by you'
          : pr.approvalCount == 1
          ? '1 approval'
          : '${pr.approvalCount} approvals';
    }
    return pr.requestedReviewerLogins.isEmpty
        ? 'Awaiting reviewer'
        : 'Review requested';
  }

  String _reviewStateClass(PullRequestSummary pr) {
    if (!pr.reviewSyncComplete) return 'pr-status-syncing';
    if (pr.changesRequestedCount > 0) return 'pr-status-changes';
    if (pr.needsReviewFrom(_username)) return 'pr-status-requested';
    if (pr.approvalCount > 0) return 'pr-status-approved';
    return pr.requestedReviewerLogins.isEmpty
        ? 'pr-status-unassigned'
        : 'pr-status-requested';
  }

  String _repositoryPickerHtml({bool compact = false}) {
    final compactClass = compact ? ' repository-picker-compact' : '';
    return '<form class="repository-picker$compactClass" id="repository-picker">'
        '<label for="repository-slug">Repository</label>'
        '<div class="repository-input-shell"><span class="repository-input-glyph" aria-hidden="true"><i></i></span>'
        '<input id="repository-slug" name="repository" value="${_escapeHtml('$owner/$repo')}" '
        'autocomplete="off" spellcheck="false" aria-describedby="repository-error"></div>'
        '<button type="submit"><span>Load queue</span><i aria-hidden="true">&rarr;</i></button>'
        '<span id="repository-error" class="repository-error" role="alert"></span>'
        '</form>';
  }

  String _workspacePickerHtml(GitHubWorkspace workspace) {
    final buffer = StringBuffer('<div class="workspace-picker">');
    buffer.writeln('<span class="workspace-picker-label">Queue scope</span>');
    buffer.writeln('<div class="workspace-scope-links">');
    final allRoute = workspaceDashboardRoute(
      current: Uri.base,
      owner: owner,
      repo: repo,
      scope: WorkspaceScope.all.name,
    );
    final allActive = workspaceScope == WorkspaceScope.all
        ? ' workspace-scope-active'
        : '';
    buffer.writeln(
      '<a class="workspace-scope-link$allActive" href="${_escapeHtml(allRoute.toString())}">All accessible <strong>${workspace.repositories.length}</strong></a>',
    );
    for (final account in workspace.accounts) {
      final route = workspaceDashboardRoute(
        current: Uri.base,
        owner: owner,
        repo: repo,
        scope: WorkspaceScope.owner.name,
        workspaceOwner: account.login,
      );
      final active =
          workspaceScope == WorkspaceScope.owner &&
              _effectiveWorkspaceOwner?.toLowerCase() ==
                  account.login.toLowerCase()
          ? ' workspace-scope-active'
          : '';
      final accessClass = account.hasRepositoryAccess
          ? ''
          : ' workspace-scope-unavailable';
      final accountCount = account.hasRepositoryAccess
          ? '${account.repositoryCount}'
          : 'Connect';
      buffer.writeln(
        '<a class="workspace-scope-link$active$accessClass" href="${_escapeHtml(route.toString())}">${_escapeHtml(account.login)} <strong>$accountCount</strong></a>',
      );
    }
    buffer.writeln('</div>');
    final choices = <_RepositoryChoice>[];
    final currentRepositoryIsInstalled = workspace.repositories.any(
      (repository) =>
          repository.owner.toLowerCase() == owner.toLowerCase() &&
          repository.name.toLowerCase() == repo.toLowerCase(),
    );
    if (!currentRepositoryIsInstalled) {
      choices.add(
        _RepositoryChoice(
          owner: owner,
          name: repo,
          accessLabel: 'External',
          isExternal: true,
        ),
      );
    }
    for (final repository in workspace.repositories) {
      choices.add(
        _RepositoryChoice(
          owner: repository.owner,
          name: repository.name,
          accessLabel: repository.isPrivate ? 'Private' : 'Public',
        ),
      );
    }
    final selectedChoice = choices.firstWhere(
      (choice) =>
          workspaceScope == WorkspaceScope.repository &&
          choice.owner.toLowerCase() == owner.toLowerCase() &&
          choice.name.toLowerCase() == repo.toLowerCase(),
      orElse: () => choices.first,
    );
    final optionRows = choices.map((choice) {
      final selected = choice.slug == selectedChoice.slug;
      final externalClass = choice.isExternal
          ? ' repository-menu-option-external'
          : '';
      return '<button class="repository-menu-option$externalClass" type="button" role="option" tabindex="-1" aria-selected="$selected" data-repository-option data-repository-slug="${_escapeHtml(choice.slug)}" data-repository-owner="${_escapeHtml(choice.owner)}" data-repository-name="${_escapeHtml(choice.name)}" data-repository-access="${_escapeHtml(choice.accessLabel)}" data-repository-search="${_escapeHtml(choice.searchText)}">'
          '<span class="repository-option-glyph" aria-hidden="true">${_escapeHtml(choice.initial)}</span>'
          '<span class="repository-option-copy"><small>${_escapeHtml(choice.owner)}</small><strong>${_escapeHtml(choice.name)}</strong></span>'
          '<span class="repository-option-access">${_escapeHtml(choice.accessLabel)}</span>'
          '<span class="repository-option-check" aria-hidden="true"></span>'
          '</button>';
    }).join();
    final repositoryNoun = choices.length == 1 ? 'repository' : 'repositories';
    final search = choices.length > 4
        ? '<label class="repository-menu-search"><span class="repository-search-icon" aria-hidden="true"></span><input id="workspace-repository-search" type="search" placeholder="Find a repository" autocomplete="off" aria-label="Find a repository"></label>'
        : '';
    buffer.writeln(
      '<form id="workspace-repository-picker" class="workspace-repository-picker">'
      '<label id="workspace-repository-label" for="workspace-repository-trigger">Repository</label>'
      '<div class="repository-combobox" id="workspace-repository-combobox">'
      '<button id="workspace-repository-trigger" class="repository-combobox-trigger" type="button" aria-haspopup="listbox" aria-expanded="false" aria-controls="workspace-repository-menu">'
      '<span class="repository-trigger-glyph" aria-hidden="true"><i></i></span>'
      '<span class="repository-trigger-copy"><small>${_escapeHtml(selectedChoice.owner)}</small><strong>${_escapeHtml(selectedChoice.name)}</strong></span>'
      '<span class="repository-trigger-meta"><small>${_escapeHtml(selectedChoice.accessLabel)}</small><i aria-hidden="true"></i></span>'
      '</button>'
      '<div id="workspace-repository-menu" class="repository-menu" hidden>'
      '<header><div><span>Choose repository</span><small id="workspace-repository-count" aria-live="polite">${choices.length} $repositoryNoun available</small></div><kbd>ESC</kbd></header>'
      '$search'
      '<div class="repository-menu-options" role="listbox" aria-labelledby="workspace-repository-label">$optionRows</div>'
      '<p id="workspace-repository-empty" class="repository-menu-empty" hidden>No repositories match this search.</p>'
      '</div>'
      '<input id="workspace-repository" name="repository" type="hidden" value="${_escapeHtml(selectedChoice.slug)}">'
      '</div>'
      '<button class="workspace-open-repository" type="submit"><span>Open queue</span><i aria-hidden="true">&rarr;</i></button>'
      '<a class="workspace-manage-access" href="${_escapeHtml(workspace.installUrl)}" target="_blank" rel="noopener">Manage GitHub access</a>'
      '</form></div>',
    );
    return buffer.toString();
  }

  void _attachRepositoryPicker() {
    final form = outputElement.querySelector('#repository-picker');
    final input = outputElement.querySelector(
      '#repository-slug',
    ) as web.HTMLInputElement?;
    final error = outputElement.querySelector('#repository-error');
    if (form == null || input == null || error == null) return;

    form.addEventListener(
      'submit',
      ((web.Event event) {
        event.preventDefault();
        final parts = input.value
            .trim()
            .split('/')
            .where((part) => part.isNotEmpty)
            .toList();
        if (parts.length != 2) {
          error.textContent = 'Use owner/repository.';
          return;
        }
        final target = dashboardRoute(
          current: Uri.base,
          owner: parts[0],
          repo: parts[1],
          previewMode: previewMode,
        );
        navigateTo(target);
      }).toJS,
    );
  }

  void _attachWorkspacePicker() {
    final form = outputElement.querySelector('#workspace-repository-picker');
    final selectedRepository = outputElement.querySelector(
      '#workspace-repository',
    ) as web.HTMLInputElement?;
    final combo = outputElement.querySelector(
      '#workspace-repository-combobox',
    ) as web.HTMLElement?;
    final trigger = outputElement.querySelector(
      '#workspace-repository-trigger',
    ) as web.HTMLButtonElement?;
    final menu = outputElement.querySelector(
      '#workspace-repository-menu',
    ) as web.HTMLElement?;
    final search = outputElement.querySelector(
      '#workspace-repository-search',
    ) as web.HTMLInputElement?;
    final empty = outputElement.querySelector(
      '#workspace-repository-empty',
    ) as web.HTMLElement?;
    final count = outputElement.querySelector(
      '#workspace-repository-count',
    ) as web.HTMLElement?;
    final optionsContainer = outputElement.querySelector(
      '.repository-menu-options',
    ) as web.HTMLElement?;
    if (form == null ||
        selectedRepository == null ||
        combo == null ||
        trigger == null ||
        menu == null) {
      return;
    }

    final options = <web.HTMLButtonElement>[];
    final optionNodes = outputElement.querySelectorAll(
      '[data-repository-option]',
    );
    for (var i = 0; i < optionNodes.length; i++) {
      options.add(optionNodes.item(i) as web.HTMLButtonElement);
    }
    final originalIndexes = <web.HTMLButtonElement, int>{
      for (var i = 0; i < options.length; i++) options[i]: i,
    };

    List<web.HTMLButtonElement> matchingOptions() {
      final query = search?.value.trim() ?? '';
      final matches = <({web.HTMLButtonElement option, int score})>[];
      for (final option in options) {
        final score = repositorySearchScore(
          owner: option.getAttribute('data-repository-owner') ?? '',
          name: option.getAttribute('data-repository-name') ?? '',
          access: option.getAttribute('data-repository-access') ?? '',
          query: query,
        );
        if (score != null) matches.add((option: option, score: score));
      }
      matches.sort((left, right) {
        final scoreOrder = left.score.compareTo(right.score);
        if (scoreOrder != 0) return scoreOrder;
        return originalIndexes[left.option]!.compareTo(
          originalIndexes[right.option]!,
        );
      });
      return matches.map((match) => match.option).toList();
    }

    void updateFilter() {
      final matches = matchingOptions();
      final visibleOptions = matches.toSet();
      final hasQuery = search?.value.trim().isNotEmpty ?? false;
      for (final option in options) {
        option.hidden = (!visibleOptions.contains(option)).toJS;
        option.classList.remove('repository-menu-option-best');
      }
      if (hasQuery && matches.isNotEmpty) {
        matches.first.classList.add('repository-menu-option-best');
      }
      if (optionsContainer != null) {
        for (final option in matches) {
          optionsContainer.appendChild(option);
        }
      }
      if (empty != null) empty.hidden = matches.isNotEmpty.toJS;
      if (count != null) {
        if (hasQuery) {
          count.textContent =
              '${matches.length} ${matches.length == 1 ? 'match' : 'matches'}';
        } else {
          count.textContent =
              '${options.length} ${options.length == 1 ? 'repository' : 'repositories'} available';
        }
      }
    }

    void setOpen(bool open, {bool focusSelected = false}) {
      menu.hidden = (!open).toJS;
      trigger.setAttribute('aria-expanded', '$open');
      combo.classList.toggle('repository-combobox-open', open);
      if (!open) {
        if (search != null) search.value = '';
        updateFilter();
        return;
      }
      if (search != null) {
        search.focus();
      } else if (focusSelected) {
        final selected = options.where(
          (option) => option.getAttribute('aria-selected') == 'true',
        );
        (selected.isEmpty ? options.first : selected.first).focus();
      }
    }

    void selectOption(web.HTMLButtonElement option) {
      final slug = option.getAttribute('data-repository-slug');
      final owner = option.getAttribute('data-repository-owner');
      final name = option.getAttribute('data-repository-name');
      final access = option.getAttribute('data-repository-access');
      if (slug == null || owner == null || name == null || access == null) {
        return;
      }
      selectedRepository.value = slug;
      trigger.querySelector('.repository-trigger-copy small')?.textContent =
          owner;
      trigger.querySelector('.repository-trigger-copy strong')?.textContent =
          name;
      trigger.querySelector('.repository-trigger-meta small')?.textContent =
          access;
      for (final item in options) {
        item.setAttribute('aria-selected', '${identical(item, option)}');
      }
      setOpen(false);
      trigger.focus();
    }

    void focusRelative(web.HTMLButtonElement current, int delta) {
      final matches = matchingOptions();
      if (matches.isEmpty) return;
      final currentIndex = matches.indexOf(current);
      final nextIndex = currentIndex < 0
          ? 0
          : (currentIndex + delta + matches.length) % matches.length;
      matches[nextIndex].focus();
    }

    trigger.addEventListener(
      'click',
      ((web.Event _) {
        final isOpen = trigger.getAttribute('aria-expanded') == 'true';
        setOpen(!isOpen, focusSelected: true);
      }).toJS,
    );
    trigger.addEventListener(
      'keydown',
      ((web.Event event) {
        final keyboardEvent = event as web.KeyboardEvent;
        if (keyboardEvent.key == 'ArrowDown' ||
            keyboardEvent.key == 'ArrowUp') {
          keyboardEvent.preventDefault();
          setOpen(true, focusSelected: true);
        }
      }).toJS,
    );
    for (final option in options) {
      option.addEventListener(
        'click',
        ((web.Event _) => selectOption(option)).toJS,
      );
      option.addEventListener(
        'keydown',
        ((web.Event event) {
          final keyboardEvent = event as web.KeyboardEvent;
          if (keyboardEvent.key == 'ArrowDown') {
            keyboardEvent.preventDefault();
            focusRelative(option, 1);
          } else if (keyboardEvent.key == 'ArrowUp') {
            keyboardEvent.preventDefault();
            focusRelative(option, -1);
          } else if (keyboardEvent.key == 'Escape') {
            keyboardEvent.preventDefault();
            setOpen(false);
            trigger.focus();
          }
        }).toJS,
      );
    }
    search?.addEventListener('input', ((web.Event _) => updateFilter()).toJS);
    search?.addEventListener(
      'keydown',
      ((web.Event event) {
        final keyboardEvent = event as web.KeyboardEvent;
        final matches = matchingOptions();
        if (keyboardEvent.key == 'ArrowDown' && matches.isNotEmpty) {
          keyboardEvent.preventDefault();
          matches.first.focus();
        } else if (keyboardEvent.key == 'Enter' && matches.isNotEmpty) {
          keyboardEvent.preventDefault();
          selectOption(matches.first);
        } else if (keyboardEvent.key == 'Escape') {
          keyboardEvent.preventDefault();
          setOpen(false);
          trigger.focus();
        }
      }).toJS,
    );
    form.addEventListener(
      'focusout',
      ((web.Event _) {
        Timer.run(() {
          final active = web.document.activeElement;
          if (active == null || !combo.contains(active)) setOpen(false);
        });
      }).toJS,
    );

    form.addEventListener(
      'submit',
      ((web.Event event) {
        event.preventDefault();
        final parts = selectedRepository.value.split('/');
        if (parts.length != 2) return;
        navigateTo(
          dashboardRoute(
            current: Uri.base,
            owner: parts[0],
            repo: parts[1],
            previewMode: false,
          ),
        );
      }).toJS,
    );
  }

  void _attachWorkspaceReconnect() {
    final button = outputElement.querySelector(
      '#workspace-reconnect',
    ) as web.HTMLButtonElement?;
    if (button == null) return;
    button.addEventListener(
      'click',
      ((web.Event _) {
        unawaited(_startGitHubSignIn(button));
      }).toJS,
    );
  }

  String _emptyTextFor(_PrFilter filter) => switch (filter) {
    _PrFilter.all => 'No open pull requests here right now.',
    _PrFilter.needsReview => 'Nothing waiting on your review right now.',
    _PrFilter.submitted =>
      "You don't have any open pull requests here right now.",
  };

  /// Wires up the filter tabs. Switching filters only changes which of
  /// the already-fetched pull requests are shown -- no re-fetch.
  void _attachFilterListeners() {
    final buttons = outputElement.querySelectorAll('button.dashboard-filter');
    for (var i = 0; i < buttons.length; i++) {
      final button = buttons.item(i) as web.HTMLButtonElement;
      final filter = _PrFilter.values.byName(
        button.getAttribute('data-filter')!,
      );
      button.addEventListener(
        'click',
        ((web.Event _) {
          _filter = filter;
          _render();
        }).toJS,
      );
    }
  }

  void _attachQueueSearch() {
    final input = outputElement.querySelector(
      '#dashboard-pr-search-input',
    ) as web.HTMLInputElement?;
    if (input == null) return;
    final rows = outputElement.querySelectorAll('[data-pr-search]');
    final empty = outputElement.querySelector(
      '#dashboard-search-empty',
    ) as web.HTMLElement?;
    final count = outputElement.querySelector('#dashboard-queue-count');

    void update() {
      final query = input.value.trim().toLowerCase();
      var matches = 0;
      for (var i = 0; i < rows.length; i++) {
        final row = rows.item(i) as web.HTMLElement;
        final visible =
            query.isEmpty ||
            (row.getAttribute('data-pr-search') ?? '').contains(query);
        row.hidden = (!visible).toJS;
        if (visible) matches += 1;
      }
      if (empty != null) empty.hidden = (matches != 0).toJS;
      if (count != null) {
        count.textContent = '$matches open across $_repositoryCountText';
      }
    }

    input.addEventListener('input', ((web.Event _) => update()).toJS);
  }

  void _attachSignOutListener() {
    final button = outputElement.querySelector('#dashboard-sign-out');
    if (button == null) return;
    button.addEventListener(
      'click',
      ((web.Event _) {
        signOutOfSapphireAI().then((_) {
          _renderSignInPrompt();
        });
      }).toJS,
    );
  }

  /// A short "how long ago" label for a timestamp, e.g. "3h ago" -- plain
  /// English, coarse on purpose (this is a glance-at-it list, not
  /// somewhere exact timing matters).
  String _timeAgo(DateTime dateTime) {
    final elapsed = DateTime.now().toUtc().difference(dateTime.toUtc());
    if (elapsed.inMinutes < 1) return 'just now';
    if (elapsed.inHours < 1) return '${elapsed.inMinutes}m ago';
    if (elapsed.inDays < 1) return '${elapsed.inHours}h ago';
    return '${elapsed.inDays}d ago';
  }

  String _escapeHtml(String text) => text
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');
}
