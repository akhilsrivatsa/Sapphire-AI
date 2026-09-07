/// A pull request's conversation: general PR comments and inline comments
/// left on specific diff lines, each grouped with its replies. Parsed from
/// the `github-pr-comments` Edge Function's response.
enum PullRequestCommentKind { general, inline }

class PullRequestCommentAuthor {
  final String login;
  final String? avatarUrl;

  const PullRequestCommentAuthor({
    required this.login,
    required this.avatarUrl,
  });
}

/// One reply inside a thread. Replies always inherit their parent thread's
/// file/line -- GitHub has no concept of a reply moving to a different
/// spot.
class PullRequestCommentReply {
  final String id;
  final PullRequestCommentAuthor author;
  final String body;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String url;

  const PullRequestCommentReply({
    required this.id,
    required this.author,
    required this.body,
    required this.createdAt,
    required this.updatedAt,
    required this.url,
  });
}

/// One conversation thread: either a general PR comment (not tied to any
/// file) or an inline comment on a specific diff line, plus every reply
/// under it. `resolved` is null for a general comment -- GitHub has no
/// resolved/unresolved concept outside inline review threads.
class PullRequestCommentThread {
  final String id;
  final PullRequestCommentKind kind;
  final PullRequestCommentAuthor author;
  final String body;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String? filePath;
  final int? line;
  final String? side;
  final bool? resolved;
  final String? resolvedBy;
  final String? graphqlThreadId;
  final String url;
  final List<PullRequestCommentReply> replies;

  const PullRequestCommentThread({
    required this.id,
    required this.kind,
    required this.author,
    required this.body,
    required this.createdAt,
    required this.updatedAt,
    required this.filePath,
    required this.line,
    required this.side,
    required this.resolved,
    required this.resolvedBy,
    required this.graphqlThreadId,
    required this.url,
    required this.replies,
  });

  /// The numeric GitHub comment id this thread's opening comment has --
  /// needed to reply to it. `null` for a general PR comment, which GitHub
  /// has no reply endpoint for.
  int? get replyTargetCommentId {
    if (kind != PullRequestCommentKind.inline) return null;
    final withoutPrefix = id.startsWith('review:') ? id.substring(7) : id;
    return int.tryParse(withoutPrefix);
  }

  /// Whether this thread can be resolved/reopened at all -- only inline
  /// threads GitHub has actually assigned a GraphQL thread id to.
  bool get canToggleResolved =>
      kind == PullRequestCommentKind.inline && graphqlThreadId != null;
}

List<PullRequestCommentThread> parsePullRequestCommentThreads(Object? source) {
  final root = _map(source, 'GitHub comments response');
  return _list(root, 'threads').map((raw) {
    final thread = _map(raw, 'comment thread');
    return PullRequestCommentThread(
      id: _string(thread, 'id'),
      kind: switch (_string(thread, 'kind')) {
        'issue' => PullRequestCommentKind.general,
        'review' => PullRequestCommentKind.inline,
        _ => throw const FormatException('Invalid comment thread kind.'),
      },
      author: _author(thread),
      body: _string(thread, 'body'),
      createdAt: _date(thread, 'createdAt'),
      updatedAt: _date(thread, 'updatedAt'),
      filePath: _nullableString(thread, 'filePath'),
      line: _nullableInt(thread, 'line'),
      side: _nullableString(thread, 'side'),
      resolved: _nullableBool(thread, 'resolved'),
      resolvedBy: _nullableString(thread, 'resolvedBy'),
      graphqlThreadId: _nullableString(thread, 'graphqlThreadId'),
      url: _string(thread, 'url'),
      replies: _list(thread, 'replies').map((rawReply) {
        final reply = _map(rawReply, 'comment reply');
        return PullRequestCommentReply(
          id: _string(reply, 'id'),
          author: _author(reply),
          body: _string(reply, 'body'),
          createdAt: _date(reply, 'createdAt'),
          updatedAt: _date(reply, 'updatedAt'),
          url: _string(reply, 'url'),
        );
      }).toList(),
    );
  }).toList();
}

PullRequestCommentAuthor _author(Map source) {
  final author = _map(source['author'], 'comment author');
  return PullRequestCommentAuthor(
    login: _string(author, 'login'),
    avatarUrl: _nullableString(author, 'avatarUrl'),
  );
}

Map _map(Object? value, String label) {
  if (value is! Map) throw FormatException('Invalid $label.');
  return value;
}

List _list(Map source, String key) {
  final value = source[key];
  if (value is! List) throw FormatException('Invalid $key.');
  return value;
}

String _string(Map source, String key) {
  final value = source[key];
  if (value is! String) throw FormatException('Invalid $key.');
  return value;
}

String? _nullableString(Map source, String key) {
  final value = source[key];
  if (value != null && value is! String) throw FormatException('Invalid $key.');
  return value as String?;
}

bool? _nullableBool(Map source, String key) {
  final value = source[key];
  if (value != null && value is! bool) throw FormatException('Invalid $key.');
  return value as bool?;
}

int? _nullableInt(Map source, String key) {
  final value = source[key];
  if (value != null && value is! int) throw FormatException('Invalid $key.');
  return value as int?;
}

DateTime _date(Map source, String key) {
  final value = DateTime.tryParse(_string(source, key));
  if (value == null) throw FormatException('Invalid $key.');
  return value;
}
