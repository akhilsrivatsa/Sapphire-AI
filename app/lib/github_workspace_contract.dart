import 'adapters/code_host.dart';
import 'adapters/pull_request_feed_contract.dart';

enum GitHubWorkspaceAccountAccess { personal, organization, shared }

class GitHubWorkspaceAccount {
  final String login;
  final String type;
  final String? avatarUrl;
  final GitHubWorkspaceAccountAccess accessKind;
  final bool installed;
  final int repositoryCount;

  const GitHubWorkspaceAccount({
    required this.login,
    required this.type,
    required this.avatarUrl,
    required this.accessKind,
    required this.installed,
    required this.repositoryCount,
  });

  bool get hasRepositoryAccess => installed || repositoryCount > 0;
}

class GitHubWorkspaceRepository {
  final String owner;
  final String name;
  final bool isPrivate;
  final String url;
  final String defaultBranch;

  const GitHubWorkspaceRepository({
    required this.owner,
    required this.name,
    required this.isPrivate,
    required this.url,
    required this.defaultBranch,
  });

  String get slug => '$owner/$name';
}

class GitHubWorkspace {
  final String viewerLogin;
  final List<String> grantedScopes;
  final bool oauthScopeMetadataAvailable;
  final String installUrl;
  final List<GitHubWorkspaceAccount> accounts;
  final List<GitHubWorkspaceRepository> repositories;
  final List<PullRequestSummary> pullRequests;
  final List<String> warnings;

  const GitHubWorkspace({
    required this.viewerLogin,
    required this.grantedScopes,
    required this.oauthScopeMetadataAvailable,
    required this.installUrl,
    required this.accounts,
    required this.repositories,
    required this.pullRequests,
    required this.warnings,
  });
}

GitHubWorkspace parseGitHubWorkspace(Object? source) {
  if (source is! Map ||
      source['viewerLogin'] is! String ||
      source['grantedScopes'] is! List ||
      source['installUrl'] is! String ||
      source['accounts'] is! List ||
      source['repositories'] is! List ||
      source['pullRequests'] is! List ||
      source['warnings'] is! List) {
    throw const FormatException('Invalid GitHub workspace response.');
  }

  final accounts = (source['accounts'] as List).map((raw) {
    if (raw is! Map ||
        raw['login'] is! String ||
        raw['type'] is! String ||
        raw['accessKind'] is! String ||
        raw['installed'] is! bool ||
        raw['repositoryCount'] is! int ||
        (raw['avatarUrl'] != null && raw['avatarUrl'] is! String)) {
      throw const FormatException('Invalid GitHub workspace account.');
    }
    return GitHubWorkspaceAccount(
      login: (raw['login'] as String).trim(),
      type: raw['type'] as String,
      avatarUrl: raw['avatarUrl'] as String?,
      accessKind: switch (raw['accessKind']) {
        'personal' => GitHubWorkspaceAccountAccess.personal,
        'organization' => GitHubWorkspaceAccountAccess.organization,
        'shared' => GitHubWorkspaceAccountAccess.shared,
        _ => throw const FormatException(
          'Invalid GitHub workspace account access kind.',
        ),
      },
      installed: raw['installed'] as bool,
      repositoryCount: raw['repositoryCount'] as int,
    );
  }).toList();

  final repositories = (source['repositories'] as List).map((raw) {
    if (raw is! Map ||
        raw['owner'] is! String ||
        raw['name'] is! String ||
        raw['private'] is! bool ||
        raw['url'] is! String ||
        raw['defaultBranch'] is! String) {
      throw const FormatException('Invalid GitHub workspace repository.');
    }
    return GitHubWorkspaceRepository(
      owner: (raw['owner'] as String).trim(),
      name: (raw['name'] as String).trim(),
      isPrivate: raw['private'] as bool,
      url: raw['url'] as String,
      defaultBranch: raw['defaultBranch'] as String,
    );
  }).toList();
  final rawPullRequests = source['pullRequests'] as List;
  if (rawPullRequests.any(
    (raw) => raw is! Map || raw['owner'] is! String || raw['repo'] is! String,
  )) {
    throw const FormatException(
      'Workspace pull requests must identify their repository.',
    );
  }

  return GitHubWorkspace(
    viewerLogin: (source['viewerLogin'] as String).trim(),
    grantedScopes: (source['grantedScopes'] as List).cast<String>(),
    oauthScopeMetadataAvailable:
        source['oauthScopeMetadataAvailable'] as bool? ??
        (source['grantedScopes'] as List).isNotEmpty,
    installUrl: source['installUrl'] as String,
    accounts: accounts,
    repositories: repositories,
    pullRequests: parsePrivatePullRequestFeed({
      'pullRequests': rawPullRequests,
    }),
    warnings: (source['warnings'] as List).cast<String>(),
  );
}
