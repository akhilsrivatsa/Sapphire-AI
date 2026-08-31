import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'auth.dart';
import 'app_router.dart';
import 'brand.dart';
import 'github_workspace.dart';
import 'navigation_routes.dart';
import 'reviewer_identity.dart';
import 'supabase_client.dart';
import 'trial_entitlement.dart';
import 'user_profile.dart';
import 'user_profile_data.dart';

class OnboardingPage {
  final web.HTMLElement outputElement;
  final GitHubWorkspaceClient workspaceClient;

  GitHubWorkspace? _workspace;
  TrialEntitlement? _entitlement;
  UserProfile? _profile;
  String? _selectedRepository;

  OnboardingPage({
    required this.outputElement,
    GitHubWorkspaceClient? workspaceClient,
  }) : workspaceClient = workspaceClient ?? const GitHubWorkspaceClient();

  Future<void> load() async {
    _profile = cachedCurrentUserProfile;
    _entitlement = cachedTrialEntitlement;
    _workspace = cachedGitHubWorkspace;
    if (_workspace != null && _entitlement != null) {
      _prepareSelection();
      _render();
    } else {
      _renderLoading('Syncing your GitHub workspace');
    }
    try {
      final profileLoad = syncCurrentUserProfile();
      final entitlementLoad = loadTrialEntitlement();
      _profile = await profileLoad;
      _entitlement = await entitlementLoad;
      if (!_entitlement!.isActiveAt(DateTime.now())) {
        _renderExpired();
        return;
      }
      _workspace = await workspaceClient.fetch();
      _prepareSelection();
      _render();
    } on GitHubReconnectRequired {
      _renderReconnect();
    } on GitHubWorkspaceUnavailable {
      _renderFailure('GitHub sync is temporarily unavailable.');
    } on FormatException {
      _renderFailure(
        'GitHub returned workspace data SapphireAI could not read.',
      );
    } catch (error) {
      web.console.error('SapphireAI onboarding failed: $error'.toJS);
      _renderFailure('We could not prepare your trial workspace.');
    }
  }

  void _prepareSelection() {
    final repositories = _workspace!.repositories;
    final saved = _entitlement!.selectedRepositorySlug;
    _selectedRepository = repositories.any((repo) => repo.slug == saved)
        ? saved
        : repositories.isEmpty
        ? null
        : repositories.first.slug;
  }

  void _render() {
    final workspace = _workspace!;
    final entitlement = _entitlement!;
    final identity = _profile == null
        ? ReviewerIdentity.fromMetadata(
            metadata: supabase.auth.currentUser?.userMetadata,
            email: supabase.auth.currentUser?.email,
          )
        : ReviewerIdentity.fromProfile(_profile!);
    final days = entitlement.daysRemainingAt(DateTime.now());
    final rows = StringBuffer();
    for (final repository in workspace.repositories) {
      final prCount = workspace.pullRequests
          .where(
            (pr) =>
                pr.repositoryOwner?.toLowerCase() ==
                    repository.owner.toLowerCase() &&
                pr.repositoryName?.toLowerCase() ==
                    repository.name.toLowerCase(),
          )
          .length;
      final selected =
          repository.slug.toLowerCase() == _selectedRepository?.toLowerCase();
      rows.writeln(
        '<label class="onboarding-repo${selected ? ' onboarding-repo-selected' : ''}" data-repository-row data-repository-search="${_escapeHtml(repository.slug.toLowerCase())}">'
        '<input type="radio" name="repository" value="${_escapeHtml(repository.slug)}"${selected ? ' checked' : ''}>'
        '<span class="onboarding-repo-icon">${_escapeHtml(repository.name.substring(0, 1).toUpperCase())}</span>'
        '<span class="onboarding-repo-copy"><strong>${_escapeHtml(repository.name)}</strong><small>${_escapeHtml(repository.owner)} &middot; ${repository.isPrivate ? 'Private' : 'Public'}</small></span>'
        '<span class="onboarding-repo-prs"><strong>$prCount</strong><small>open PR${prCount == 1 ? '' : 's'}</small></span>'
        '</label>',
      );
    }
    final accountRows = workspace.accounts.map((account) {
      final state = account.accessKind == GitHubWorkspaceAccountAccess.shared
          ? account.installed
                ? '${account.repositoryCount} shared repos connected'
                : '${account.repositoryCount} public repos shared'
          : account.installed
          ? '${account.repositoryCount} repos connected'
          : account.repositoryCount > 0
          ? '${account.repositoryCount} public repos available'
          : 'GitHub App not installed';
      return '<span class="onboarding-account${account.hasRepositoryAccess ? ' onboarding-account-connected' : ''}"><i></i>${_escapeHtml(account.login)}<small>$state</small></span>';
    }).join();

    outputElement.innerHTML =
        '''
<div class="onboarding-shell">
  <header class="onboarding-header">
    <a class="landing-brand" href="/">$sapphireMarkHtml<span>$productName</span></a>
    <div class="onboarding-user"><span class="trial-pill">${entitlement.isPaid ? 'Team plan' : '$days days left in trial'}</span><a href="${_escapeHtml(profileRoute(current: Uri.base).toString())}">${_escapeHtml(identity.displayName)}</a><button id="onboarding-sign-out" type="button">Sign out</button></div>
  </header>
  <main class="onboarding-main">
    <aside class="onboarding-progress" aria-label="Setup progress">
      <span>WORKSPACE SETUP</span>
      <ol><li class="progress-complete"><i>1</i><div><strong>GitHub identity</strong><small>@${_escapeHtml(workspace.viewerLogin)}</small></div></li><li class="progress-complete"><i>2</i><div><strong>Repository sync</strong><small>${workspace.repositories.length} available</small></div></li><li class="progress-active"><i>3</i><div><strong>Choose a repository</strong><small>Open its live PR queue</small></div></li></ol>
      <div class="onboarding-trial-note"><strong>14-day trial</strong><p>Live pull request queues, reviewer profiles, and agent context where available.</p></div>
    </aside>
    <section class="onboarding-content">
      <span class="onboarding-eyebrow"><i></i>GitHub synchronized</span>
      <h1>Choose your first review queue</h1>
      <p>Select a repository now. Public repositories shared with you appear automatically; private access follows your GitHub App installations.</p>
      <div class="onboarding-accounts">$accountRows<a href="${_escapeHtml(workspace.installUrl)}" target="_blank" rel="noopener">Manage access</a></div>
      ${workspace.warnings.isEmpty ? '' : '<p class="onboarding-warning" role="status">${workspace.warnings.length} repositories could not be synchronized. The available list is current.</p>'}
      ${workspace.repositories.isEmpty ? _emptyRepositoryHtml(workspace.installUrl) : '''
      <div class="onboarding-repository-tool">
        <div class="onboarding-tool-head"><div><span>REPOSITORIES</span><strong>${workspace.repositories.length} available</strong></div><label>Search<input id="onboarding-repository-search" type="search" placeholder="Find a repository" autocomplete="off"></label></div>
        <div class="onboarding-repository-list">$rows</div>
        <div class="onboarding-tool-footer"><span id="onboarding-selection-error" role="alert"></span><button id="onboarding-open-repository" type="button">Open review queue <span>&rarr;</span></button></div>
      </div>
      '''}
    </section>
  </main>
</div>
'''
            .toJS;
    _attachCommonListeners();
    _attachRepositoryListeners();
  }

  String _emptyRepositoryHtml(String installUrl) =>
      '''
<div class="onboarding-empty-repositories">
  <span class="empty-repository-mark">+</span>
  <h2>Connect a repository</h2>
  <p>Install the SapphireAI GitHub App and choose the repositories you want available in review queues.</p>
  <div><a href="${_escapeHtml(installUrl)}" target="_blank" rel="noopener">Choose repositories on GitHub <span>&rarr;</span></a><button id="onboarding-refresh" type="button">Refresh sync</button></div>
</div>
''';

  void _attachRepositoryListeners() {
    final radios = outputElement.querySelectorAll('input[name="repository"]');
    for (var i = 0; i < radios.length; i++) {
      final radio = radios.item(i) as web.HTMLInputElement;
      radio.addEventListener(
        'change',
        ((web.Event _) {
          _selectedRepository = radio.value;
          final rows = outputElement.querySelectorAll('[data-repository-row]');
          for (var j = 0; j < rows.length; j++) {
            final row = rows.item(j) as web.HTMLElement;
            final input = row.querySelector('input') as web.HTMLInputElement;
            row.classList.toggle('onboarding-repo-selected', input.checked);
          }
        }).toJS,
      );
    }
    final search = outputElement.querySelector(
      '#onboarding-repository-search',
    ) as web.HTMLInputElement?;
    search?.addEventListener(
      'input',
      ((web.Event _) {
        final query = search.value.trim().toLowerCase();
        final rows = outputElement.querySelectorAll('[data-repository-row]');
        for (var i = 0; i < rows.length; i++) {
          final row = rows.item(i) as web.HTMLElement;
          row.hidden =
              (!(row.getAttribute('data-repository-search') ?? '').contains(
                query,
              )).toJS;
        }
      }).toJS,
    );
    final open = outputElement.querySelector(
      '#onboarding-open-repository',
    ) as web.HTMLButtonElement?;
    open?.addEventListener(
      'click',
      ((web.Event _) => unawaited(_openSelectedRepository(open))).toJS,
    );
  }

  Future<void> _openSelectedRepository(web.HTMLButtonElement button) async {
    final slug = _selectedRepository;
    if (slug == null) return;
    final parts = slug.split('/');
    if (parts.length != 2) return;
    button.disabled = true;
    button.textContent = 'Preparing queue...';
    try {
      await selectTrialRepository(owner: parts[0], name: parts[1]);
      navigateTo(
        dashboardRoute(
          current: Uri.base,
          owner: parts[0],
          repo: parts[1],
          previewMode: false,
        ),
      );
    } catch (error) {
      button.disabled = false;
      button.textContent = 'Open review queue';
      outputElement.querySelector('#onboarding-selection-error')?.textContent =
          'Could not save this repository. Please try again.';
      web.console.error('SapphireAI repository selection failed: $error'.toJS);
    }
  }

  void _attachCommonListeners() {
    final signOut = outputElement.querySelector(
      '#onboarding-sign-out',
    ) as web.HTMLButtonElement?;
    signOut?.addEventListener(
      'click',
      ((web.Event _) => unawaited(_signOut())).toJS,
    );
    final refresh = outputElement.querySelector(
      '#onboarding-refresh',
    ) as web.HTMLButtonElement?;
    refresh?.addEventListener(
      'click',
      ((web.Event _) {
        invalidateGitHubWorkspaceCache();
        unawaited(load());
      }).toJS,
    );
  }

  Future<void> _signOut() async {
    await signOutOfSapphireAI();
    navigateTo(Uri.base.resolve('/'));
  }

  void _renderLoading(String label) {
    outputElement.innerHTML =
        '''
<div class="onboarding-shell route-onboarding-loading">
  <header class="onboarding-header"><span class="landing-brand">$sapphireMarkHtml<span>$productName</span></span><span class="route-skeleton route-skeleton-account"></span></header>
  <main class="onboarding-main"><aside class="onboarding-progress"><span>WORKSPACE SETUP</span><span class="route-skeleton route-skeleton-row"></span><span class="route-skeleton route-skeleton-row"></span><span class="route-skeleton route-skeleton-row route-skeleton-short"></span></aside><section class="onboarding-content" role="status"><span class="onboarding-eyebrow"><i></i>${_escapeHtml(label)}</span><span class="route-skeleton route-skeleton-title"></span><span class="route-skeleton route-skeleton-copy"></span><div class="route-skeleton-panel"><span class="route-skeleton route-skeleton-row"></span><span class="route-skeleton route-skeleton-row"></span><span class="route-skeleton route-skeleton-row"></span></div></section></main>
</div>
'''
            .toJS;
  }

  void _renderReconnect() {
    outputElement.innerHTML =
        '<div class="onboarding-state">$sapphireMarkHtml<h1>Reconnect GitHub</h1><p>Your SapphireAI session is active, but GitHub access needs to be refreshed.</p><button id="onboarding-reconnect" type="button">Reconnect GitHub</button></div>'
            .toJS;
    final button = outputElement.querySelector(
      '#onboarding-reconnect',
    ) as web.HTMLButtonElement;
    button.addEventListener(
      'click',
      ((web.Event _) => unawaited(signInWithGitHub())).toJS,
    );
  }

  void _renderExpired() {
    outputElement.innerHTML =
        '<div class="onboarding-state">$sapphireMarkHtml<span class="onboarding-eyebrow">TRIAL COMPLETE</span><h1>Your SapphireAI trial has ended</h1><p>Your GitHub data remains in GitHub. Team access is not enabled for this account.</p><button id="onboarding-sign-out" type="button">Sign out</button></div>'
            .toJS;
    _attachCommonListeners();
  }

  void _renderFailure(String message) {
    outputElement.innerHTML =
        '<div class="onboarding-state">$sapphireMarkHtml<h1>Workspace sync paused</h1><p>${_escapeHtml(message)}</p><button id="onboarding-refresh" type="button">Try again</button></div>'
            .toJS;
    _attachCommonListeners();
  }
}

String _escapeHtml(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
