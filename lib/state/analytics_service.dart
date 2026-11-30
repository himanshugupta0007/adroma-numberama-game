import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Thin wrapper around this app's handful of custom Firebase Analytics
/// events. Framework-agnostic (no Flame/widget imports) so it can be called
/// from both Flame components and Flutter widgets alike - same shape as
/// [AudioService], and for the same reason: a plain singleton reachable
/// without a Riverpod `ref`, plus [analyticsServiceProvider] for call sites
/// that do have one.
///
/// `session_start` and (once AdMob is linked to Firebase in the console)
/// `ad_impression` are both collected automatically the moment Firebase
/// Analytics initializes - neither needs a method here.
///
/// Every log is fire-and-forget and never throws: analytics must never be
/// able to break gameplay. If Firebase isn't initialized (widget tests, or
/// a failed init) events are silently dropped.
class AnalyticsService {
  AnalyticsService._();

  static final AnalyticsService instance = AnalyticsService._();

  /// Test hook: when set, every event is routed here instead of Firebase,
  /// so tests can assert on what was logged without a Firebase app.
  @visibleForTesting
  void Function(String name, Map<String, Object> parameters)? debugOnLog;

  Future<void> _log(String name, Map<String, Object> parameters) async {
    final hook = debugOnLog;
    if (hook != null) {
      hook(name, parameters);
      return;
    }
    try {
      if (Firebase.apps.isEmpty) return;
      await FirebaseAnalytics.instance
          .logEvent(name: name, parameters: parameters);
    } catch (e) {
      debugPrint('Analytics event "$name" failed: $e');
    }
  }

  /// A round (Classic, Rush or Daily Challenge) was started.
  Future<void> logGameStart({
    required String mode,
    required String difficulty,
    required bool isDaily,
  }) =>
      _log('game_start', {
        'mode': mode,
        'difficulty': difficulty,
        // Firebase Analytics parameters must be String or num - no bools.
        'is_daily': isDaily ? 1 : 0,
      });

  /// A round ended, win or loss - fired once per round as the round-end
  /// card appears.
  Future<void> logGameOver({
    required String mode,
    required String difficulty,
    required bool isDaily,
    required bool won,
    required int score,
    required int pairs,
    required int bestCombo,
    required Duration elapsed,
  }) =>
      _log('game_over', {
        'mode': mode,
        'difficulty': difficulty,
        'is_daily': isDaily ? 1 : 0,
        'won': won ? 1 : 0,
        'score': score,
        'pairs': pairs,
        'best_combo': bestCombo,
        'duration_sec': elapsed.inSeconds,
      });

  /// A Daily Challenge round ended (win or loss), after the streak has
  /// already been updated - callers should read the fresh streak value and
  /// pass it here, not the pre-round one.
  Future<void> logDailyChallengePlayed({
    required int streak,
    required int score,
    required bool won,
    required int stars,
  }) =>
      _log('daily_challenge_played', {
        'streak': streak,
        'score': score,
        'won': won ? 1 : 0,
        'stars': stars,
      });

  /// A rewarded ad was watched to completion and its reward granted -
  /// unlike [logAdShown], never fires for an ad closed or skipped early.
  Future<void> logAdWatched(String adType) =>
      _log('ad_watched', {'ad_type': adType});

  /// An ad was actually shown (impression), watched to the end or not.
  Future<void> logAdShown(String adType) =>
      _log('ad_shown', {'ad_type': adType});

  /// An in-app purchase was verified (not the initial "pending" state).
  Future<void> logIapPurchase({
    required String productId,
    required double value,
    required String currency,
  }) async {
    if (debugOnLog != null) {
      return _log('purchase', {
        'item_id': productId,
        'value': value,
        'currency': currency,
      });
    }
    try {
      if (Firebase.apps.isEmpty) return;
      await FirebaseAnalytics.instance.logPurchase(
        currency: currency,
        value: value,
        items: [AnalyticsEventItem(itemId: productId)],
      );
    } catch (e) {
      debugPrint('Analytics purchase event failed: $e');
    }
  }
}

final analyticsServiceProvider = Provider<AnalyticsService>((ref) {
  return AnalyticsService.instance;
});
