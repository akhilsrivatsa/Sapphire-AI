import 'supabase_client.dart';
import 'trial_entitlement_data.dart';

export 'trial_entitlement_data.dart';

Future<TrialEntitlement> loadTrialEntitlement() async {
  final user = supabase.auth.currentUser;
  if (user == null) throw StateError('No authenticated user.');
  final response = await supabase
      .from('profiles')
      .select(
        'plan, trial_started_at, trial_ends_at, selected_repository_owner, selected_repository_name',
      )
      .eq('id', user.id)
      .single();
  return parseTrialEntitlement(response);
}

Future<void> selectTrialRepository({
  required String owner,
  required String name,
}) async {
  final user = supabase.auth.currentUser;
  if (user == null) throw StateError('No authenticated user.');
  await supabase
      .from('profiles')
      .update({
        'selected_repository_owner': owner,
        'selected_repository_name': name,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      })
      .eq('id', user.id);
}
