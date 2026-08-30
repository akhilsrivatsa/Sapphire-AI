import 'supabase_client.dart';
import 'user_profile_data.dart';

/// Maintains the app-facing profile row for the authenticated Supabase user.
/// Authentication credentials remain exclusively in Supabase Auth.
Future<void> syncCurrentUserProfile() async {
  final user = supabase.auth.currentUser;
  if (user == null) return;
  await supabase
      .from('profiles')
      .upsert(
        userProfilePayload(userId: user.id, metadata: user.userMetadata),
        onConflict: 'id',
      );
}
