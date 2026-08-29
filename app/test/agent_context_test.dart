import 'package:diffstate/agent_context.dart';
import 'package:test/test.dart';

void main() {
  const generated = AgentContext(
    agentName: 'Agent',
    modelName: 'Model',
    capturedAtLabel: 'now',
    prompt: 'Change the code',
    promptVersion: 1,
    reasoningSummary: 'Summary',
    outcomeSummary: 'Outcome',
    confidenceLabel: 'High',
    provenance: CodeProvenance.agentGenerated,
    activities: [],
    evidence: [],
  );

  const mixedWithDisagreement = AgentContext(
    agentName: 'Agent',
    modelName: 'Model',
    capturedAtLabel: 'now',
    prompt: 'Change the code',
    promptVersion: 2,
    reasoningSummary: 'Summary',
    outcomeSummary: 'Outcome',
    confidenceLabel: 'Medium',
    provenance: CodeProvenance.mixed,
    disagreementDetected: true,
    disagreementSummary: 'The author changed the proposed behavior.',
    activities: [],
    evidence: [],
  );

  test('all includes sections without captured context', () {
    expect(matchesAgentContextFilter(null, AgentContextFilter.all), isTrue);
  });

  test('agent changed requires captured context', () {
    expect(
      matchesAgentContextFilter(generated, AgentContextFilter.agentChanged),
      isTrue,
    );
    expect(
      matchesAgentContextFilter(null, AgentContextFilter.agentChanged),
      isFalse,
    );
  });

  test('human edited includes mixed provenance', () {
    expect(
      matchesAgentContextFilter(
        mixedWithDisagreement,
        AgentContextFilter.humanEdited,
      ),
      isTrue,
    );
    expect(
      matchesAgentContextFilter(generated, AgentContextFilter.humanEdited),
      isFalse,
    );
  });

  test('disagreement only includes explicitly flagged context', () {
    expect(
      matchesAgentContextFilter(
        mixedWithDisagreement,
        AgentContextFilter.disagreement,
      ),
      isTrue,
    );
    expect(
      matchesAgentContextFilter(generated, AgentContextFilter.disagreement),
      isFalse,
    );
  });

  test('filter values round trip through the DOM representation', () {
    for (final filter in AgentContextFilter.values) {
      expect(AgentContextFilterDetails.fromValue(filter.value), filter);
    }
  });
}
