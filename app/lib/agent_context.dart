/// Which subset of review sections is visible in the review queue.
enum AgentContextFilter { all, agentChanged, humanEdited, disagreement }

extension AgentContextFilterDetails on AgentContextFilter {
  /// The stable value used by filter buttons in the DOM.
  String get value => switch (this) {
    AgentContextFilter.all => 'all',
    AgentContextFilter.agentChanged => 'agent-changed',
    AgentContextFilter.humanEdited => 'human-edited',
    AgentContextFilter.disagreement => 'disagreement',
  };

  /// The short label shown in the review queue filter control.
  String get label => switch (this) {
    AgentContextFilter.all => 'All changes',
    AgentContextFilter.agentChanged => 'Agent changed',
    AgentContextFilter.humanEdited => 'Human edited',
    AgentContextFilter.disagreement => 'Disagreements',
  };

  /// Converts a filter button value back into a filter.
  static AgentContextFilter fromValue(String value) =>
      AgentContextFilter.values.firstWhere(
        (filter) => filter.value == value,
        orElse: () => AgentContextFilter.all,
      );
}

/// How the final code in a review section was produced.
enum CodeProvenance { agentGenerated, humanEdited, mixed }

extension CodeProvenanceDetails on CodeProvenance {
  /// The readable label shown next to an agent-backed diff section.
  String get label => switch (this) {
    CodeProvenance.agentGenerated => 'Agent generated',
    CodeProvenance.humanEdited => 'Human edited',
    CodeProvenance.mixed => 'Agent + human',
  };

  /// The CSS-safe value used to style the provenance label.
  String get value => switch (this) {
    CodeProvenance.agentGenerated => 'agent',
    CodeProvenance.humanEdited => 'human',
    CodeProvenance.mixed => 'mixed',
  };
}

/// The kind of work represented by one item in an agent activity timeline.
enum AgentActivityKind { prompt, plan, tool, decision, edit, check }

extension AgentActivityKindDetails on AgentActivityKind {
  /// The readable category label shown above an activity title.
  String get label => switch (this) {
    AgentActivityKind.prompt => 'Prompt',
    AgentActivityKind.plan => 'Plan',
    AgentActivityKind.tool => 'Tool call',
    AgentActivityKind.decision => 'Decision',
    AgentActivityKind.edit => 'Edit',
    AgentActivityKind.check => 'Check',
  };

  /// The CSS-safe value used to style an activity marker.
  String get value => name;
}

/// One meaningful step emitted by an agent while producing a code change.
class AgentActivity {
  final AgentActivityKind kind;
  final String title;
  final String detail;
  final String timeLabel;
  final String? command;

  const AgentActivity({
    required this.kind,
    required this.title,
    required this.detail,
    required this.timeLabel,
    this.command,
  });
}

/// A source the agent used to support a change or decision.
class AgentEvidence {
  final String label;
  final String detail;
  final String filePath;
  final String locationLabel;

  const AgentEvidence({
    required this.label,
    required this.detail,
    required this.filePath,
    required this.locationLabel,
  });
}

/// Captured, reviewable context for one changed section.
///
/// This intentionally stores concise summaries and observable activity. It is
/// not a container for private hidden chain-of-thought.
class AgentContext {
  final String agentName;
  final String modelName;
  final String capturedAtLabel;
  final String prompt;
  final int promptVersion;
  final String reasoningSummary;
  final String outcomeSummary;
  final String confidenceLabel;
  final CodeProvenance provenance;
  final bool disagreementDetected;
  final String? disagreementSummary;
  final List<AgentActivity> activities;
  final List<AgentEvidence> evidence;

  const AgentContext({
    required this.agentName,
    required this.modelName,
    required this.capturedAtLabel,
    required this.prompt,
    required this.promptVersion,
    required this.reasoningSummary,
    required this.outcomeSummary,
    required this.confidenceLabel,
    required this.provenance,
    required this.activities,
    required this.evidence,
    this.disagreementDetected = false,
    this.disagreementSummary,
  });
}

/// Returns whether a section's context belongs in the selected queue view.
bool matchesAgentContextFilter(
  AgentContext? context,
  AgentContextFilter filter,
) {
  return switch (filter) {
    AgentContextFilter.all => true,
    AgentContextFilter.agentChanged => context != null,
    AgentContextFilter.humanEdited =>
      context?.provenance == CodeProvenance.humanEdited ||
          context?.provenance == CodeProvenance.mixed,
    AgentContextFilter.disagreement => context?.disagreementDetected ?? false,
  };
}
