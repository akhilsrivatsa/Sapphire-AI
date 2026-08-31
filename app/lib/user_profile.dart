import 'supabase_client.dart';
import 'user_profile_data.dart';

const _profileSelection =
    'id, github_login, display_name, avatar_url, role_title, company, review_focus, plan, trial_ends_at, created_at, updated_at';
const _profileCacheLifetime = Duration(minutes: 5);

UserProfile? _cachedProfile;
String? _cachedProfileUserId;
DateTime? _profileCachedAt;
Future<UserProfile?>? _profileSync;

UserProfile? get cachedCurrentUserProfile {
  final user = supabase.auth.currentUser;
  if (user == null || user.id != _cachedProfileUserId) return null;
  return _cachedProfile;
}

/// Maintains the app-facing profile row for the authenticated Supabase user.
/// Authentication credentials remain exclusively in Supabase Auth.
Future<UserProfile?> syncCurrentUserProfile({bool forceRefresh = false}) {
  final user = supabase.auth.currentUser;
  if (user == null) return Future.value();
  if (!forceRefresh && _profileCacheIsFresh(user.id)) {
    return Future.value(_cachedProfile);
  }
  final pending = _profileSync;
  if (pending != null && user.id == _cachedProfileUserId) return pending;
  _cachedProfileUserId = user.id;
  final sync = _syncProfile(user.id, user.userMetadata);
  _profileSync = sync;
  return sync.whenComplete(() {
    if (identical(_profileSync, sync)) _profileSync = null;
  });
}

Future<UserProfile> _syncProfile(
  String userId,
  Map<String, dynamic>? metadata,
) async {
  final existing = await supabase
      .from('profiles')
      .select(_profileSelection)
      .eq('id', userId)
      .maybeSingle();
  late final Map<dynamic, dynamic> response;
  if (existing == null) {
    response = await supabase
        .from('profiles')
        .insert(userProfilePayload(userId: userId, metadata: metadata))
        .select(_profileSelection)
        .single();
  } else {
    final update = providerProfileUpdatePayload(
      metadata: metadata,
      existingDisplayName: existing['display_name'] as String?,
    );
    final providerChanged =
        existing['github_login'] != update['github_login'] ||
        existing['avatar_url'] != update['avatar_url'] ||
        update.containsKey('display_name') &&
            existing['display_name'] != update['display_name'];
    response = providerChanged
        ? await supabase
              .from('profiles')
              .update(update)
              .eq('id', userId)
              .select(_profileSelection)
              .single()
        : existing;
  }
  final profile = parseUserProfile(response);
  _cacheProfile(profile);
  return profile;
}

Future<UserProfile> loadCurrentUserProfile({bool forceRefresh = false}) async {
  final user = supabase.auth.currentUser;
  if (user == null) throw StateError('No authenticated user.');
  if (!forceRefresh && _profileCacheIsFresh(user.id)) return _cachedProfile!;
  final response = await supabase
      .from('profiles')
      .select(_profileSelection)
      .eq('id', user.id)
      .single();
  final profile = parseUserProfile(response);
  _cacheProfile(profile);
  return profile;
}

Future<UserProfile> updateCurrentUserProfile({
  required String displayName,
  required String roleTitle,
  required String company,
  required ReviewFocus reviewFocus,
}) async {
  final user = supabase.auth.currentUser;
  if (user == null) throw StateError('No authenticated user.');
  final response = await supabase
      .from('profiles')
      .update(
        editableProfilePayload(
          displayName: displayName,
          roleTitle: roleTitle,
          company: company,
          reviewFocus: reviewFocus,
        ),
      )
      .eq('id', user.id)
      .select(_profileSelection)
      .single();
  final profile = parseUserProfile(response);
  _cacheProfile(profile);
  return profile;
}

bool _profileCacheIsFresh(String userId) {
  final cachedAt = _profileCachedAt;
  return _cachedProfile != null &&
      _cachedProfileUserId == userId &&
      cachedAt != null &&
      DateTime.now().difference(cachedAt) < _profileCacheLifetime;
}

void _cacheProfile(UserProfile profile) {
  _cachedProfile = profile;
  _cachedProfileUserId = profile.id;
  _profileCachedAt = DateTime.now();
}
