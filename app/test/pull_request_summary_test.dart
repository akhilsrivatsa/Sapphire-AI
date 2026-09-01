import 'package:diffstate/adapters/code_host.dart';
import 'package:test/test.dart';

void main() {
  PullRequestSummary summary({
    List<String> requested = const [],
    List<PullRequestReviewSummary> reviews = const [],
  }) => PullRequestSummary(
    repositoryOwner: 'acme',
    repositoryName: 'product',
    number: 7,
    title: 'Keep review state consistent',
    updatedAt: DateTime.utc(2026, 8, 31),
    authorLogin: 'author',
    requestedReviewerLogins: requested,
    reviews: reviews,
    reviewSyncComplete: true,
  );

  test('completed approval satisfies a viewer review request', () {
    final pullRequest = summary(
      reviews: const [
        PullRequestReviewSummary(login: 'bharath', state: 'approved'),
      ],
    );

    expect(pullRequest.needsReviewFrom('BHARATH'), isFalse);
    expect(pullRequest.reviewBy('bharath')?.state, 'approved');
    expect(pullRequest.approvalCount, 1);
  });

  test('an explicit re-review request remains actionable', () {
    final pullRequest = summary(
      requested: ['Bharath'],
      reviews: const [
        PullRequestReviewSummary(login: 'bharath', state: 'approved'),
      ],
    );

    expect(pullRequest.needsReviewFrom('bharath'), isTrue);
  });

  test('pending assignment remains in needs-review filter', () {
    final pullRequest = summary(requested: ['bharath']);

    expect(pullRequest.needsReviewFrom('Bharath'), isTrue);
  });

  test('change request is a submitted review decision', () {
    final pullRequest = summary(
      reviews: const [
        PullRequestReviewSummary(login: 'bharath', state: 'changes_requested'),
      ],
    );

    expect(pullRequest.needsReviewFrom('bharath'), isFalse);
    expect(pullRequest.changesRequestedCount, 1);
  });
}
