import 'supabase_client.dart';
import 'user_profile_data.dart';

/// Maintains the app-facing profile row for the authenticated Supabase user.
/// Authentication credentials remain exclusively in Supabase Auth.
Future<UserProfile?> syncCurrentUserProfile() async {
  final user = supabase.auth.currentUser;
  if (user == null) return null;
  final existing = await supabase
      .from('profiles')
      .select('display_name')
      .eq('id', user.id)
      .maybeSingle();
  if (existing == null) {
    await supabase
        .from('profiles')
        .insert(
          userProfilePayload(userId: user.id, metadata: user.userMetadata),
        );
  } else {
    await supabase
        .from('profiles')
        .update(
          providerProfileUpdatePayload(
            metadata: user.userMetadata,
            existingDisplayName: existing['display_name'] as String?,
          ),
        )
        .eq('id', user.id);
  }
  return loadCurrentUserProfile();
}

Future<UserProfile> loadCurrentUserProfile() async {
  final user = supabase.auth.currentUser;
  if (user == null) throw StateError('No authenticated user.');
  final response = await supabase
      .from('profiles')
      .select(
        'id, github_login, display_name, avatar_url, role_title, company, review_focus, plan, trial_ends_at, created_at, updated_at',
      )
      .eq('id', user.id)
      .single();
  return parseUserProfile(response);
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
      .select(
        'id, github_login, display_name, avatar_url, role_title, company, review_focus, plan, trial_ends_at, created_at, updated_at',
      )
      .single();
  return parseUserProfile(response);
}
