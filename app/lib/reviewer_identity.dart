import 'user_profile_data.dart';

/// Display-ready identity for the GitHub account reviewing a pull request.
class ReviewerIdentity {
  final String displayName;
  final String supportingText;
  final String initials;
  final String? avatarUrl;

  const ReviewerIdentity({
    required this.displayName,
    required this.supportingText,
    required this.initials,
    this.avatarUrl,
  });

  /// Builds a stable identity from the metadata Supabase receives from GitHub.
  factory ReviewerIdentity.fromMetadata({
    required Map<String, dynamic>? metadata,
    required String? email,
  }) {
    final username = _firstText(metadata, const [
      'user_name',
      'preferred_username',
      'username',
    ]);
    final fullName = _firstText(metadata, const ['full_name', 'name']);
    final cleanEmail = _nonEmptyText(email);
    final displayName = username != null
        ? '@$username'
        : fullName ?? cleanEmail ?? 'GitHub reviewer';
    final String supportingText;
    if (username != null && fullName != null) {
      supportingText = fullName;
    } else if (cleanEmail != null && displayName != cleanEmail) {
      supportingText = cleanEmail;
    } else {
      supportingText = 'Signed in with GitHub';
    }
    final initialSource = fullName ?? username ?? cleanEmail ?? 'G';

    return ReviewerIdentity(
      displayName: displayName,
      supportingText: supportingText,
      initials: _initialsFor(initialSource),
      avatarUrl: _safeAvatarUrl(metadata?['avatar_url']),
    );
  }

  factory ReviewerIdentity.fromProfile(UserProfile profile) {
    final detail = [
      profile.roleTitle,
      profile.company,
    ].whereType<String>().where((value) => value.isNotEmpty).join(' at ');
    return ReviewerIdentity(
      displayName: profile.displayName,
      supportingText: detail.isNotEmpty
          ? detail
          : profile.githubLogin == null
          ? 'Signed in with GitHub'
          : '@${profile.githubLogin}',
      initials: _initialsFor(profile.displayName),
      avatarUrl: _safeAvatarUrl(profile.avatarUrl),
    );
  }
}

/// Returns the first non-empty string found for the supplied metadata keys.
String? _firstText(Map<String, dynamic>? metadata, List<String> keys) {
  if (metadata == null) return null;
  for (final key in keys) {
    final value = _nonEmptyText(metadata[key]);
    if (value != null) return value;
  }
  return null;
}

/// Normalizes a dynamic value into non-empty display text.
String? _nonEmptyText(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

/// Produces one or two readable initials for an avatar fallback.
String _initialsFor(String value) {
  final initialValue = value.contains('@') ? value.split('@').first : value;
  final words = initialValue
      .replaceFirst('@', '')
      .split(RegExp(r'[^A-Za-z0-9]+'))
      .where((word) => word.isNotEmpty)
      .toList();
  if (words.isEmpty) return 'G';
  if (words.length == 1) return words.first.substring(0, 1).toUpperCase();
  return '${words.first[0]}${words.last[0]}'.toUpperCase();
}

/// Accepts only regular web URLs for remote account avatars.
String? _safeAvatarUrl(Object? value) {
  final text = _nonEmptyText(value);
  if (text == null) return null;
  final uri = Uri.tryParse(text);
  if (uri == null || !uri.hasAuthority) return null;
  if (uri.scheme != 'https' && uri.scheme != 'http') return null;
  return text;
}
