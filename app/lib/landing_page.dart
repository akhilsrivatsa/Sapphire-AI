import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'auth.dart';
import 'brand.dart';

class LandingPage {
  final web.HTMLElement outputElement;
  final String? authError;

  const LandingPage({required this.outputElement, this.authError});

  void render() {
    outputElement.innerHTML = _html().toJS;
    _attachSignInButtons();
    _attachPreviewTabs();
    _attachPreviewFiles();
  }

  String _html() =>
      '''
<div class="landing-page landing-page-v2" id="top">
  <header class="landing-nav">
    <a class="landing-brand" href="#top" aria-label="SapphireAI home">
      $sapphireMarkHtml
      <span>$productName<small>Review intelligence</small></span>
    </a>
    <nav aria-label="Primary navigation">
      <a href="#product">Product</a>
      <a href="#workflow">How it works</a>
      <a href="#trust">Security</a>
      <button class="landing-nav-cta js-github-sign-in" type="button">Start free <span aria-hidden="true">&rarr;</span></button>
    </nav>
  </header>

  <main>
    <section class="landing-hero" aria-labelledby="landing-title">
      <div class="hero-grid" aria-hidden="true"></div>
      <div class="hero-copy">
        <span class="hero-signal"><i></i>Pull request intelligence for agentic teams</span>
        <h1 id="landing-title">SapphireAI</h1>
        <p class="hero-promise">Every pull request should <strong>explain itself.</strong></p>
        <p class="hero-detail">SapphireAI keeps intent, decisions, observable agent activity, and verification beside the code, so reviewers can move fast without reviewing blind.</p>
        <div class="hero-actions">
          <button class="primary-cta js-github-sign-in" type="button"><span class="github-key">GH</span>Connect GitHub <span aria-hidden="true">&rarr;</span></button>
          <a href="#product">Explore the review surface <span aria-hidden="true">&darr;</span></a>
        </div>
        <p class="landing-auth-error" role="alert">${authError == null ? '' : _escapeHtml(authError!)}</p>
        <p class="hero-fineprint">14-day trial &middot; No credit card &middot; Repository access stays explicit</p>
      </div>

      <div class="hero-product" id="product" aria-label="Interactive SapphireAI review preview">
        <div class="product-window-bar">
          <span class="window-live"><i></i>Context stream live</span>
          <code>acme/api &middot; pull/482</code>
          <span class="window-status">3 agents &middot; 8 checks</span>
        </div>
        <div class="product-shell">
          <aside class="product-rail">
            <div class="product-mini-brand">$sapphireMarkHtml</div>
            <span>CHANGE MAP</span>
            <button class="product-file product-file-active" data-preview-file="checkout" type="button"><i class="file-state-agent"></i><b>checkout.ts</b><small>+86</small></button>
            <button class="product-file" data-preview-file="payment" type="button"><i class="file-state-human"></i><b>payment.ts</b><small>+34</small></button>
            <button class="product-file" data-preview-file="tests" type="button"><i class="file-state-test"></i><b>checkout.test.ts</b><small>+112</small></button>
            <div class="product-agent-count"><strong>4</strong><span>context events linked</span></div>
          </aside>
          <div class="product-review">
            <header class="product-review-header">
              <div><span>ACME / API &middot; PR #482 &middot; OPEN</span><h2>Preserve checkout state after payment failure</h2></div>
              <span class="review-ready">Context captured</span>
            </header>
            <div class="product-review-layout">
              <div class="product-review-primary">
                <div class="product-context-tabs" role="tablist" aria-label="Review context">
                  <button class="product-context-tab product-context-tab-active" data-preview-tab="intent" role="tab" aria-selected="true">Intent</button>
                  <button class="product-context-tab" data-preview-tab="activity" role="tab" aria-selected="false">Activity</button>
                  <button class="product-context-tab" data-preview-tab="evidence" role="tab" aria-selected="false">Evidence</button>
                </div>
                <div class="product-context-panel" data-preview-panel="intent">
                  <span class="context-agent"><i></i>Agent summary &middot; verified by Akhil</span>
                  <h3>Keep a failed payment recoverable</h3>
                  <p>Preserve entered fields before the provider request, keep the checkout drawer open, and restore focus to the retry action.</p>
                  <ul><li>Capture draft before submission</li><li>Restore only on provider failure</li><li>Leave success behavior untouched</li></ul>
                </div>
                <div class="product-context-panel" data-preview-panel="activity" hidden>
                  <ol class="activity-preview"><li><b>Prompt</b><span>Preserve checkout fields after a failed payment.</span></li><li><b>Decision</b><span>Persist the draft before the provider call.</span></li><li><b>Edit</b><span>Changed checkout and payment boundaries.</span></li><li><b>Check</b><span>Added recovery and focus regression tests.</span></li></ol>
                </div>
                <div class="product-context-panel" data-preview-panel="evidence" hidden>
                  <div class="evidence-preview"><span><b>8 / 8</b>focused tests passed</span><span><b>0</b>unresolved assumptions</span><span><b>2</b>source references</span></div>
                  <p class="evidence-note">Concise reasoning summaries and observable actions are shown. Private hidden chain-of-thought is not exposed.</p>
                </div>
                <div class="product-diff" data-preview-diff>
                  <div class="diff-file-head"><strong>checkout.ts</strong><span>+86 &minus;12</span></div>
                  <code><i>118</i><em>+</em> final draft = captureCheckoutDraft(form);</code>
                  <code><i>119</i><em>+</em> final payment = await submitPayment(draft);</code>
                  <code class="diff-focus"><i>120</i><em>+</em> if (payment.failed) restoreCheckout(draft);</code>
                  <code><i>121</i><em>+</em> focusRetryAction();</code>
                </div>
              </div>
              <aside class="product-trace" aria-label="Agent activity trace">
                <div><span>CONTEXT TRACE</span><small>4 events</small></div>
                <ol><li class="trace-complete"><i></i><div><strong>Intent captured</strong><small>Prompt &middot; 09:41</small></div></li><li class="trace-complete"><i></i><div><strong>Boundary identified</strong><small>Decision &middot; 09:43</small></div></li><li class="trace-complete"><i></i><div><strong>3 files changed</strong><small>Edit &middot; 09:47</small></div></li><li class="trace-current"><i></i><div><strong>Checks verified</strong><small>Evidence &middot; 09:52</small></div></li></ol>
                <div class="trace-verdict"><span>REVIEW SIGNAL</span><strong>Evidence linked</strong><small>8 focused checks</small></div>
              </aside>
            </div>
          </div>
        </div>
      </div>

    </section>

    <section class="hero-proof" aria-label="Product capabilities">
      <span><i></i>Live GitHub data</span>
      <span><i></i>Explicit repository access</span>
      <span><i></i>Reviewer-scoped profiles</span>
      <span><i></i>Observable agent activity</span>
    </section>

    <section class="landing-problem">
      <div class="landing-section-heading"><span>THE NEW REVIEW CONTRACT</span><h2>Code is the output.<br>Context is the evidence.</h2><p>Agentic development compresses implementation time and expands the reviewer&rsquo;s uncertainty. SapphireAI reconstructs the work behind a change into a reviewable, source-linked record.</p></div>
      <div class="problem-statements">
        <article><span>01 / INTENT</span><h3>Know the job to be done</h3><p>Keep the request, constraints, and success criteria attached to the pull request.</p></article>
        <article><span>02 / JUDGMENT</span><h3>See consequential decisions</h3><p>Review concise decision summaries and assumptions without exposing private hidden reasoning.</p></article>
        <article><span>03 / PROOF</span><h3>Verify before you trust</h3><p>Connect changed files to tests, checks, and the evidence used to declare the work ready.</p></article>
      </div>
    </section>

    <section class="landing-signal" id="workflow">
      <div class="landing-signal-inner">
        <div class="signal-heading"><span>ONE PR &middot; FOUR SIGNALS</span><h2>A review surface built for human judgment.</h2><p>No generated essay. No second source of truth. Just the signals needed to understand impact and make a decision.</p></div>
        <div class="signal-grid">
          <article><span>01</span><i class="signal-blue"></i><h3>Change map</h3><p>Files organized by role, dependency, and review state.</p></article>
          <article><span>02</span><i class="signal-mint"></i><h3>Context trace</h3><p>Prompts, actions, and concise decisions in observable order.</p></article>
          <article><span>03</span><i class="signal-amber"></i><h3>Evidence</h3><p>Tests, checks, source references, and unresolved assumptions.</p></article>
          <article><span>04</span><i class="signal-violet"></i><h3>Reviewer state</h3><p>Per-user progress that stays stable across sessions.</p></article>
        </div>
      </div>
    </section>

    <section class="landing-workflow">
      <div class="workflow-copy"><span>GITHUB IN. CLARITY OUT.</span><h2>Start with the workflow your team already trusts.</h2><p>SapphireAI adds a review-intelligence layer around GitHub. It does not replace ownership, permissions, or the pull request as the system of record.</p></div>
      <ol class="workflow-steps">
        <li><span>1</span><div><h3>Sign in with your GitHub identity</h3><p>Create a reviewer-scoped profile through Supabase Auth.</p></div><small>IDENTITY</small></li>
        <li><span>2</span><div><h3>Choose exactly which repositories connect</h3><p>Repository data flows only through explicit GitHub App installations.</p></div><small>ACCESS</small></li>
        <li><span>3</span><div><h3>Review the live queue with context intact</h3><p>Open current pull requests and move from intent to evidence to code.</p></div><small>REVIEW</small></li>
      </ol>
    </section>

    <section class="landing-trust" id="trust">
      <div><span>DESIGNED AROUND THE TRUST BOUNDARY</span><h2>Your code stays under GitHub&rsquo;s access model.</h2></div>
      <p>OAuth proves who the reviewer is. It does not grant repository access. Repository contents are read separately through explicit GitHub App installations, installation tokens stay server-side, and GitHub remains the source of truth.</p>
      <div class="trust-signals"><span><i></i>Supabase Auth identity</span><span><i></i>Owner-scoped profiles</span><span><i></i>Server-side installation tokens</span><span><i></i>No hidden chain-of-thought claims</span></div>
    </section>

    <section class="landing-final-cta">
      <span>YOUR NEXT PULL REQUEST IS ALREADY WAITING</span><div>$sapphireMarkHtml</div><h2>Turn the review queue into a source of confidence.</h2><p>Connect GitHub, choose a repository, and open a live pull request in minutes.</p><button class="primary-cta js-github-sign-in" type="button"><span class="github-key">GH</span>Start with GitHub <span aria-hidden="true">&rarr;</span></button>
    </section>
  </main>

  <footer class="landing-footer"><a class="landing-brand" href="#top">$sapphireMarkHtml<span>$productName</span></a><p>Review intelligence for agentic software teams.</p><span>&copy; 2026 SapphireAI</span></footer>
</div>
''';

  void _attachSignInButtons() {
    final buttons = outputElement.querySelectorAll('.js-github-sign-in');
    for (var i = 0; i < buttons.length; i++) {
      final button = buttons.item(i) as web.HTMLButtonElement;
      button.addEventListener(
        'click',
        ((web.Event _) => unawaited(_startSignIn(button))).toJS,
      );
    }
  }

  Future<void> _startSignIn(web.HTMLButtonElement source) async {
    final buttons = outputElement.querySelectorAll('.js-github-sign-in');
    for (var i = 0; i < buttons.length; i++) {
      (buttons.item(i) as web.HTMLButtonElement).disabled = true;
    }
    source.textContent = 'Connecting to GitHub...';
    try {
      await signInWithGitHub();
    } catch (error) {
      web.console.error('SapphireAI sign-in failed: $error'.toJS);
      for (var i = 0; i < buttons.length; i++) {
        (buttons.item(i) as web.HTMLButtonElement).disabled = false;
      }
      source.textContent = 'Try free with GitHub';
      outputElement.querySelector('.landing-auth-error')?.textContent =
          'Could not start GitHub sign-in. Please try again.';
    }
  }

  void _attachPreviewTabs() {
    final tabs = outputElement.querySelectorAll('[data-preview-tab]');
    for (var i = 0; i < tabs.length; i++) {
      final tab = tabs.item(i) as web.HTMLButtonElement;
      tab.addEventListener(
        'click',
        ((web.Event _) {
          final selected = tab.getAttribute('data-preview-tab');
          for (var j = 0; j < tabs.length; j++) {
            final item = tabs.item(j) as web.HTMLButtonElement;
            final active = item == tab;
            item.classList.toggle('product-context-tab-active', active);
            item.setAttribute('aria-selected', '$active');
          }
          final panels = outputElement.querySelectorAll('[data-preview-panel]');
          for (var j = 0; j < panels.length; j++) {
            final panel = panels.item(j) as web.HTMLElement;
            panel.hidden =
                (panel.getAttribute('data-preview-panel') != selected).toJS;
          }
        }).toJS,
      );
    }
  }

  void _attachPreviewFiles() {
    final files = outputElement.querySelectorAll('[data-preview-file]');
    for (var i = 0; i < files.length; i++) {
      final file = files.item(i) as web.HTMLButtonElement;
      file.addEventListener(
        'click',
        ((web.Event _) {
          for (var j = 0; j < files.length; j++) {
            (files.item(j) as web.HTMLElement).classList.toggle(
              'product-file-active',
              files.item(j) == file,
            );
          }
          final diff = outputElement.querySelector('[data-preview-diff]');
          if (diff == null) return;
          diff.innerHTML = _previewDiff(
            file.getAttribute('data-preview-file') ?? 'checkout',
          ).toJS;
        }).toJS,
      );
    }
  }
}

String _previewDiff(String file) => switch (file) {
  'payment' =>
    '<div class="diff-file-head"><strong>payment.ts</strong><span>+34 &minus;8</span></div>'
        '<code><i>74</i><em>+</em> final result = await provider.charge(request);</code>'
        '<code class="diff-focus"><i>75</i><em>+</em> if (!result.ok) return PaymentFailure(result.code);</code>'
        '<code><i>76</i><em>+</em> return PaymentSuccess(result.receipt);</code>'
        '<code><i>77</i><em>+</em> // Provider errors remain recoverable upstream.</code>',
  'tests' =>
    '<div class="diff-file-head"><strong>checkout.test.ts</strong><span>+112 &minus;0</span></div>'
        '<code><i>208</i><em>+</em> test("restores draft after provider failure", async () =&gt; {</code>'
        '<code><i>209</i><em>+</em>   await submitWith(providerFailure);</code>'
        '<code class="diff-focus"><i>210</i><em>+</em>   expect(checkout.email).toBe("dev@acme.co");</code>'
        '<code><i>211</i><em>+</em> });</code>',
  _ =>
    '<div class="diff-file-head"><strong>checkout.ts</strong><span>+86 &minus;12</span></div>'
        '<code><i>118</i><em>+</em> final draft = captureCheckoutDraft(form);</code>'
        '<code><i>119</i><em>+</em> final payment = await submitPayment(draft);</code>'
        '<code class="diff-focus"><i>120</i><em>+</em> if (payment.failed) restoreCheckout(draft);</code>'
        '<code><i>121</i><em>+</em> focusRetryAction();</code>',
};

String _escapeHtml(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
