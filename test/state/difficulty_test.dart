import 'package:flutter_test/flutter_test.dart';
import 'package:numberama/state/difficulty.dart';

void main() {
  group('Difficulty.daily', () {
    test('the Daily Challenge is always Hard', () {
      expect(Difficulty.daily, Difficulty.hard);
    });
  });

  group('Difficulty tiers actually differ mechanically', () {
    test('auto-row interval gets faster from easy to hard', () {
      expect(Difficulty.easy.autoRowIntervalSeconds,
          greaterThan(Difficulty.medium.autoRowIntervalSeconds));
      expect(Difficulty.medium.autoRowIntervalSeconds,
          greaterThan(Difficulty.hard.autoRowIntervalSeconds));
    });

    test('starting rows increase from easy to hard', () {
      expect(Difficulty.easy.initialRows, lessThan(Difficulty.medium.initialRows));
      expect(Difficulty.medium.initialRows, lessThan(Difficulty.hard.initialRows));
    });

    test('tile value range is the same 1-10 spread on every tier', () {
      expect(Difficulty.easy.maxTileValue, 10);
      expect(Difficulty.medium.maxTileValue, 10);
      expect(Difficulty.hard.maxTileValue, 10);
    });

    test('Daily Rush countdown is a fixed 60 seconds on every tier', () {
      // Harder tiers get their pressure from pair distance and sum-pair
      // chance instead - see Difficulty.rushDuration.
      for (final tier in Difficulty.values) {
        expect(tier.rushDuration, const Duration(seconds: 60));
      }
    });
  });
}
