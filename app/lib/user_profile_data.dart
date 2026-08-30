Map<String, dynamic> userProfilePayload({
  required String userId,
  required Map<String, dynamic>? metadata,
}) {
  String? text(String key) {
    final value = metadata?[key];
    if (value is! String || value.trim().isEmpty) return null;
    return value.trim();
  }

  final githubLogin =
      text('user_name') ?? text('preferred_username') ?? text('username');
  final displayName = text('full_name') ?? text('name') ?? githubLogin;

  return {
    'id': userId,
    'github_login': githubLogin,
    'display_name': displayName,
    'avatar_url': text('avatar_url'),
    'updated_at': DateTime.now().toUtc().toIso8601String(),
  };
}
