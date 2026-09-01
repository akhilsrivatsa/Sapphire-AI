import 'dart:async';

import 'package:supabase/supabase.dart';

import 'auth.dart';
import 'adapters/code_host.dart';
import 'github_pr_control_contract.dart';
import 'github_workspace.dart';
import 'supabase_client.dart';

export 'github_pr_control_contract.dart';

class GitHubPullRequestControlException implements Exception {
  final String code;
  final String message;
  final bool reconnectRequired;

  const GitHubPullRequestControlException({
    required this.code,
    required this.message,
    this.reconnectRequired = false,
  });

  @override
  String toString() => message;
}

class GitHubPullRequestActionResult {
  final String message;
  final GitHubPullRequestSnapshot? snapshot;
  final bool merged;

  const GitHubPullRequestActionResult({
    required this.message,
    required this.snapshot,
    required this.merged,
  });
}

class GitHubPullRequestControlClient {
  const GitHubPullRequestControlClient();

  Future<GitHubPullRequestSnapshot> fetch({
    required String owner,
    required String repo,
    required int number,
    bool forceRefresh = false,
  }) async {
    final key = _cacheKey(owner, repo, number);
    final cached = _snapshotCache[key];
    final cachedAt = _snapshotCachedAt[key];
    if (!forceRefresh &&
        cached != null &&
        cachedAt != null &&
        DateTime.now().difference(cachedAt) < _snapshotCacheLifetime) {
      return cached;
    }
    final pending = _snapshotLoads[key];
    if (!forceRefresh && pending != null) return pending;
    final load = _invoke(
      body: {
        'action': 'status',
        'owner': owner,
        'repo': repo,
        'number': number,
      },
    ).then(parseGitHubPullRequestSnapshot);
    _snapshotLoads[key] = load;
    try {
      final snapshot = await load;
      _cacheSnapshot(key, snapshot);
      return snapshot;
    } finally {
      if (identical(_snapshotLoads[key], load)) _snapshotLoads.remove(key);
    }
  }

  Future<GitHubPullRequestActionResult> approve({
    required String owner,
    required String repo,
    required int number,
    required String expectedHeadSha,
  }) => _action(
    owner: owner,
    repo: repo,
    number: number,
    body: {
      'action': 'review',
      'event': 'APPROVE',
      'expectedHeadSha': expectedHeadSha,
    },
  );

  Future<GitHubPullRequestActionResult> requestChanges({
    required String owner,
    required String repo,
    required int number,
    required String expectedHeadSha,
    required String message,
  }) => _action(
    owner: owner,
    repo: repo,
    number: number,
    body: {
      'action': 'review',
      'event': 'REQUEST_CHANGES',
      'body': message,
      'expectedHeadSha': expectedHeadSha,
    },
  );

  Future<GitHubPullRequestActionResult> requestReviewers({
    required String owner,
    required String repo,
    required int number,
    required String expectedHeadSha,
    required List<String> reviewerLogins,
  }) => _action(
    owner: owner,
    repo: repo,
    number: number,
    body: {
      'action': 'request_reviewers',
      'expectedHeadSha': expectedHeadSha,
      'reviewerLogins': reviewerLogins,
    },
  );

  Future<GitHubPullRequestActionResult> updateBranch({
    required String owner,
    required String repo,
    required int number,
    required String expectedHeadSha,
  }) => _action(
    owner: owner,
    repo: repo,
    number: number,
    body: {'action': 'update_branch', 'expectedHeadSha': expectedHeadSha},
  );

  Future<GitHubPullRequestActionResult> merge({
    required String owner,
    required String repo,
    required int number,
    required String expectedHeadSha,
    required String mergeMethod,
  }) => _action(
    owner: owner,
    repo: repo,
    number: number,
    body: {
      'action': 'merge',
      'expectedHeadSha': expectedHeadSha,
      'mergeMethod': mergeMethod,
    },
  );

  Future<GitHubPullRequestActionResult> _action({
    required String owner,
    required String repo,
    required int number,
    required Map<String, Object> body,
  }) async {
    final source = await _invoke(
      body: {'owner': owner, 'repo': repo, 'number': number, ...body},
    );
    final data = source is Map ? source : const {};
    final message = data['message'] is String
        ? data['message'] as String
        : 'GitHub action completed.';
    final snapshot = data['snapshot'] == null
        ? null
        : parseGitHubPullRequestSnapshot(data);
    final merged = data['merged'] == true;
    final key = _cacheKey(owner, repo, number);
    if (snapshot != null) {
      _cacheSnapshot(key, snapshot);
      updateCachedGitHubWorkspacePullRequest(
        owner: owner,
        repo: repo,
        number: number,
        reviews: snapshot.reviews
            .map(
              (review) => PullRequestReviewSummary(
                login: review.login,
                state: review.state,
              ),
            )
            .toList(),
        removeFromQueue:
            snapshot.pullRequest.merged || snapshot.pullRequest.state != 'open',
      );
    } else {
      _snapshotCachedAt.remove(key);
      invalidateGitHubWorkspaceCache();
    }
    return GitHubPullRequestActionResult(
      message: message,
      snapshot: snapshot,
      merged: merged,
    );
  }

  Future<Object?> _invoke({required Map<String, Object> body}) async {
    final providerToken = currentGitHubProviderToken();
    if (providerToken == null || providerToken.isEmpty) {
      throw const GitHubPullRequestControlException(
        code: 'github_reconnect_required',
        message: 'Reconnect GitHub to load live pull request controls.',
        reconnectRequired: true,
      );
    }
    try {
      final response = await supabase.functions
          .invoke(
            'github-pr-control',
            body: body,
            headers: {'x-github-token': providerToken},
          )
          .timeout(const Duration(seconds: 25));
      return response.data;
    } on FunctionException catch (error) {
      final details = error.details;
      final code = details is Map && details['error'] is String
          ? details['error'] as String
          : 'github_control_unavailable';
      final message = details is Map && details['message'] is String
          ? details['message'] as String
          : _messageForCode(code);
      throw GitHubPullRequestControlException(
        code: code,
        message: message,
        reconnectRequired: {
          'github_reconnect_required',
          'github_write_scope_required',
        }.contains(code),
      );
    } on TimeoutException {
      throw const GitHubPullRequestControlException(
        code: 'timeout',
        message: 'GitHub took too long to respond. Refresh the merge center.',
      );
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const GitHubPullRequestControlException(
        code: 'github_control_unavailable',
        message: 'Live GitHub controls are temporarily unavailable.',
      );
    }
  }
}

const _snapshotCacheLifetime = Duration(seconds: 15);
final Map<String, GitHubPullRequestSnapshot> _snapshotCache = {};
final Map<String, DateTime> _snapshotCachedAt = {};
final Map<String, Future<GitHubPullRequestSnapshot>> _snapshotLoads = {};

String _cacheKey(String owner, String repo, int number) =>
    '${supabase.auth.currentUser?.id ?? 'anonymous'}:$owner/$repo#$number';

void _cacheSnapshot(String key, GitHubPullRequestSnapshot snapshot) {
  _snapshotCache[key] = snapshot;
  _snapshotCachedAt[key] = DateTime.now();
}

String _messageForCode(String code) => switch (code) {
  'github_reconnect_required' || 'github_write_scope_required' =>
    'Reconnect GitHub to enable review and merge actions.',
  'head_changed' =>
    'The pull request changed. Refresh its gates before continuing.',
  'not_installed' =>
    'Install the SapphireAI GitHub App on this repository first.',
  _ => 'GitHub could not complete this action.',
};
