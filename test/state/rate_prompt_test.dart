import 'package:flutter_test/flutter_test.dart';
import 'package:numberama/state/preferences_service.dart';

import '../helpers/test_prefs_box.dart';

void main() {
  group('PreferencesService.shouldShowRoundEndRatePrompt', () {
    test('Daily asks once, on the 5th finished round only', () async {
      final prefs = PreferencesService(await openTestPrefsBox());
      final asked = [
        for (var i = 0; i < 12; i++)
          prefs.shouldShowRoundEndRatePrompt(
            isDaily: true,
            roundNumber: prefs.registerDailyRoundPlayed(),
          ),
      ];
      expect([for (var i = 0; i < 12; i++) if (asked[i]) i + 1], [5]);
    });

    test('Classic asks on every 5th round', () async {
      final prefs = PreferencesService(await openTestPrefsBox());
      final asked = [
        for (var i = 0; i < 16; i++)
          prefs.shouldShowRoundEndRatePrompt(
            isDaily: false,
            roundNumber: prefs.registerClassicRoundPlayed(),
          ),
      ];
      expect([for (var i = 0; i < 16; i++) if (asked[i]) i + 1], [5, 10, 15]);
    });

    test('Daily and Classic counts are independent', () async {
      final prefs = PreferencesService(await openTestPrefsBox());
      for (var i = 0; i < 4; i++) {
        prefs.registerClassicRoundPlayed();
      }
      expect(prefs.registerDailyRoundPlayed(), 1);
      expect(prefs.classicRoundsPlayed, 4);
    });

    test('never asks once the player has rated', () async {
      final prefs = PreferencesService(await openTestPrefsBox());
      await prefs.setHasRated();
      expect(prefs.shouldShowRoundEndRatePrompt(isDaily: true, roundNumber: 5),
          isFalse);
      expect(
          prefs.shouldShowRoundEndRatePrompt(isDaily: false, roundNumber: 10),
          isFalse);
    });
  });
}
