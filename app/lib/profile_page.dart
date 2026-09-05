import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'auth.dart';
import 'app_router.dart';
import 'brand.dart';
import 'capture_tokens.dart';
import 'navigation_routes.dart';
import 'supabase_client.dart';
import 'user_profile.dart';
import 'user_profile_data.dart';

class ProfilePage {
  final web.HTMLElement outputElement;
  UserProfile? _profile;
  String? _notice;
  String? _error;

  /// This user's own capture tokens (personal credentials for the AI-
  /// context capture pipeline -- see `capture_tokens.dart`), fetched
  /// best-effort alongside the profile itself. [_newlyCreatedToken] is
  /// the raw value of whichever token was just generated this page
  /// view -- shown exactly once, never persisted or re-fetchable.
  List<CaptureTokenSummary>? _captureTokens;
  String? _newlyCreatedToken;
  bool _generatingCaptureToken = false;
  String? _captureTokenError;

  ProfilePage({required this.outputElement});

  Future<void> load() async {
    if (supabase.auth.currentUser == null) {
      navigateTo(Uri.base.resolve('/'));
      return;
    }
    _profile = cachedCurrentUserProfile;
    if (_profile == null) {
      _renderLoading();
    } else {
      _render();
    }
    try {
      _profile = await syncCurrentUserProfile();
      _render();
    } catch (error) {
      web.console.error('SapphireAI profile load failed: $error'.toJS);
      if (_profile == null) {
        _renderFailure();
        return;
      } else {
        _error = 'Profile refresh is temporarily unavailable.';
        _render();
      }
    }

    try {
      _captureTokens = await listCaptureTokens();
      _render();
    } catch (error) {
      web.console.error('Failed to load capture tokens: $error'.toJS);
      // Best-effort -- a reviewer's profile is still fully usable without
      // this section loading.
    }
  }

  void _render() {
    final profile = _profile!;
    final user = supabase.auth.currentUser!;
    final queueRoute = profileReturnRoute(current: Uri.base);
    final currentProfileRoute = profileRoute(current: Uri.base);
    final avatar = profile.avatarUrl == null
        ? '<span>${_escapeHtml(_initials(profile.displayName))}</span>'
        : '<img src="${_escapeHtml(profile.avatarUrl!)}" alt="">';
    final githubLogin = profile.githubLogin ?? 'GitHub account';
    final githubProfile = profile.githubLogin == null
        ? 'https://github.com/settings/profile'
        : Uri.https('github.com', '/${profile.githubLogin}').toString();
    final planLabel = profile.plan == 'team' ? 'Team plan' : 'Free trial';
    final planDetail = profile.plan == 'team'
        ? 'Managed by your SapphireAI workspace'
        : '${_daysRemaining(profile.trialEndsAt)} days remaining';
    final status = _error != null
        ? '<p class="profile-form-status profile-form-error" role="alert">${_escapeHtml(_error!)}</p>'
        : _notice != null
        ? '<p class="profile-form-status profile-form-success" role="status">${_escapeHtml(_notice!)}</p>'
        : '<p class="profile-form-status">Changes are private to your SapphireAI account.</p>';

    final focusOptions = ReviewFocus.values.map((focus) {
      final checked = focus == profile.reviewFocus ? ' checked' : '';
      return '<label class="profile-focus-option">'
          '<input type="radio" name="review-focus" value="${focus.name}"$checked>'
          '<span class="profile-focus-indicator"></span>'
          '<span><strong>${_escapeHtml(focus.label)}</strong><small>${_escapeHtml(focus.description)}</small></span>'
          '</label>';
    }).join();

    outputElement.innerHTML =
        '''
<div class="dashboard-shell profile-shell">
  <aside class="dashboard-rail">
    <div class="dashboard-brand">$sapphireMarkHtml$sapphireBrandLockupHtml</div>
    <nav class="dashboard-rail-nav" aria-label="Workspace">
      <span class="dashboard-rail-label">Workspace</span>
      <a class="dashboard-rail-link" href="${_escapeHtml(queueRoute.toString())}"><span class="dashboard-rail-icon" aria-hidden="true"><i></i><i></i><i></i></span><span>Review queue</span></a>
      <a class="dashboard-rail-link dashboard-rail-link-active" href="${_escapeHtml(currentProfileRoute.toString())}"><span class="profile-rail-icon" aria-hidden="true"><i></i></span><span>Profile</span></a>
    </nav>
    <div class="dashboard-rail-repo profile-rail-summary">
      <span class="dashboard-rail-label">Account</span>
      <strong>${_escapeHtml(planLabel)}</strong><small>${_escapeHtml(planDetail)}</small>
      <span class="dashboard-rail-live"><i></i>Supabase secured</span>
    </div>
    <div class="dashboard-account profile-account-rail">
      <span class="profile-account-avatar">$avatar</span>
      <span class="profile-account-copy"><small>Signed in as</small><strong>${_escapeHtml(profile.displayName)}</strong></span>
      <button id="profile-rail-sign-out" type="button">Sign out</button>
    </div>
  </aside>
  <main class="dashboard-main">
    <header class="dashboard-topbar">
      <div class="dashboard-breadcrumb"><span>Workspace</span><i></i><strong>Profile</strong></div>
      <span class="dashboard-source"><i></i>Account <b>Synced</b></span>
    </header>
    <div class="profile-workspace">
      <section class="profile-heading">
        <div><span class="review-eyebrow">Personal workspace</span><h1>Your profile</h1><p>Control how you appear in reviews and how SapphireAI prioritizes your default review lens.</p></div>
        <a class="profile-back-link" href="${_escapeHtml(queueRoute.toString())}"><span>&larr;</span> Back to review queue</a>
      </section>
      <div class="profile-layout">
        <form id="profile-form" class="profile-editor">
          <header class="profile-section-header"><div><span>IDENTITY</span><h2>Reviewer details</h2></div><small>Synced with GitHub where noted</small></header>
          <div class="profile-identity-summary">
            <div class="profile-avatar">$avatar</div>
            <div><strong>${_escapeHtml(profile.displayName)}</strong><span>@${_escapeHtml(githubLogin.replaceFirst('@', ''))}</span><small>Avatar and username follow your connected GitHub account.</small></div>
          </div>
          <div class="profile-fields">
            <label class="profile-field profile-field-wide"><span>Display name</span><input id="profile-display-name" name="display-name" value="${_escapeHtml(profile.displayName)}" maxlength="80" required autocomplete="name"><small>Shown beside your review decisions.</small></label>
            <label class="profile-field"><span>Role</span><input id="profile-role-title" name="role-title" value="${_escapeHtml(profile.roleTitle ?? '')}" maxlength="80" placeholder="Staff Engineer" autocomplete="organization-title"></label>
            <label class="profile-field"><span>Company</span><input id="profile-company" name="company" value="${_escapeHtml(profile.company ?? '')}" maxlength="80" placeholder="Acme" autocomplete="organization"></label>
          </div>
          <fieldset class="profile-focus"><legend>Default review focus</legend><p>Sets the first lens SapphireAI emphasizes when review intelligence is available.</p><div class="profile-focus-grid">$focusOptions</div></fieldset>
          <footer class="profile-form-footer">$status<button id="profile-save" type="submit">Save profile</button></footer>
        </form>
        <aside class="profile-aside" aria-label="Account details">
          <section class="profile-side-section profile-plan-section"><span class="profile-side-kicker">CURRENT PLAN</span><div class="profile-plan-row"><strong>${_escapeHtml(planLabel)}</strong><i></i></div><p>${_escapeHtml(planDetail)}</p><small>Member since ${_escapeHtml(_monthYear(profile.createdAt))}</small></section>
          <section class="profile-side-section"><span class="profile-side-kicker">CONNECTED ACCOUNT</span><div class="profile-connection"><span class="github-connection-mark">GH</span><div><strong>GitHub</strong><small>@${_escapeHtml(githubLogin.replaceFirst('@', ''))}</small></div><i title="Connected"></i></div><a href="${_escapeHtml(githubProfile)}" target="_blank" rel="noopener">Open GitHub profile <span>&nearr;</span></a><a href="https://github.com/settings/installations" target="_blank" rel="noopener">Manage repository access <span>&nearr;</span></a></section>
          ${_renderCaptureTokensSection()}
          <section class="profile-side-section"><span class="profile-side-kicker">ACCOUNT SECURITY</span><dl><div><dt>Email</dt><dd>${_escapeHtml(user.email ?? 'Provided by GitHub')}</dd></div><div><dt>Sign-in</dt><dd>GitHub OAuth</dd></div><div><dt>Data boundary</dt><dd>Owner-scoped profile</dd></div></dl><button id="profile-sign-out" class="profile-sign-out" type="button">Sign out of SapphireAI</button></section>
        </aside>
      </div>
    </div>
  </main>
</div>
'''
            .toJS;
    _attachListeners();
  }

  /// Renders the "Capture tokens" aside section: existing tokens (label,
  /// created/last-used/revoked status, a Revoke button for any still
  /// active), a "Generate a new token" button, and -- immediately after
  /// generating one -- the raw value, shown exactly once with a clear
  /// warning it won't be shown again. This is what actually replaces the
  /// browser-console workaround for calling `create-capture-token`
  /// directly: a real button, for real use.
  String _renderCaptureTokensSection() {
    final buffer = StringBuffer(
      '<section class="profile-side-section profile-capture-tokens">'
      '<span class="profile-side-kicker">AI CONTEXT CAPTURE</span>'
      '<p class="profile-capture-tokens-intro">Personal tokens let the capture CLI (and, eventually, an IDE '
      'extension) upload your own coding-session context as you, without ever needing a shared master key.</p>',
    );

    final newToken = _newlyCreatedToken;
    if (newToken != null) {
      buffer.writeln(
        '<div class="profile-capture-token-reveal">'
        '<strong>Copy this now -- it won\'t be shown again:</strong>'
        '<code>${_escapeHtml(newToken)}</code>'
        '</div>',
      );
    }

    final error = _captureTokenError;
    if (error != null) {
      buffer.writeln(
        '<p class="profile-form-status profile-form-error" role="alert">${_escapeHtml(error)}</p>',
      );
    }

    final tokens = _captureTokens;
    if (tokens != null && tokens.isNotEmpty) {
      buffer.writeln('<ul class="profile-capture-token-list">');
      for (final token in tokens) {
        final label = token.label?.trim().isNotEmpty == true
            ? token.label!
            : 'Unlabeled token';
        final statusText = token.isRevoked
            ? 'Revoked ${_monthYear(token.revokedAt!)}'
            : token.lastUsedAt != null
            ? 'Last used ${_monthYear(token.lastUsedAt!)}'
            : 'Never used yet';
        buffer.writeln(
          '<li class="${token.isRevoked ? 'profile-capture-token-revoked' : ''}">'
          '<div><strong>${_escapeHtml(label)}</strong><small>Created ${_escapeHtml(_monthYear(token.createdAt))} '
          '&middot; ${_escapeHtml(statusText)}</small></div>'
          '${token.isRevoked ? '' : '<button class="profile-capture-token-revoke" data-token-id="${token.id}" type="button">Revoke</button>'}'
          '</li>',
        );
      }
      buffer.writeln('</ul>');
    } else if (tokens != null) {
      buffer.writeln(
        '<p class="profile-capture-tokens-empty">No tokens yet.</p>',
      );
    }

    buffer.writeln(
      '<button id="profile-generate-capture-token" class="profile-generate-capture-token" type="button"${_generatingCaptureToken ? ' disabled' : ''}>'
      '${_generatingCaptureToken ? 'Generating…' : 'Generate a new token'}</button>',
    );
    buffer.writeln('</section>');
    return buffer.toString();
  }

  void _attachListeners() {
    final form = outputElement.querySelector('#profile-form');
    form?.addEventListener(
      'submit',
      ((web.Event event) {
        event.preventDefault();
        unawaited(_save());
      }).toJS,
    );
    for (final id in const ['profile-sign-out', 'profile-rail-sign-out']) {
      outputElement
          .querySelector('#$id')
          ?.addEventListener(
            'click',
            ((web.Event _) => unawaited(_signOut())).toJS,
          );
    }

    outputElement
        .querySelector('#profile-generate-capture-token')
        ?.addEventListener(
          'click',
          ((web.Event _) => unawaited(_generateCaptureToken())).toJS,
        );

    final revokeButtons = outputElement.querySelectorAll(
      'button.profile-capture-token-revoke',
    );
    for (var i = 0; i < revokeButtons.length; i++) {
      final button = revokeButtons.item(i) as web.HTMLButtonElement;
      final tokenId = button.getAttribute('data-token-id')!;
      button.addEventListener(
        'click',
        ((web.Event _) => unawaited(_revokeCaptureToken(tokenId))).toJS,
      );
    }
  }

  /// Generates a new personal capture token and shows its raw value once
  /// (see [_renderCaptureTokensSection]). Clears any previously-shown raw
  /// value first -- only the most recently generated token is ever on
  /// screen at once.
  Future<void> _generateCaptureToken() async {
    _generatingCaptureToken = true;
    _captureTokenError = null;
    _newlyCreatedToken = null;
    _render();
    try {
      final token = await createCaptureToken();
      _newlyCreatedToken = token;
      _captureTokens = await listCaptureTokens();
    } on CaptureTokenUnavailable catch (e) {
      _captureTokenError = e.message;
    } catch (_) {
      _captureTokenError = 'Could not generate a token right now.';
    } finally {
      _generatingCaptureToken = false;
      _render();
    }
  }

  Future<void> _revokeCaptureToken(String tokenId) async {
    _captureTokenError = null;
    try {
      await revokeCaptureToken(tokenId);
      _captureTokens = await listCaptureTokens();
      _render();
    } on CaptureTokenUnavailable catch (e) {
      _captureTokenError = e.message;
      _render();
    } catch (_) {
      _captureTokenError = 'Could not revoke that token right now.';
      _render();
    }
  }

  Future<void> _save() async {
    final name = outputElement.querySelector(
      '#profile-display-name',
    ) as web.HTMLInputElement;
    final role = outputElement.querySelector(
      '#profile-role-title',
    ) as web.HTMLInputElement;
    final company =
        outputElement.querySelector('#profile-company') as web.HTMLInputElement;
    final selected = outputElement.querySelector(
      'input[name="review-focus"]:checked',
    ) as web.HTMLInputElement?;
    final save =
        outputElement.querySelector('#profile-save') as web.HTMLButtonElement;
    if (selected == null) return;
    save.disabled = true;
    save.textContent = 'Saving...';
    _notice = null;
    _error = null;
    try {
      _profile = await updateCurrentUserProfile(
        displayName: name.value,
        roleTitle: role.value,
        company: company.value,
        reviewFocus: ReviewFocus.values.byName(selected.value),
      );
      _notice = 'Profile saved. Your reviewer identity is up to date.';
      _render();
    } on FormatException catch (error) {
      _error = error.message;
      _render();
    } catch (error) {
      web.console.error('SapphireAI profile save failed: $error'.toJS);
      _error = 'Profile could not be saved. Please try again.';
      _render();
    }
  }

  Future<void> _signOut() async {
    try {
      await signOutOfSapphireAI();
      navigateTo(Uri.base.resolve('/'));
    } catch (error) {
      web.console.error('SapphireAI sign out failed: $error'.toJS);
      _error = 'Could not sign out. Please try again.';
      _render();
    }
  }

  void _renderLoading() {
    outputElement.innerHTML =
        '''
<div class="dashboard-shell profile-shell route-profile-loading">
  <aside class="dashboard-rail"><div class="dashboard-brand">$sapphireMarkHtml$sapphireBrandLockupHtml</div><nav class="dashboard-rail-nav"><span class="dashboard-rail-label">Workspace</span><span class="route-skeleton route-skeleton-nav"></span><span class="route-skeleton route-skeleton-nav route-skeleton-short"></span></nav><div class="route-bootstrap-account"><span class="route-skeleton route-skeleton-avatar"></span><span class="route-skeleton route-skeleton-account"></span></div></aside>
  <main class="dashboard-main"><header class="dashboard-topbar"><div class="dashboard-breadcrumb"><span>Workspace</span><i></i><strong>Profile</strong></div><span class="dashboard-source"><i></i>Account</span></header><div class="route-bootstrap-content"><span class="route-skeleton route-skeleton-kicker"></span><span class="route-skeleton route-skeleton-title"></span><span class="route-skeleton route-skeleton-copy"></span><div class="route-skeleton-panel"><span class="route-skeleton route-skeleton-row"></span><span class="route-skeleton route-skeleton-row"></span><span class="route-skeleton route-skeleton-row"></span></div></div></main>
</div>
'''
            .toJS;
  }

  void _renderFailure() {
    outputElement.innerHTML =
        '<div class="onboarding-state">$sapphireMarkHtml<h1>Profile unavailable</h1><p>Your account is signed in, but SapphireAI could not load your profile right now.</p><button id="profile-retry" type="button">Try again</button><a href="${_escapeHtml(profileReturnRoute(current: Uri.base).toString())}">Return to workspace</a></div>'
            .toJS;
    outputElement
        .querySelector('#profile-retry')
        ?.addEventListener('click', ((web.Event _) => unawaited(load())).toJS);
  }

  int _daysRemaining(DateTime end) {
    final difference = end.difference(DateTime.now().toUtc());
    if (difference.isNegative) return 0;
    return (difference.inHours / 24).ceil();
  }

  String _monthYear(DateTime date) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${months[date.month - 1]} ${date.year}';
  }

  String _initials(String value) {
    final words = value
        .split(RegExp(r'[^A-Za-z0-9]+'))
        .where((word) => word.isNotEmpty)
        .toList();
    if (words.isEmpty) return 'SA';
    if (words.length == 1) return words.first.substring(0, 1).toUpperCase();
    return '${words.first[0]}${words.last[0]}'.toUpperCase();
  }

  String _escapeHtml(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');
}
