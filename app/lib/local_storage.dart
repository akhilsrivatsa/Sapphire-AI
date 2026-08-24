import 'dart:convert';
import 'package:web/web.dart' as web;
import 'models.dart';

/// Builds the local storage key that one PR's saved review state lives
/// under, so each PR's decisions stay separate from every other PR's.
String _storageKey(String owner, String repo, int prNumber) => 'diffstate:$owner/$repo/$prNumber';

/// Loads every saved review decision for one PR, keyed by section id.
/// Returns an empty map if nothing has been saved yet, or if what's stored
/// can't be read as valid data (e.g. left over from an incompatible
/// earlier format).
Map<String, ReviewStatus> loadReviewState(String owner, String repo, int prNumber) {
  final raw = web.window.localStorage.getItem(_storageKey(owner, repo, prNumber));
  if (raw == null) return {};

  try {
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    return decoded.map(
      (sectionId, statusValue) => MapEntry(sectionId, ReviewStatusDb.fromDb(statusValue as String)),
    );
  } catch (_) {
    return {};
  }
}

/// Saves one section's review decision, without disturbing whatever else
/// has already been saved for this PR.
void saveSectionStatus(String owner, String repo, int prNumber, String sectionId, ReviewStatus status) {
  final current = loadReviewState(owner, repo, prNumber);
  current[sectionId] = status;

  final asStrings = current.map((id, status) => MapEntry(id, status.dbValue));
  web.window.localStorage.setItem(_storageKey(owner, repo, prNumber), jsonEncode(asStrings));
}
