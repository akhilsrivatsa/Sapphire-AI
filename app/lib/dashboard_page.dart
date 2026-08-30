import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'adapters/code_host.dart';
import 'adapters/github_adapter.dart';
import 'adapters/github_app_pull_request_feed.dart';
import 'auth.dart';
import 'brand.dart';
import 'navigation_routes.dart';
import 'reviewer_identity.dart';
import 'supabase_client.dart';
import 'user_profile.dart';

/// Sets an element's HTML content. Duplicated from `review_page.dart`
/// rather than shared -- see that file for why (`.toJS` interop detail,
/// small enough not to be worth a shared module yet).
void _setHtml(web.HTMLElement element, String html) {
  element.innerHTML = html.toJS;
}

/// Which subset of one repo's open pull requests the dashboard is
/// currently showing. Filtering happens against data already fetched --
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

/// Shows every open pull request in one repo, with a filter to narrow it
/// down to just what's asking for your review or what you opened --
/// so opening SapphireAI doesn't require already having a PR link in hand.
///
/// The selected repository comes from the URL. Public repositories load
/// directly from GitHub; private repositories use a separately deployable
/// GitHub App feed when that backend capability is available.
class DashboardPage {
  final String owner;
  final String repo;
  final web.HTMLElement outputElement;
  final PullRequestFeed publicFeed;
  final PullRequestFeed privateFeed;
  final bool previewMode;

  List<PullRequestSummary> _pullRequests = [];
  String? _username;
  String? _profileWarning;
  _PrFilter _filter = _PrFilter.all;
  _FeedSource _feedSource = _FeedSource.publicGitHub;

  DashboardPage({
    required this.owner,
    required this.repo,
    required this.outputElement,
    this.previewMode = false,
    PullRequestFeed? publicFeed,
    PullRequestFeed? privateFeed,
  }) : publicFeed = publicFeed ?? GitHubAdapter(),
       privateFeed = privateFeed ?? GitHubAppPullRequestFeed();

  /// Handles a returning sign-in redirect if there is one, then either
  /// shows a sign-in prompt or loads and renders the PR list.
  Future<void> load() async {
    _renderCentered(_loadingCard());

    if (!previewMode) {
      try {
        await restoreSession();
        await handleAuthRedirect();
      } catch (e) {
        _renderCentered(
          '<p class="error">Sign-in failed: ${_escapeHtml(e.toString())}</p>',
        );
        return;
      }

      if (supabase.auth.currentSession == null) {
        _renderSignInPrompt();
        return;
      }

      try {
        await syncCurrentUserProfile();
      } catch (error) {
        _profileWarning = 'Account profile sync is temporarily unavailable.';
        web.console.warn('SapphireAI profile sync failed: $error'.toJS);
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

  void _renderCentered(String innerHtml) {
    _setHtml(outputElement, '<div class="centered-screen">$innerHtml</div>');
  }

  /// A branded loading state -- spinner under SapphireAI's mark. Used
  /// instead of a bare spinner so the page never looks broken/blank while
  /// pull requests are being fetched.
  String _loadingCard() {
    return '<div class="loading-card">'
        '$sapphireMarkHtml'
        '<div class="spinner"></div>'
        '</div>';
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
      '<span><strong>Identity only</strong>No repository permissions requested</span>'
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

  /// Every pull request matching the currently selected filter, already
  /// sorted newest-updated first (the order [fetchOpenPullRequests]
  /// returned them in).
  List<PullRequestSummary> get _visiblePullRequests {
    switch (_filter) {
      case _PrFilter.all:
        return _pullRequests;
      case _PrFilter.needsReview:
        return _pullRequests
            .where((pr) => pr.requestedReviewerLogins.contains(_username))
            .toList();
      case _PrFilter.submitted:
        return _pullRequests
            .where((pr) => pr.authorLogin == _username)
            .toList();
    }
  }

  void _render() {
    final user = supabase.auth.currentUser;
    final identity = user == null
        ? null
        : ReviewerIdentity.fromMetadata(
            metadata: user.userMetadata,
            email: user.email,
          );
    final buffer = StringBuffer();
    buffer.writeln('<div class="dashboard-shell">');
    _writeDashboardHeader(buffer, identity);

    buffer.writeln('<div class="dashboard-heading">');
    buffer.writeln(
      '<span class="review-eyebrow">Pull request dashboard</span>',
    );
    buffer.writeln('<h1>Review queue</h1>');
    buffer.writeln('<div class="dashboard-repo-line">');
    buffer.writeln(
      '<p class="dashboard-repo">${_escapeHtml('$owner/$repo')}</p>',
    );
    buffer.writeln(
      '<span class="dashboard-source"><i></i>Live GitHub · ${_feedSource.label}</span>',
    );
    buffer.writeln('</div>');
    buffer.writeln('</div>');

    if (_profileWarning != null) {
      buffer.writeln(
        '<p class="account-warning" role="status">${_escapeHtml(_profileWarning!)}</p>',
      );
    }

    buffer.writeln(_repositoryPickerHtml());

    if (!previewMode) {
      buffer.writeln('<div class="dashboard-filters">');
      for (final filter in _PrFilter.values) {
        final activeClass = filter == _filter ? 'dashboard-filter-active' : '';
        buffer.writeln(
          '<button class="dashboard-filter $activeClass" data-filter="${filter.name}">${filter.label}</button>',
        );
      }
      buffer.writeln('</div>');
    }

    final visible = _visiblePullRequests;
    if (visible.isEmpty) {
      buffer.writeln(
        '<p class="dashboard-empty">${_escapeHtml(_emptyTextFor(_filter))}</p>',
      );
    } else {
      buffer.writeln('<div class="pr-list">');
      for (final pr in visible) {
        final target = reviewRoute(
          current: Uri.base,
          owner: owner,
          repo: repo,
          prNumber: pr.number,
          previewMode: previewMode,
        );
        buffer.writeln(
          '<a class="pr-list-item" href="${_escapeHtml(target.toString())}">'
          '<span class="pr-list-number">#${pr.number}</span>'
          '<span class="pr-list-title">${_escapeHtml(pr.title)}</span>'
          '<span class="pr-list-updated">${_timeAgo(pr.updatedAt)}</span>'
          '</a>',
        );
      }
      buffer.writeln('</div>');
    }

    buffer.writeln('</div>');
    _setHtml(outputElement, buffer.toString());
    _attachFilterListeners();
    _attachRepositoryPicker();
    _attachSignOutListener();
  }

  void _renderPrivateFeedUnavailable({String? installUrl}) {
    final user = supabase.auth.currentUser;
    final identity = user == null
        ? null
        : ReviewerIdentity.fromMetadata(
            metadata: user.userMetadata,
            email: user.email,
          );
    final buffer = StringBuffer('<div class="dashboard-shell">');
    _writeDashboardHeader(buffer, identity);
    buffer.writeln('<div class="dashboard-heading">');
    buffer.writeln(
      '<span class="review-eyebrow">Pull request dashboard</span>',
    );
    buffer.writeln('<h1>Review queue</h1>');
    buffer.writeln('<div class="dashboard-repo-line">');
    buffer.writeln(
      '<p class="dashboard-repo">${_escapeHtml('$owner/$repo')}</p>',
    );
    buffer.writeln(
      '<span class="dashboard-source dashboard-source-pending">Private feed pending</span>',
    );
    buffer.writeln('</div></div>');
    buffer.writeln(_repositoryPickerHtml());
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
    buffer.writeln('</div>');
    _setHtml(outputElement, buffer.toString());
    _attachRepositoryPicker();
    _attachSignOutListener();
  }

  void _writeDashboardHeader(StringBuffer buffer, ReviewerIdentity? identity) {
    buffer.writeln('<div class="dashboard-header">');
    buffer.writeln('<div class="dashboard-brand">');
    buffer.writeln(sapphireMarkHtml);
    buffer.writeln(sapphireBrandLockupHtml);
    buffer.writeln('</div>');
    buffer.writeln('<div class="dashboard-account">');
    if (identity == null) {
      buffer.writeln('<span>Mode</span>');
      buffer.writeln('<strong>Local preview</strong>');
    } else {
      buffer.writeln('<span>Reviewer</span>');
      buffer.writeln('<strong>${_escapeHtml(identity.displayName)}</strong>');
      buffer.writeln(
        '<button id="dashboard-sign-out" aria-label="Sign out ${_escapeHtml(identity.displayName)}">Sign out</button>',
      );
    }
    buffer.writeln('</div></div>');
  }

  String _repositoryPickerHtml({bool compact = false}) {
    final compactClass = compact ? ' repository-picker-compact' : '';
    return '<form class="repository-picker$compactClass" id="repository-picker">'
        '<label for="repository-slug">Repository</label>'
        '<input id="repository-slug" name="repository" value="${_escapeHtml('$owner/$repo')}" '
        'autocomplete="off" spellcheck="false" aria-describedby="repository-error">'
        '<button type="submit">Load</button>'
        '<span id="repository-error" class="repository-error" role="alert"></span>'
        '</form>';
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
        web.window.location.href = target.toString();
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
