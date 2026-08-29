import 'dart:js_interop';
import 'package:web/web.dart' as web;
import 'adapters/code_host.dart';
import 'adapters/github_adapter.dart';
import 'auth.dart';
import 'supabase_client.dart';

/// Sets an element's HTML content. Duplicated from `review_page.dart`
/// rather than shared -- see that file for why (`.toJS` interop detail,
/// small enough not to be worth a shared module yet).
void _setHtml(web.HTMLElement element, String html) {
  element.innerHTML = html.toJS;
}

/// Shows every open pull request in one repo where review was requested
/// from whoever's signed in -- a single-repo "what needs my review right
/// now" view, so opening DiffState doesn't require already having a PR
/// link in hand.
///
/// Scoped to one hardcoded repo and public repos only for now -- see
/// DESIGN.md's parked "assigned-PRs dashboard" note for the fuller
/// version (multiple repos, private repos) this could grow into later.
class DashboardPage {
  final String owner;
  final String repo;
  final web.HTMLElement outputElement;

  DashboardPage({required this.owner, required this.repo, required this.outputElement});

  /// Handles a returning sign-in redirect if there is one, then either
  /// shows a sign-in prompt or loads and renders the assigned-PR list.
  Future<void> load() async {
    _renderCentered('<div class="spinner"></div>');

    try {
      await handleAuthRedirect();
    } catch (e) {
      _renderCentered('<p class="error">Sign-in failed: ${_escapeHtml(e.toString())}</p>');
      return;
    }

    if (supabase.auth.currentSession == null) {
      _renderSignInPrompt();
      return;
    }

    final metadata = supabase.auth.currentUser?.userMetadata;
    final username = (metadata?['user_name'] ?? metadata?['preferred_username']) as String?;
    if (username == null) {
      _renderCentered(
        '<p class="error">Could not read your GitHub username from sign-in. Try signing in again.</p>',
      );
      return;
    }

    List<PullRequestSummary> needsReview;
    List<PullRequestSummary> submitted;
    try {
      final adapter = GitHubAdapter();
      final results = await Future.wait([
        adapter.fetchAssignedPullRequests(owner: owner, repo: repo, username: username),
        adapter.fetchAuthoredPullRequests(owner: owner, repo: repo, username: username),
      ]);
      needsReview = results[0];
      submitted = results[1];
    } catch (e) {
      _renderCentered('<p class="error">Failed to load pull requests: ${_escapeHtml(e.toString())}</p>');
      return;
    }

    _render(needsReview: needsReview, submitted: submitted);
  }

  void _renderCentered(String innerHtml) {
    _setHtml(outputElement, '<div class="centered-screen">$innerHtml</div>');
  }

  void _renderSignInPrompt() {
    _setHtml(
      outputElement,
      '<div class="centered-screen">'
      '<div class="sign-in-card">'
      '<div class="brand-mark brand-mark-lg">◆</div>'
      '<h1>DiffState</h1>'
      '<p>Sign in with GitHub to see pull requests waiting on your review in '
      '${_escapeHtml('$owner/$repo')}</p>'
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

  void _render({required List<PullRequestSummary> needsReview, required List<PullRequestSummary> submitted}) {
    final buffer = StringBuffer();
    buffer.writeln('<div class="dashboard-shell">');
    buffer.writeln('<div class="dashboard-header">');
    buffer.writeln('<span class="brand-mark">◆</span> DiffState');
    buffer.writeln('<div class="dashboard-repo">${_escapeHtml('$owner/$repo')}</div>');
    buffer.writeln('</div>');

    buffer.writeln(
      _renderSection(
        title: 'Needs your review',
        emptyText: 'Nothing waiting on your review right now.',
        pullRequests: needsReview,
      ),
    );
    buffer.writeln(
      _renderSection(
        title: 'Submitted by you',
        emptyText: "You don't have any open pull requests here right now.",
        pullRequests: submitted,
      ),
    );

    buffer.writeln('</div>');
    _setHtml(outputElement, buffer.toString());
  }

  /// Renders one labeled list of pull requests, newest-updated first, or
  /// a plain empty-state message if there aren't any.
  String _renderSection({
    required String title,
    required String emptyText,
    required List<PullRequestSummary> pullRequests,
  }) {
    final buffer = StringBuffer();
    buffer.writeln('<div class="dashboard-section-label">$title</div>');

    if (pullRequests.isEmpty) {
      buffer.writeln('<p class="dashboard-empty">${_escapeHtml(emptyText)}</p>');
      return buffer.toString();
    }

    buffer.writeln('<div class="pr-list">');
    for (final pr in pullRequests) {
      buffer.writeln(
        '<a class="pr-list-item" href="?owner=${Uri.encodeComponent(owner)}'
        '&repo=${Uri.encodeComponent(repo)}&pr=${pr.number}">'
        '<span class="pr-list-number">#${pr.number}</span>'
        '<span class="pr-list-title">${_escapeHtml(pr.title)}</span>'
        '<span class="pr-list-updated">${_timeAgo(pr.updatedAt)}</span>'
        '</a>',
      );
    }
    buffer.writeln('</div>');
    return buffer.toString();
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

  String _escapeHtml(String text) =>
      text.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
}
