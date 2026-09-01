import 'dart:async';

import 'package:supabase/supabase.dart';

import 'auth.dart';
import 'adapters/code_host.dart';
import 'github_workspace_contract.dart';
import 'supabase_client.dart';

export 'github_workspace_contract.dart';

class GitHubReconnectRequired implements Exception {
  const GitHubReconnectRequired();
}

class GitHubWorkspaceUnavailable implements Exception {
  const GitHubWorkspaceUnavailable();
}

class GitHubWorkspaceClient {
  const GitHubWorkspaceClient();

  Future<GitHubWorkspace> fetch({bool forceRefresh = false}) {
    final providerToken = currentGitHubProviderToken();
    if (providerToken == null || providerToken.isEmpty) {
      throw const GitHubReconnectRequired();
    }
    final userId = supabase.auth.currentUser?.id;
    if (!forceRefresh && _workspaceCacheIsFresh(userId)) {
      return Future.value(_cachedWorkspace!);
    }
    final pending = _workspaceLoad;
    if (pending != null && userId == _cachedWorkspaceUserId) return pending;
    _cachedWorkspaceUserId = userId;
    final load = _fetchWorkspace(providerToken);
    _workspaceLoad = load;
    return load.whenComplete(() {
      if (identical(_workspaceLoad, load)) _workspaceLoad = null;
    });
  }

  Future<GitHubWorkspace> _fetchWorkspace(String providerToken) async {
    try {
      final response = await supabase.functions
          .invoke(
            'github-app-workspace',
            headers: {'x-github-token': providerToken},
          )
          .timeout(const Duration(seconds: 20));
      final workspace = parseGitHubWorkspace(response.data);
      _cachedWorkspace = workspace;
      _workspaceCachedAt = DateTime.now();
      return workspace;
    } on FunctionException catch (error) {
      if (error.status == 401) throw const GitHubReconnectRequired();
      throw const GitHubWorkspaceUnavailable();
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const GitHubWorkspaceUnavailable();
    }
  }
}

const _workspaceCacheLifetime = Duration(minutes: 1);
GitHubWorkspace? _cachedWorkspace;
String? _cachedWorkspaceUserId;
DateTime? _workspaceCachedAt;
Future<GitHubWorkspace>? _workspaceLoad;

GitHubWorkspace? get cachedGitHubWorkspace {
  final userId = supabase.auth.currentUser?.id;
  if (userId == null || userId != _cachedWorkspaceUserId) return null;
  return _cachedWorkspace;
}

void invalidateGitHubWorkspaceCache() {
  _workspaceCachedAt = null;
}

/// Applies a mutation response to the in-memory queue before marking it stale.
/// Back navigation can therefore render the new GitHub state immediately while
/// the next dashboard load still revalidates the complete workspace.
void updateCachedGitHubWorkspacePullRequest({
  required String owner,
  required String repo,
  required int number,
  required List<PullRequestReviewSummary> reviews,
  required bool removeFromQueue,
}) {
  final workspace = _cachedWorkspace;
  if (workspace == null) {
    invalidateGitHubWorkspaceCache();
    return;
  }
  final updatedPullRequests = <PullRequestSummary>[];
  for (final pullRequest in workspace.pullRequests) {
    final matches =
        pullRequest.number == number &&
        pullRequest.repositoryOwner?.toLowerCase() == owner.toLowerCase() &&
        pullRequest.repositoryName?.toLowerCase() == repo.toLowerCase();
    if (!matches) {
      updatedPullRequests.add(pullRequest);
      continue;
    }
    if (removeFromQueue) continue;
    updatedPullRequests.add(
      PullRequestSummary(
        repositoryOwner: pullRequest.repositoryOwner,
        repositoryName: pullRequest.repositoryName,
        number: pullRequest.number,
        title: pullRequest.title,
        updatedAt: DateTime.now().toUtc(),
        authorLogin: pullRequest.authorLogin,
        requestedReviewerLogins: pullRequest.requestedReviewerLogins,
        reviews: List.unmodifiable(reviews),
        reviewSyncComplete: true,
      ),
    );
  }
  _cachedWorkspace = GitHubWorkspace(
    viewerLogin: workspace.viewerLogin,
    grantedScopes: workspace.grantedScopes,
    oauthScopeMetadataAvailable: workspace.oauthScopeMetadataAvailable,
    installUrl: workspace.installUrl,
    accounts: workspace.accounts,
    repositories: workspace.repositories,
    pullRequests: List.unmodifiable(updatedPullRequests),
    warnings: workspace.warnings,
  );
  invalidateGitHubWorkspaceCache();
}

bool _workspaceCacheIsFresh(String? userId) {
  final cachedAt = _workspaceCachedAt;
  return userId != null &&
      _cachedWorkspace != null &&
      userId == _cachedWorkspaceUserId &&
      cachedAt != null &&
      DateTime.now().difference(cachedAt) < _workspaceCacheLifetime;
}
