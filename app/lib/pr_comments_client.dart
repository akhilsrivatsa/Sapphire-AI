import 'dart:async';

import 'package:supabase/supabase.dart';

import 'auth.dart';
import 'pr_comments_contract.dart';
import 'supabase_client.dart';

export 'pr_comments_contract.dart';

class PullRequestCommentsException implements Exception {
  final String code;
  final String message;
  final bool reconnectRequired;

  const PullRequestCommentsException({
    required this.code,
    required this.message,
    this.reconnectRequired = false,
  });

  @override
  String toString() => message;
}

/// Reads and writes a pull request's conversation via the
/// `github-pr-comments` Edge Function. Every write goes out under the
/// signed-in reviewer's own GitHub token, so GitHub attributes it to them.
class PullRequestCommentsClient {
  const PullRequestCommentsClient();

  Future<List<PullRequestCommentThread>> list({
    required String owner,
    required String repo,
    required int number,
  }) async {
    final source = await _invoke(
      body: {'action': 'list', 'owner': owner, 'repo': repo, 'number': number},
    );
    return parsePullRequestCommentThreads(source);
  }

  /// Posts a new top-level PR comment, not tied to any file.
  Future<String> createGeneralComment({
    required String owner,
    required String repo,
    required int number,
    required String body,
  }) => _createThread(
    owner: owner,
    repo: repo,
    number: number,
    body: {'action': 'create', 'body': body},
  );

  /// Posts a new inline comment on a specific diff line.
  Future<String> createInlineComment({
    required String owner,
    required String repo,
    required int number,
    required String body,
    required String filePath,
    required int line,
    required String side,
    required String commitSha,
  }) => _createThread(
    owner: owner,
    repo: repo,
    number: number,
    body: {
      'action': 'create',
      'body': body,
      'filePath': filePath,
      'line': line,
      'side': side,
      'commitSha': commitSha,
    },
  );

  Future<String> _createThread({
    required String owner,
    required String repo,
    required int number,
    required Map<String, Object?> body,
  }) async {
    final source = await _invoke(
      body: {'owner': owner, 'repo': repo, 'number': number, ...body},
    );
    final data = source is Map ? source : const {};
    final threadId = data['threadId'];
    if (threadId is! String) {
      throw const PullRequestCommentsException(
        code: 'comments_unavailable',
        message: 'GitHub did not confirm the new comment.',
      );
    }
    return threadId;
  }

  /// Replies into an existing inline thread. `commentId` is the numeric
  /// GitHub id of that thread's opening comment
  /// (`PullRequestCommentThread.replyTargetCommentId`).
  Future<String> reply({
    required String owner,
    required String repo,
    required int number,
    required int commentId,
    required String body,
  }) async {
    final source = await _invoke(
      body: {
        'owner': owner,
        'repo': repo,
        'number': number,
        'action': 'reply',
        'commentId': commentId,
        'body': body,
      },
    );
    final data = source is Map ? source : const {};
    final replyId = data['replyId'];
    if (replyId is! String) {
      throw const PullRequestCommentsException(
        code: 'comments_unavailable',
        message: 'GitHub did not confirm the reply.',
      );
    }
    return replyId;
  }

  Future<void> resolveThread({
    required String owner,
    required String repo,
    required int number,
    required String threadId,
  }) => _invoke(
    body: {
      'owner': owner,
      'repo': repo,
      'number': number,
      'action': 'resolve_thread',
      'threadId': threadId,
    },
  );

  Future<void> unresolveThread({
    required String owner,
    required String repo,
    required int number,
    required String threadId,
  }) => _invoke(
    body: {
      'owner': owner,
      'repo': repo,
      'number': number,
      'action': 'unresolve_thread',
      'threadId': threadId,
    },
  );

  Future<Object?> _invoke({required Map<String, Object?> body}) async {
    final providerToken = currentGitHubProviderToken();
    if (providerToken == null || providerToken.isEmpty) {
      throw const PullRequestCommentsException(
        code: 'github_reconnect_required',
        message: 'Reconnect GitHub to load and post pull request comments.',
        reconnectRequired: true,
      );
    }
    try {
      final response = await supabase.functions
          .invoke(
            'github-pr-comments',
            body: body,
            headers: {'x-github-token': providerToken},
          )
          .timeout(const Duration(seconds: 25));
      return response.data;
    } on FunctionException catch (error) {
      final details = error.details;
      final code = details is Map && details['error'] is String
          ? details['error'] as String
          : 'comments_unavailable';
      final message = details is Map && details['message'] is String
          ? details['message'] as String
          : _messageForCode(code);
      throw PullRequestCommentsException(
        code: code,
        message: message,
        reconnectRequired: code == 'github_reconnect_required',
      );
    } on TimeoutException {
      throw const PullRequestCommentsException(
        code: 'timeout',
        message: 'GitHub took too long to respond. Try again.',
      );
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const PullRequestCommentsException(
        code: 'comments_unavailable',
        message: 'Pull request comments are temporarily unavailable.',
      );
    }
  }
}

String _messageForCode(String code) => switch (code) {
  'github_reconnect_required' =>
    'Reconnect GitHub to load and post pull request comments.',
  'not_installed' =>
    'Install the SapphireAI GitHub App on this repository first.',
  _ => 'GitHub could not complete this action.',
};
