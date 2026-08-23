import 'package:supabase/supabase.dart';

// Set at compile time: `dart compile js -DSUPABASE_URL=... -DSUPABASE_ANON_KEY=...`
// (or the equivalent --define flags via webdev/build_runner during `webdev serve`).
const _supabaseUrl = String.fromEnvironment('SUPABASE_URL');
const _supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

final supabase = SupabaseClient(
  _supabaseUrl.isEmpty ? 'https://placeholder.supabase.co' : _supabaseUrl,
  _supabaseAnonKey.isEmpty ? 'placeholder-anon-key' : _supabaseAnonKey,
);

bool get supabaseConfigured => _supabaseUrl.isNotEmpty && _supabaseAnonKey.isNotEmpty;
