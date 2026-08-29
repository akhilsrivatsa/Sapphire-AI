import 'agent_context.dart';
import 'models.dart';

/// All local-only data needed to render the agent-context product demo.
class DemoReviewData {
  final String owner;
  final String repo;
  final int prNumber;
  final List<Section> sections;
  final Map<String, String> diffTextBySectionId;
  final Map<String, AgentContext> agentContextBySectionId;

  const DemoReviewData({
    required this.owner,
    required this.repo,
    required this.prNumber,
    required this.sections,
    required this.diffTextBySectionId,
    required this.agentContextBySectionId,
  });
}

/// Builds a realistic, network-free PR used to exercise the agent context UI.
DemoReviewData buildAgentContextDemo() {
  const validationId = 'demo-validation';
  const retryId = 'demo-retry';
  const telemetryId = 'demo-telemetry';
  const testId = 'demo-tests';
  const migrationId = 'demo-migration';

  return DemoReviewData(
    owner: 'northstar-labs',
    repo: 'checkout-api',
    prNumber: 482,
    sections: [
      Section(
        id: validationId,
        filePath: 'lib/checkout/checkout_service.dart',
        startLine: 42,
        endLine: 58,
        isSimple: false,
        codeKind: 'function',
        relatedSectionIds: {testId},
      ),
      Section(
        id: retryId,
        filePath: 'lib/checkout/checkout_service.dart',
        startLine: 91,
        endLine: 118,
        isSimple: false,
        codeKind: 'function',
        relatedSectionIds: {testId, telemetryId},
        status: ReviewStatus.needsChanges,
      ),
      Section(
        id: telemetryId,
        filePath: 'lib/telemetry/payment_metrics.dart',
        startLine: 12,
        endLine: 24,
        isSimple: true,
        codeKind: 'function',
      ),
      Section(
        id: testId,
        filePath: 'test/checkout/checkout_service_test.dart',
        startLine: 130,
        endLine: 172,
        isSimple: false,
        codeKind: 'function',
        relatedSectionIds: {validationId, retryId},
        status: ReviewStatus.lgtm,
      ),
      Section(
        id: migrationId,
        filePath: 'supabase/migrations/0018_checkout_attempts.sql',
        startLine: 1,
        endLine: 14,
        isSimple: false,
      ),
    ],
    diffTextBySectionId: {
      validationId: [
        '@@ -42,8 +42,16 @@ Future<Checkout> createCheckout(Request request) {',
        '-  final amount = request.amount;',
        '+  final amount = request.amount.trim();',
        '+  if (amount.isEmpty) {',
        "+    throw const CheckoutInputError('Amount is required');",
        '+  }',
        '+',
        '+  final parsedAmount = Money.tryParse(amount);',
        '+  if (parsedAmount == null || parsedAmount.isNegative) {',
        "+    throw CheckoutInputError('Invalid amount: \$amount');",
        '+  }',
        ' ',
        '-  return gateway.create(amount);',
        '+  return gateway.create(parsedAmount);',
      ].join('\n'),
      retryId: [
        '@@ -91,10 +99,24 @@ Future<Payment> charge(Checkout checkout) async {',
        '-  return gateway.charge(checkout);',
        '+  for (var attempt = 1; attempt <= 3; attempt++) {',
        '+    try {',
        '+      return await gateway.charge(checkout);',
        '+    } on GatewayTimeout catch (error) {',
        '+      metrics.recordRetry(attempt, error.code);',
        '+      if (attempt == 3) rethrow;',
        '+',
        '+      // Human edit: cap the delay to keep latency predictable.',
        '+      final delay = Duration(milliseconds: 150 * attempt);',
        '+      await clock.wait(delay);',
        '+    }',
        '+  }',
        '+',
        "+  throw StateError('Unreachable');",
      ].join('\n'),
      telemetryId: [
        '@@ -12,6 +12,12 @@ class PaymentMetrics {',
        '+  void recordRetry(int attempt, String reason) {',
        '+    client.increment(',
        "+      'checkout.gateway_retry',",
        "+      tags: {'attempt': '\$attempt', 'reason': reason},",
        '+    );',
        '+  }',
        ' }',
      ].join('\n'),
      testId: [
        '@@ -130,6 +130,31 @@ void main() {',
        "+  test('rejects a missing amount before calling the gateway', () async {",
        '+    final gateway = FakeGateway();',
        '+    final service = CheckoutService(gateway: gateway);',
        '+',
        '+    await expectLater(',
        "+      service.createCheckout(Request(amount: '  ')),",
        '+      throwsA(isA<CheckoutInputError>()),',
        '+    );',
        '+    expect(gateway.createCalls, isEmpty);',
        '+  });',
        '+',
        "+  test('retries a timed out charge three times', () async {",
        '+    final gateway = FakeGateway()..failWithTimeout(times: 3);',
        '+    final clock = FakeClock();',
        '+    final service = CheckoutService(gateway: gateway, clock: clock);',
        '+',
        '+    await expectLater(service.charge(checkout), throwsA(isA<GatewayTimeout>()));',
        '+    expect(gateway.chargeCalls, hasLength(3));',
        '+    expect(clock.waits, [150.ms, 300.ms]);',
        '+  });',
      ].join('\n'),
      migrationId: [
        '@@ -0,0 +1,14 @@',
        '+create table checkout_attempts (',
        '+  id uuid primary key default gen_random_uuid(),',
        '+  checkout_id uuid not null references checkouts(id),',
        '+  attempt_number integer not null,',
        '+  failure_reason text,',
        '+  created_at timestamptz not null default now()',
        '+);',
        '+',
        '+create index checkout_attempts_checkout_id_idx',
        '+  on checkout_attempts(checkout_id);',
      ].join('\n'),
    },
    agentContextBySectionId: {
      validationId: const AgentContext(
        agentName: 'Codex',
        modelName: 'GPT-5',
        capturedAtLabel: '12 min ago',
        promptVersion: 3,
        prompt: 'Validate checkout amounts at the service boundary. Reject blank, malformed, and negative values before the payment gateway is called. Keep the error useful to API clients.',
        reasoningSummary: 'The service boundary is the earliest shared point used by both HTTP and queued checkout flows. Parsing there prevents invalid values from reaching gateway-specific code and keeps both entry points consistent.',
        outcomeSummary: 'Added normalization and typed validation before the existing gateway call. The gateway now receives a parsed Money value instead of raw text.',
        confidenceLabel: 'High',
        provenance: CodeProvenance.agentGenerated,
        activities: [
          AgentActivity(
            kind: AgentActivityKind.prompt,
            title: 'Interpreted the validation boundary',
            detail: 'Mapped the request to the shared checkout service instead of the HTTP handler.',
            timeLabel: '10:42:03',
          ),
          AgentActivity(
            kind: AgentActivityKind.tool,
            title: 'Inspected amount parsing and callers',
            detail: 'Read the service, Money type, API handler, and queue consumer.',
            timeLabel: '10:42:18',
            command: 'rg "createCheckout|Money.tryParse" lib test',
          ),
          AgentActivity(
            kind: AgentActivityKind.decision,
            title: 'Chose typed validation in the service',
            detail: 'One check covers every caller and avoids duplicating parsing rules.',
            timeLabel: '10:43:01',
          ),
          AgentActivity(
            kind: AgentActivityKind.edit,
            title: 'Added validation and normalized the input',
            detail: 'Changed one production function and added focused tests.',
            timeLabel: '10:44:27',
          ),
          AgentActivity(
            kind: AgentActivityKind.check,
            title: 'Validation tests passed',
            detail: 'The new cases and the existing checkout test group completed successfully.',
            timeLabel: '10:45:52',
            command: 'dart test test/checkout/checkout_service_test.dart',
          ),
        ],
        evidence: [
          AgentEvidence(
            label: 'Shared service entry point',
            detail: 'Both checkout paths call this function before selecting a gateway.',
            filePath: 'lib/checkout/checkout_service.dart',
            locationLabel: 'lines 35-62',
          ),
          AgentEvidence(
            label: 'Existing typed parser',
            detail: 'Money.tryParse already encodes accepted decimal formats.',
            filePath: 'lib/money.dart',
            locationLabel: 'lines 18-41',
          ),
        ],
      ),
      retryId: const AgentContext(
        agentName: 'Codex',
        modelName: 'GPT-5',
        capturedAtLabel: '8 min ago',
        promptVersion: 2,
        prompt: 'Retry transient gateway timeouts with exponential backoff. Keep total checkout latency under one second and record each retry.',
        reasoningSummary: 'Timeouts are retryable, but the initially proposed exponential delays could consume most of the latency budget. The final code uses a short linear schedule after the author constrained the maximum delay.',
        outcomeSummary: 'Retries up to three gateway timeouts, records every retry, and waits 150 ms then 300 ms. The human-edited delay policy is now the behavior under review.',
        confidenceLabel: 'Medium',
        provenance: CodeProvenance.mixed,
        disagreementDetected: true,
        disagreementSummary: 'The agent proposed 250/500/1000 ms exponential waits. The author rejected that because the last delay exceeded the checkout latency budget and replaced it with 150/300 ms linear waits.',
        activities: [
          AgentActivity(
            kind: AgentActivityKind.prompt,
            title: 'Received retry and telemetry requirements',
            detail: 'Identified timeout handling, latency, and observability as separate constraints.',
            timeLabel: '10:47:09',
          ),
          AgentActivity(
            kind: AgentActivityKind.plan,
            title: 'Proposed capped exponential backoff',
            detail: 'Planned three retries with 250 ms, 500 ms, and 1000 ms delays.',
            timeLabel: '10:47:44',
          ),
          AgentActivity(
            kind: AgentActivityKind.edit,
            title: 'Author changed the retry schedule',
            detail: 'Replaced exponential waits with 150 ms multiplied by the attempt number.',
            timeLabel: '10:49:26',
          ),
          AgentActivity(
            kind: AgentActivityKind.decision,
            title: 'Kept the author latency constraint',
            detail:
                'Updated tests to treat 150/300 ms as the intended contract.',
            timeLabel: '10:50:11',
          ),
          AgentActivity(
            kind: AgentActivityKind.check,
            title: 'Retry tests passed',
            detail:
                'Verified call count, delays, final error, and retry metrics.',
            timeLabel: '10:51:03',
            command: 'dart test test/checkout/checkout_service_test.dart',
          ),
        ],
        evidence: [
          AgentEvidence(
            label: 'Request latency budget',
            detail: 'The checkout handler has a one-second upstream timeout.',
            filePath: 'lib/api/checkout_handler.dart',
            locationLabel: 'line 28',
          ),
          AgentEvidence(
            label: 'Retryable gateway error',
            detail: 'GatewayTimeout is safe to retry before a payment id is returned.',
            filePath: 'lib/gateway/payment_gateway.dart',
            locationLabel: 'lines 9-16',
          ),
        ],
      ),
      telemetryId: const AgentContext(
        agentName: 'Codex',
        modelName: 'GPT-5',
        capturedAtLabel: '7 min ago',
        promptVersion: 2,
        prompt: 'Record every checkout retry with attempt number and gateway failure reason.',
        reasoningSummary: 'The existing metrics wrapper owns naming and tags. A small method there keeps gateway code independent from the metrics client.',
        outcomeSummary:
            'Added one counter with bounded attempt and reason tags.',
        confidenceLabel: 'High',
        provenance: CodeProvenance.agentGenerated,
        activities: [
          AgentActivity(
            kind: AgentActivityKind.tool,
            title: 'Inspected existing payment metrics',
            detail: 'Matched the naming and tag conventions used by charge outcomes.',
            timeLabel: '10:48:03',
          ),
          AgentActivity(
            kind: AgentActivityKind.edit,
            title: 'Added retry counter helper',
            detail: 'Kept metrics-client details out of the checkout service.',
            timeLabel: '10:48:51',
          ),
        ],
        evidence: [
          AgentEvidence(
            label: 'Existing metric naming',
            detail: 'Payment metrics already use the checkout namespace.',
            filePath: 'lib/telemetry/payment_metrics.dart',
            locationLabel: 'lines 1-11',
          ),
        ],
      ),
      testId: const AgentContext(
        agentName: 'Codex',
        modelName: 'GPT-5',
        capturedAtLabel: '5 min ago',
        promptVersion: 3,
        prompt: 'Add focused coverage for invalid amounts and the final retry behavior.',
        reasoningSummary: 'The tests assert observable boundaries: no gateway call for invalid input, exactly three calls for repeated timeouts, and the final delay schedule.',
        outcomeSummary:
            'Added focused tests covering validation and retry exhaustion.',
        confidenceLabel: 'High',
        provenance: CodeProvenance.humanEdited,
        activities: [
          AgentActivity(
            kind: AgentActivityKind.edit,
            title: 'Generated boundary-focused tests',
            detail:
                'Covered the new error and timeout paths using existing fakes.',
            timeLabel: '10:52:14',
          ),
          AgentActivity(
            kind: AgentActivityKind.edit,
            title: 'Author tightened the wait assertion',
            detail: 'Changed a broad duration matcher to the exact intended delay list.',
            timeLabel: '10:53:02',
          ),
          AgentActivity(
            kind: AgentActivityKind.check,
            title: 'Checkout test group passed',
            detail: '18 tests completed with no failures.',
            timeLabel: '10:53:40',
          ),
        ],
        evidence: [
          AgentEvidence(
            label: 'Reusable gateway fake',
            detail: 'The existing fake records every request and supports queued failures.',
            filePath: 'test/support/fake_gateway.dart',
            locationLabel: 'lines 7-48',
          ),
        ],
      ),
    },
  );
}
