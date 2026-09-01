import 'package:diffstate/adapters/pull_request_feed_contract.dart';
import 'package:test/test.dart';

void main() {
  test('parses the private PR feed backend contract', () {
    final pullRequests = parsePrivatePullRequestFeed({
      'pullRequests': [
        {
          'number': 42,
          'title': 'Use the live review queue',
          'updatedAt': '2026-08-29T20:00:00Z',
          'authorLogin': 'octocat',
          'requestedReviewerLogins': ['reviewer-one'],
          'reviews': [
            {'login': 'reviewer-two', 'state': 'approved'},
          ],
          'reviewSyncComplete': true,
        },
      ],
    });

    expect(pullRequests.single.number, 42);
    expect(pullRequests.single.authorLogin, 'octocat');
    expect(pullRequests.single.requestedReviewerLogins, ['reviewer-one']);
    expect(pullRequests.single.reviews.single.login, 'reviewer-two');
    expect(pullRequests.single.approvalCount, 1);
    expect(pullRequests.single.reviewSyncComplete, isTrue);
  });

  test('treats legacy feed responses as unsynchronized review data', () {
    final pullRequests = parsePrivatePullRequestFeed({
      'pullRequests': [
        {
          'number': 42,
          'title': 'Legacy item',
          'updatedAt': '2026-08-29T20:00:00Z',
          'authorLogin': 'octocat',
          'requestedReviewerLogins': <String>[],
        },
      ],
    });

    expect(pullRequests.single.reviews, isEmpty);
    expect(pullRequests.single.reviewSyncComplete, isFalse);
  });

  test('rejects feed items without reviewer metadata', () {
    expect(
      () => parsePrivatePullRequestFeed({
        'pullRequests': [
          {
            'number': 42,
            'title': 'Incomplete item',
            'updatedAt': '2026-08-29T20:00:00Z',
            'authorLogin': 'octocat',
          },
        ],
      }),
      throwsFormatException,
    );
  });

  test('rejects a response without the pullRequests collection', () {
    expect(
      () => parsePrivatePullRequestFeed({'items': []}),
      throwsFormatException,
    );
  });
}
