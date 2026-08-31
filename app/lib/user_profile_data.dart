enum ReviewFocus {
  balanced(
    'Balanced',
    'A broad pass across correctness, clarity, risk, and maintainability.',
  ),
  correctness(
    'Correctness',
    'Prioritize behavior, edge cases, and regressions.',
  ),
  security(
    'Security',
    'Prioritize trust boundaries, data handling, and abuse.',
  ),
  performance(
    'Performance',
    'Prioritize latency, resource use, and scaling characteristics.',
  ),
  maintainability(
    'Maintainability',
    'Prioritize readability, architecture, and long-term ownership.',
  );

  final String label;
  final String description;
  const ReviewFocus(this.label, this.description);
}

class UserProfile {
  final String id;
  final String? githubLogin;
  final String displayName;
  final String? avatarUrl;
  final String? roleTitle;
  final String? company;
  final ReviewFocus reviewFocus;
  final String plan;
  final DateTime trialEndsAt;
  final DateTime createdAt;
  final DateTime updatedAt;

  const UserProfile({
    required this.id,
    required this.githubLogin,
    required this.displayName,
    required this.avatarUrl,
    required this.roleTitle,
    required this.company,
    required this.reviewFocus,
    required this.plan,
    required this.trialEndsAt,
    required this.createdAt,
    required this.updatedAt,
  });
}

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

Map<String, dynamic> providerProfileUpdatePayload({
  required Map<String, dynamic>? metadata,
  required String? existingDisplayName,
}) {
  final source = userProfilePayload(
    userId: 'provider-sync',
    metadata: metadata,
  );
  return {
    'github_login': source['github_login'],
    'avatar_url': source['avatar_url'],
    if (_optionalText(existingDisplayName) == null)
      'display_name': source['display_name'],
    'updated_at': DateTime.now().toUtc().toIso8601String(),
  };
}

Map<String, dynamic> editableProfilePayload({
  required String displayName,
  required String roleTitle,
  required String company,
  required ReviewFocus reviewFocus,
}) {
  final normalizedName = displayName.trim();
  if (normalizedName.isEmpty || normalizedName.length > 80) {
    throw const FormatException(
      'Display name must be between 1 and 80 characters.',
    );
  }
  final normalizedRole = _limitedOptionalText(roleTitle, 'Role');
  final normalizedCompany = _limitedOptionalText(company, 'Company');
  return {
    'display_name': normalizedName,
    'role_title': normalizedRole,
    'company': normalizedCompany,
    'review_focus': reviewFocus.name,
    'updated_at': DateTime.now().toUtc().toIso8601String(),
  };
}

UserProfile parseUserProfile(Map<dynamic, dynamic> source) {
  final id = _optionalText(source['id']);
  final githubLogin = _optionalText(source['github_login']);
  final displayName =
      _optionalText(source['display_name']) ?? githubLogin ?? 'GitHub reviewer';
  final plan = _optionalText(source['plan']);
  final reviewFocusName = _optionalText(source['review_focus']) ?? 'balanced';
  final trialEndsAt = DateTime.tryParse('${source['trial_ends_at'] ?? ''}');
  final createdAt = DateTime.tryParse('${source['created_at'] ?? ''}');
  final updatedAt = DateTime.tryParse('${source['updated_at'] ?? ''}');
  if (id == null ||
      plan == null ||
      !const {'trial', 'team'}.contains(plan) ||
      trialEndsAt == null ||
      createdAt == null ||
      updatedAt == null) {
    throw const FormatException('Invalid SapphireAI profile.');
  }
  final reviewFocus = ReviewFocus.values
      .where((focus) => focus.name == reviewFocusName)
      .firstOrNull;
  if (reviewFocus == null) {
    throw const FormatException('Invalid review focus.');
  }
  return UserProfile(
    id: id,
    githubLogin: githubLogin,
    displayName: displayName,
    avatarUrl: _safeWebUrl(source['avatar_url']),
    roleTitle: _optionalText(source['role_title']),
    company: _optionalText(source['company']),
    reviewFocus: reviewFocus,
    plan: plan,
    trialEndsAt: trialEndsAt.toUtc(),
    createdAt: createdAt.toUtc(),
    updatedAt: updatedAt.toUtc(),
  );
}

String? _limitedOptionalText(String value, String label) {
  final normalized = _optionalText(value);
  if (normalized != null && normalized.length > 80) {
    throw FormatException('$label must be 80 characters or fewer.');
  }
  return normalized;
}

String? _optionalText(Object? value) {
  if (value is! String) return null;
  final normalized = value.trim();
  return normalized.isEmpty ? null : normalized;
}

String? _safeWebUrl(Object? value) {
  final text = _optionalText(value);
  if (text == null) return null;
  final uri = Uri.tryParse(text);
  if (uri == null || !uri.hasAuthority) return null;
  if (uri.scheme != 'https' && uri.scheme != 'http') return null;
  return text;
}
