import 'package:diffstate/pr_comments_contract.dart';
import 'package:test/test.dart';

void main() {
  test('parses a general PR comment and an inline thread with a reply', () {
    final threads = parsePullRequestCommentThreads({
      'threads': [
        {
          'id': 'issue:1',
          'kind': 'issue',
          'author': {'login': 'akhil', 'avatarUrl': null},
          'body': 'Looks great overall.',
          'createdAt': '2026-09-01T10:00:00Z',
          'updatedAt': '2026-09-01T10:00:00Z',
          'filePath': null,
          'line': null,
          'side': null,
          'resolved': null,
          'resolvedBy': null,
          'graphqlThreadId': null,
          'url': 'https://github.com/acme/product/pull/50#issuecomment-1',
          'replies': [],
        },
        {
          'id': 'review:2',
          'kind': 'review',
          'author': {
            'login': 'bharath',
            'avatarUrl': 'https://avatars.example.test/bharath',
          },
          'body': 'Should this handle the empty-list case?',
          'createdAt': '2026-09-01T11:00:00Z',
          'updatedAt': '2026-09-01T11:00:00Z',
          'filePath': 'app/lib/reminder.dart',
          'line': 42,
          'side': 'RIGHT',
          'resolved': false,
          'resolvedBy': null,
          'graphqlThreadId': 'PRRT_abc123',
          'url': 'https://github.com/acme/product/pull/50#discussion_r2',
          'replies': [
            {
              'id': 'review:3',
              'author': {'login': 'akhil', 'avatarUrl': null},
              'body': 'Good catch, fixed.',
              'createdAt': '2026-09-01T11:05:00Z',
              'updatedAt': '2026-09-01T11:05:00Z',
              'url': 'https://github.com/acme/product/pull/50#discussion_r3',
            },
          ],
        },
      ],
    });

    expect(threads, hasLength(2));

    final general = threads[0];
    expect(general.kind, PullRequestCommentKind.general);
    expect(general.author.login, 'akhil');
    expect(general.filePath, isNull);
    expect(general.resolved, isNull);
    expect(general.replyTargetCommentId, isNull);
    expect(general.canToggleResolved, isFalse);
    expect(general.replies, isEmpty);

    final inline = threads[1];
    expect(inline.kind, PullRequestCommentKind.inline);
    expect(inline.filePath, 'app/lib/reminder.dart');
    expect(inline.line, 42);
    expect(inline.side, 'RIGHT');
    expect(inline.resolved, isFalse);
    expect(inline.graphqlThreadId, 'PRRT_abc123');
    expect(inline.replyTargetCommentId, 2);
    expect(inline.canToggleResolved, isTrue);
    expect(inline.replies, hasLength(1));
    expect(inline.replies.single.body, 'Good catch, fixed.');
  });

  test('a resolved thread with no graphql thread id cannot be toggled', () {
    final threads = parsePullRequestCommentThreads({
      'threads': [
        {
          'id': 'review:9',
          'kind': 'review',
          'author': {'login': 'akhil', 'avatarUrl': null},
          'body': 'Old comment from before resolution tracking existed.',
          'createdAt': '2026-01-01T00:00:00Z',
          'updatedAt': '2026-01-01T00:00:00Z',
          'filePath': 'app/lib/reminder.dart',
          'line': 7,
          'side': 'RIGHT',
          'resolved': true,
          'resolvedBy': 'akhil',
          'graphqlThreadId': null,
          'url': 'https://github.com/acme/product/pull/50#discussion_r9',
          'replies': [],
        },
      ],
    });

    final thread = threads.single;
    expect(thread.resolved, isTrue);
    expect(thread.canToggleResolved, isFalse);
    expect(thread.replyTargetCommentId, 9);
  });

  test('rejects a response with no threads list', () {
    expect(
      () => parsePullRequestCommentThreads({'nope': true}),
      throwsFormatException,
    );
  });
}
