class TrialEntitlement {
  final String plan;
  final DateTime startedAt;
  final DateTime endsAt;
  final String? selectedRepositoryOwner;
  final String? selectedRepositoryName;

  const TrialEntitlement({
    required this.plan,
    required this.startedAt,
    required this.endsAt,
    required this.selectedRepositoryOwner,
    required this.selectedRepositoryName,
  });

  bool get isPaid => plan == 'team';

  bool isActiveAt(DateTime now) => isPaid || now.toUtc().isBefore(endsAt);

  int daysRemainingAt(DateTime now) {
    if (isPaid) return 0;
    final difference = endsAt.difference(now.toUtc());
    if (difference.isNegative) return 0;
    return (difference.inHours / 24).ceil();
  }

  String? get selectedRepositorySlug {
    final owner = selectedRepositoryOwner;
    final name = selectedRepositoryName;
    if (owner == null || name == null) return null;
    return '$owner/$name';
  }
}

TrialEntitlement parseTrialEntitlement(Map<dynamic, dynamic> source) {
  final plan = source['plan'];
  final startedAt = DateTime.tryParse('${source['trial_started_at'] ?? ''}');
  final endsAt = DateTime.tryParse('${source['trial_ends_at'] ?? ''}');
  final owner = source['selected_repository_owner'];
  final name = source['selected_repository_name'];
  if (plan is! String ||
      !const {'trial', 'team'}.contains(plan) ||
      startedAt == null ||
      endsAt == null ||
      (owner != null && owner is! String) ||
      (name != null && name is! String) ||
      (owner == null) != (name == null)) {
    throw const FormatException('Invalid trial entitlement.');
  }
  return TrialEntitlement(
    plan: plan,
    startedAt: startedAt.toUtc(),
    endsAt: endsAt.toUtc(),
    selectedRepositoryOwner: owner as String?,
    selectedRepositoryName: name as String?,
  );
}
