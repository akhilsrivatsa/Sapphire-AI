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
  }

  String _html() =>
      '''
<div class="landing-page" id="top">
  <header class="landing-nav">
    <a class="landing-brand" href="#top" aria-label="SapphireAI home">
      $sapphireMarkHtml
      <span>$productName</span>
    </a>
    <nav aria-label="Primary navigation">
      <a href="#workflow">Workflow</a>
      <a href="#trust">Security</a>
      <button class="landing-nav-cta js-github-sign-in" type="button">Try for free <span>&rarr;</span></button>
    </nav>
  </header>

  <main>
    <section class="landing-hero" aria-labelledby="landing-title">
      <div class="hero-grid" aria-hidden="true"></div>
      <div class="hero-copy">
        <span class="hero-signal"><i></i>Built for agent-written pull requests</span>
        <h1 id="landing-title">SapphireAI</h1>
        <p class="hero-promise">Review agent-written code with the context humans need.</p>
        <p class="hero-detail">See intent, observable agent activity, and the code that changed in one focused review workspace.</p>
        <div class="hero-actions">
          <button class="primary-cta js-github-sign-in" type="button"><span class="github-key">GH</span>Try free with GitHub <span>&rarr;</span></button>
          <a href="#product">See the workspace</a>
        </div>
        <p class="landing-auth-error" role="alert">${authError == null ? '' : _escapeHtml(authError!)}</p>
        <p class="hero-fineprint">14-day trial. No credit card. GitHub remains the source of truth.</p>
      </div>

      <div class="hero-product" id="product" aria-label="Interactive SapphireAI review preview">
        <div class="product-window-bar">
          <span class="window-dots"><i></i><i></i><i></i></span>
          <code>sapphire.ai/review/acme/api/482</code>
          <span class="window-live"><i></i>Live review</span>
        </div>
        <div class="product-shell">
          <aside class="product-rail">
            <div class="product-mini-brand">$sapphireMarkHtml</div>
            <span>REVIEW MAP</span>
            <button class="product-file product-file-active" type="button"><i class="file-state-agent"></i><b>checkout.ts</b><small>+86</small></button>
            <button class="product-file" type="button"><i class="file-state-human"></i><b>payment.ts</b><small>+34</small></button>
            <button class="product-file" type="button"><i class="file-state-test"></i><b>checkout.test.ts</b><small>+112</small></button>
            <div class="product-agent-count"><strong>3</strong><span>agents contributed</span></div>
          </aside>
          <div class="product-review">
            <header class="product-review-header">
              <div><span>ACME / API &middot; PR #482</span><h2>Preserve checkout state after payment failure</h2></div>
              <span class="review-ready">Ready for review</span>
            </header>
            <div class="product-context-tabs" role="tablist" aria-label="Review context">
              <button class="product-context-tab product-context-tab-active" data-preview-tab="intent" role="tab" aria-selected="true">Intent</button>
              <button class="product-context-tab" data-preview-tab="activity" role="tab" aria-selected="false">Agent activity</button>
              <button class="product-context-tab" data-preview-tab="evidence" role="tab" aria-selected="false">Evidence</button>
            </div>
            <div class="product-context-panel" data-preview-panel="intent">
              <span class="context-agent"><i></i>ChatGPT agent &middot; Human verified</span>
              <h3>Keep a failed payment recoverable</h3>
              <p>Preserve entered fields before the provider request, keep the checkout drawer open, and restore focus to the retry action.</p>
              <ul><li>Draft state is captured before submission</li><li>Only provider failures trigger restoration</li><li>Existing successful checkout behavior is unchanged</li></ul>
            </div>
            <div class="product-context-panel" data-preview-panel="activity" hidden>
              <ol class="activity-preview"><li><b>Prompt</b><span>Preserve checkout fields after a failed payment.</span></li><li><b>Decision</b><span>Persist the draft before the provider call.</span></li><li><b>Edit</b><span>Changed checkout.ts and payment.ts.</span></li><li><b>Check</b><span>Added recovery and focus regression tests.</span></li></ol>
            </div>
            <div class="product-context-panel" data-preview-panel="evidence" hidden>
              <div class="evidence-preview"><span><b>8 / 8</b> focused tests passed</span><span><b>0</b> unresolved assumptions</span><span><b>2</b> source references</span></div>
              <p class="evidence-note">SapphireAI shows concise reasoning summaries and observable actions, not private hidden chain-of-thought.</p>
            </div>
            <div class="product-diff">
              <div class="diff-file-head"><strong>checkout.ts</strong><span>+86 &minus;12</span></div>
              <code><i>118</i><em>+</em> final draft = captureCheckoutDraft(form);</code>
              <code><i>119</i><em>+</em> final payment = await submitPayment(draft);</code>
              <code class="diff-focus"><i>120</i><em>+</em> if (payment.failed) restoreCheckout(draft);</code>
              <code><i>121</i><em>+</em> focusRetryAction();</code>
            </div>
          </div>
        </div>
      </div>
    </section>

    <section class="landing-problem" id="workflow">
      <div class="landing-section-heading"><span>THE REVIEW GAP</span><h2>More code is shipping. Context is not.</h2><p>Agentic coding changes the shape of a pull request. Reviewers need a map of the work, not another wall of generated text.</p></div>
      <div class="problem-statements">
        <article><span>01</span><h3>Intent gets separated from code</h3><p>Prompts, decisions, and assumptions disappear before review begins.</p></article>
        <article><span>02</span><h3>Large diffs flatten the story</h3><p>Important files and dependency order are hard to distinguish.</p></article>
        <article><span>03</span><h3>Confidence lacks evidence</h3><p>Reviewers see a claim that work is done without the checks behind it.</p></article>
      </div>
    </section>

    <section class="landing-workflow">
      <div class="workflow-copy"><span>FROM SYNC TO SIGNAL</span><h2>Your GitHub queue, reorganized for human judgment.</h2><p>Connect only the repositories you choose. SapphireAI syncs live pull requests, then keeps agent context beside the exact code it belongs to.</p></div>
      <ol class="workflow-steps">
        <li><span>1</span><div><h3>Authenticate with GitHub</h3><p>Your GitHub identity creates a private SapphireAI profile.</p></div></li>
        <li><span>2</span><div><h3>Choose repository access</h3><p>The GitHub App reads only installations and repositories you approve.</p></div></li>
        <li><span>3</span><div><h3>Open the live PR queue</h3><p>Select a repository and review its current pull requests immediately.</p></div></li>
      </ol>
    </section>

    <section class="landing-trust" id="trust">
      <div><span>TRUST BOUNDARY</span><h2>Identity is not repository access.</h2></div>
      <p>OAuth identifies the reviewer and verifies organization membership. Repository contents are read separately through your explicit GitHub App installations. Installation tokens stay server-side and GitHub remains the source of truth.</p>
      <div class="trust-signals"><span><i></i>Supabase Auth</span><span><i></i>Owner-scoped profiles</span><span><i></i>GitHub App access</span></div>
    </section>

    <section class="landing-final-cta">
      <div>$sapphireMarkHtml</div><h2>Review the next agent-written PR with its context intact.</h2><button class="primary-cta js-github-sign-in" type="button"><span class="github-key">GH</span>Start your free trial <span>&rarr;</span></button>
    </section>
  </main>

  <footer class="landing-footer"><a class="landing-brand" href="#top">$sapphireMarkHtml<span>$productName</span></a><p>Agent-aware pull request review.</p><span>GitHub remains the source of truth.</span></footer>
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
}

String _escapeHtml(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
