import 'package:diffstate/github_pr_control_contract.dart';
import 'package:test/test.dart';

void main() {
  test('parses a live GitHub pull request control snapshot', () {
    final snapshot = parseGitHubPullRequestSnapshot({
      'snapshot': {
        'pullRequest': {
          'number': 42,
          'title': 'Add merge center',
          'url': 'https://github.com/acme/product/pull/42',
          'state': 'open',
          'draft': false,
          'merged': false,
          'authorLogin': 'akhil',
          'headSha': 'a' * 40,
          'headRef': 'feature/merge-center',
          'baseRef': 'main',
          'mergeable': true,
          'mergeableState': 'clean',
          'rebaseable': true,
          'autoMergeEnabled': false,
          'updatedAt': '2026-08-31T10:00:00Z',
        },
        'repository': {
          'private': true,
          'url': 'https://github.com/acme/product',
          'mergeMethods': ['squash', 'merge'],
        },
        'viewer': {
          'login': 'bharath',
          'permission': 'maintain',
          'writeAccess': 'unknown',
          'writeScopeGranted': true,
          'canReview': true,
          'canRequestReview': true,
          'canMerge': true,
          'canUpdateBranch': true,
        },
        'gates': [
          {
            'name': 'build',
            'state': 'success',
            'description': 'Build passed',
            'detailsUrl': 'https://github.com/acme/product/actions/1',
            'required': true,
            'source': 'check',
          },
        ],
        'gateRequirementsKnown': true,
        'reviews': [
          {
            'login': 'reviewer',
            'avatarUrl': null,
            'state': 'approved',
            'submittedAt': '2026-08-31T10:01:00Z',
          },
        ],
        'requestedReviewers': [],
        'assignableReviewers': [
          {
            'login': 'second-reviewer',
            'avatarUrl': 'https://avatars.example.test/second-reviewer',
          },
        ],
        'reviewRequirements': {
          'requiredApprovals': 1,
          'approvalCount': 1,
          'changesRequestedCount': 0,
          'dismissStaleReviews': true,
          'requireCodeOwnerReviews': false,
        },
        'stack': [
          {
            'number': 42,
            'title': 'Add merge center',
            'draft': false,
            'url': 'https://github.com/acme/product/pull/42',
            'headRef': 'feature/merge-center',
            'baseRef': 'main',
            'relation': 'current',
            'depth': 0,
          },
        ],
        'blockedReasons': [],
        'installUrl': 'https://github.com/apps/sapphire-ai/installations/new',
        'fetchedAt': '2026-08-31T10:02:00Z',
      },
    });

    expect(snapshot.pullRequest.number, 42);
    expect(snapshot.viewer.canMerge, isTrue);
    expect(snapshot.viewer.canRequestReview, isTrue);
    expect(snapshot.assignableReviewers.single.login, 'second-reviewer');
    expect(snapshot.viewer.writeAccess, GitHubWriteAccess.unknown);
    expect(snapshot.gates.single.state, GitHubGateState.success);
    expect(snapshot.reviews.single.state, 'approved');
    expect(snapshot.stack.single.relation, 'current');
    expect(snapshot.nextDownstackPullRequest, isNull);
    expect(snapshot.nextUpstackPullRequest, isNull);
  });

  test('identifies the next pull requests in a stack merge sequence', () {
    final source = _minimalSnapshot();
    (source['snapshot'] as Map)['stack'] = [
      _stackItem(number: 10, relation: 'downstack', depth: -1),
      _stackItem(number: 11, relation: 'current', depth: 0),
      _stackItem(number: 12, relation: 'upstack', depth: 1),
    ];

    final snapshot = parseGitHubPullRequestSnapshot(source);

    expect(snapshot.nextDownstackPullRequest?.number, 10);
    expect(snapshot.nextUpstackPullRequest?.number, 12);
  });

  test('finds the signed-in viewer latest review case-insensitively', () {
    final source = _minimalSnapshot();
    (source['snapshot'] as Map)['reviews'] = [
      {
        'login': 'Reviewer',
        'avatarUrl': null,
        'state': 'approved',
        'submittedAt': '2026-08-31T10:01:00Z',
      },
    ];

    final snapshot = parseGitHubPullRequestSnapshot(source);

    expect(snapshot.viewerReview?.state, 'approved');
    expect(snapshot.viewerReviewRequested, isFalse);
  });

  test('distinguishes a re-review request from an existing decision', () {
    final source = _minimalSnapshot();
    (source['snapshot'] as Map)['reviews'] = [
      {
        'login': 'reviewer',
        'avatarUrl': null,
        'state': 'approved',
        'submittedAt': '2026-08-31T10:01:00Z',
      },
    ];
    (source['snapshot'] as Map)['requestedReviewers'] = [
      {'login': 'Reviewer', 'avatarUrl': null},
    ];

    final snapshot = parseGitHubPullRequestSnapshot(source);

    expect(snapshot.viewerReview?.state, 'approved');
    expect(snapshot.viewerReviewRequested, isTrue);
  });

  test('rejects unknown gate states', () {
    final invalid = _minimalSnapshot();
    (invalid['snapshot'] as Map)['gates'] = [
      {
        'name': 'build',
        'state': 'mystery',
        'description': null,
        'detailsUrl': null,
        'required': null,
      },
    ];
    expect(
      () => parseGitHubPullRequestSnapshot(invalid),
      throwsFormatException,
    );
  });

  test('accepts snapshots from an older reviewer contract', () {
    final source = _minimalSnapshot();
    final snapshotSource = source['snapshot'] as Map;
    final viewer = snapshotSource['viewer'] as Map;
    viewer.remove('canRequestReview');
    snapshotSource.remove('assignableReviewers');

    final snapshot = parseGitHubPullRequestSnapshot(source);

    expect(snapshot.viewer.canRequestReview, isFalse);
    expect(snapshot.assignableReviewers, isEmpty);
  });
}

Map<String, Object> _minimalSnapshot() => {
  'snapshot': {
    'pullRequest': {
      'number': 1,
      'title': 'PR',
      'url': 'https://example.test/pr/1',
      'state': 'open',
      'draft': false,
      'merged': false,
      'authorLogin': 'author',
      'headSha': 'a' * 40,
      'headRef': 'feature',
      'baseRef': 'main',
      'mergeable': null,
      'mergeableState': 'unknown',
      'rebaseable': null,
      'autoMergeEnabled': false,
      'updatedAt': '2026-08-31T10:00:00Z',
    },
    'repository': {
      'private': false,
      'url': 'https://example.test',
      'mergeMethods': ['squash'],
    },
    'viewer': {
      'login': 'reviewer',
      'permission': 'pull',
      'writeAccess': 'missing',
      'writeScopeGranted': false,
      'canReview': false,
      'canRequestReview': false,
      'canMerge': false,
      'canUpdateBranch': false,
    },
    'gates': <Object>[],
    'gateRequirementsKnown': false,
    'reviews': <Object>[],
    'requestedReviewers': <Object>[],
    'assignableReviewers': <Object>[],
    'reviewRequirements': {
      'requiredApprovals': null,
      'approvalCount': 0,
      'changesRequestedCount': 0,
      'dismissStaleReviews': null,
      'requireCodeOwnerReviews': null,
    },
    'stack': <Object>[],
    'blockedReasons': ['GitHub is calculating mergeability.'],
    'installUrl': 'https://example.test/install',
    'fetchedAt': '2026-08-31T10:01:00Z',
  },
};

Map<String, Object> _stackItem({
  required int number,
  required String relation,
  required int depth,
}) => {
  'number': number,
  'title': 'PR $number',
  'draft': false,
  'url': 'https://example.test/pr/$number',
  'headRef': 'feature-$number',
  'baseRef': number == 10 ? 'main' : 'feature-${number - 1}',
  'relation': relation,
  'depth': depth,
};
