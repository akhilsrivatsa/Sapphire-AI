import 'supabase_client.dart';
import 'trial_entitlement_data.dart';

export 'trial_entitlement_data.dart';

const _trialCacheLifetime = Duration(minutes: 5);
TrialEntitlement? _cachedEntitlement;
String? _cachedEntitlementUserId;
DateTime? _entitlementCachedAt;
Future<TrialEntitlement>? _entitlementLoad;

TrialEntitlement? get cachedTrialEntitlement {
  final user = supabase.auth.currentUser;
  if (user == null || user.id != _cachedEntitlementUserId) return null;
  return _cachedEntitlement;
}

Future<TrialEntitlement> loadTrialEntitlement({bool forceRefresh = false}) {
  final user = supabase.auth.currentUser;
  if (user == null) throw StateError('No authenticated user.');
  if (!forceRefresh && _trialCacheIsFresh(user.id)) {
    return Future.value(_cachedEntitlement!);
  }
  final pending = _entitlementLoad;
  if (pending != null && user.id == _cachedEntitlementUserId) return pending;
  _cachedEntitlementUserId = user.id;
  final load = _loadTrialEntitlement(user.id);
  _entitlementLoad = load;
  return load.whenComplete(() {
    if (identical(_entitlementLoad, load)) _entitlementLoad = null;
  });
}

Future<TrialEntitlement> _loadTrialEntitlement(String userId) async {
  final response = await supabase
      .from('profiles')
      .select(
        'plan, trial_started_at, trial_ends_at, selected_repository_owner, selected_repository_name',
      )
      .eq('id', userId)
      .single();
  final entitlement = parseTrialEntitlement(response);
  _cachedEntitlement = entitlement;
  _entitlementCachedAt = DateTime.now();
  return entitlement;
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
  final cached = cachedTrialEntitlement;
  if (cached != null) {
    _cachedEntitlement = TrialEntitlement(
      plan: cached.plan,
      startedAt: cached.startedAt,
      endsAt: cached.endsAt,
      selectedRepositoryOwner: owner,
      selectedRepositoryName: name,
    );
    _entitlementCachedAt = DateTime.now();
  }
}

bool _trialCacheIsFresh(String userId) {
  final cachedAt = _entitlementCachedAt;
  return _cachedEntitlement != null &&
      _cachedEntitlementUserId == userId &&
      cachedAt != null &&
      DateTime.now().difference(cachedAt) < _trialCacheLifetime;
}
