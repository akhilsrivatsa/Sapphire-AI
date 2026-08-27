import 'package:supabase/supabase.dart';
import 'package:web/web.dart' as web;

/// Lets Supabase's auth client remember a short-lived security value
/// between redirecting the browser to GitHub and GitHub sending it back.
/// Backed by the browser's local storage — required wiring, not something
/// with any product-visible behavior of its own.
class BrowserAuthStorage extends GotrueAsyncStorage {
  const BrowserAuthStorage();

  @override
  Future<String?> getItem({required String key}) async {
    return web.window.localStorage.getItem(key);
  }

  @override
  Future<void> setItem({required String key, required String value}) async {
    web.window.localStorage.setItem(key, value);
  }

  @override
  Future<void> removeItem({required String key}) async {
    web.window.localStorage.removeItem(key);
  }
}
