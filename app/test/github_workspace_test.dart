import 'package:diffstate/github_workspace_contract.dart';
import 'package:test/test.dart';

void main() {
  test('parses accounts, repositories, and cross-repository pull requests', () {
    final workspace = parseGitHubWorkspace({
      'viewerLogin': 'bharath',
      'grantedScopes': ['read:org'],
      'oauthScopeMetadataAvailable': true,
      'installUrl': 'https://github.com/apps/sapphire/installations/new',
      'accounts': [
        {
          'login': 'acme',
          'type': 'Organization',
          'avatarUrl': 'https://avatars.example/acme.png',
          'accessKind': 'organization',
          'installed': true,
          'repositoryCount': 2,
        },
      ],
      'repositories': [
        {
          'owner': 'acme',
          'name': 'api',
          'private': true,
          'url': 'https://github.com/acme/api',
          'defaultBranch': 'main',
        },
      ],
      'pullRequests': [
        {
          'owner': 'acme',
          'repo': 'api',
          'number': 12,
          'title': 'Add workspace queue',
          'updatedAt': '2026-08-30T20:00:00Z',
          'authorLogin': 'bharath',
          'requestedReviewerLogins': ['akhil'],
          'reviews': <Object>[],
          'reviewSyncComplete': true,
        },
      ],
      'warnings': <String>[],
    });

    expect(workspace.viewerLogin, 'bharath');
    expect(workspace.oauthScopeMetadataAvailable, isTrue);
    expect(workspace.accounts.single.login, 'acme');
    expect(workspace.repositories.single.slug, 'acme/api');
    expect(workspace.pullRequests.single.repositoryOwner, 'acme');
    expect(workspace.pullRequests.single.repositoryName, 'api');
    expect(workspace.accounts.single.hasRepositoryAccess, isTrue);
    expect(workspace.pullRequests.single.reviewSyncComplete, isTrue);
  });

  test(
    'treats public repositories as available without an App installation',
    () {
      const account = GitHubWorkspaceAccount(
        login: 'shared-owner',
        type: 'User',
        avatarUrl: null,
        accessKind: GitHubWorkspaceAccountAccess.shared,
        installed: false,
        repositoryCount: 1,
      );

      expect(account.hasRepositoryAccess, isTrue);
      expect(account.accessKind, GitHubWorkspaceAccountAccess.shared);
    },
  );

  test('rejects incomplete workspace repository data', () {
    expect(
      () => parseGitHubWorkspace({
        'viewerLogin': 'bharath',
        'grantedScopes': ['read:org'],
        'installUrl': 'https://github.com/apps/sapphire/installations/new',
        'accounts': <Object>[],
        'repositories': [
          {'owner': 'acme', 'name': 'api'},
        ],
        'pullRequests': <Object>[],
        'warnings': <Object>[],
      }),
      throwsFormatException,
    );
  });

  test('accepts GitHub App user tokens without OAuth scope metadata', () {
    final workspace = parseGitHubWorkspace({
      'viewerLogin': 'bharath',
      'grantedScopes': <String>[],
      'oauthScopeMetadataAvailable': false,
      'installUrl': 'https://github.com/apps/sapphire/installations/new',
      'accounts': <Object>[],
      'repositories': <Object>[],
      'pullRequests': <Object>[],
      'warnings': <Object>[],
    });

    expect(workspace.oauthScopeMetadataAvailable, isFalse);
    expect(workspace.grantedScopes, isEmpty);
  });
}
