import 'package:supabase/supabase.dart';

import 'auth_storage.dart';

// These are the project's public URL and "publishable" key — meant to be
// embedded in client-side code (that's the whole point of this key type),
// so there's nothing sensitive about hardcoding them here.
const _supabaseUrl = 'https://vtndflbwyjhpxdmuxzlb.supabase.co';
const _supabaseAnonKey = 'sb_publishable_gmwgxT_KNxkOKQlMGRo01A_vz876R32';

final supabase = SupabaseClient(
  _supabaseUrl,
  _supabaseAnonKey,
  authOptions: const AuthClientOptions(pkceAsyncStorage: BrowserAuthStorage()),
);
