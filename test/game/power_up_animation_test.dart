import 'dart:math';

import 'package:flame_test/flame_test.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:numberama/game/grid_component.dart';
import 'package:numberama/game/numberama_game.dart';
import 'package:numberama/game/tile_component.dart';
import 'package:numberama/state/game_state.dart';

/// Same audio channel mock as numberama_game_test.dart - every power-up
/// plays a sound.
void _mockAudioPlatformChannels() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final name in ['xyz.luan/audioplayers.global', 'xyz.luan/audioplayers']) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(MethodChannel(name), (call) async => null);
  }
}

const double _noAutoRows = 1e6;

/// Ticks [game] until [action] resolves - the power-up flourishes are
/// driven by game updates (and, for shuffle's ripple, short real delays),
/// so neither alone is enough. [midway] runs once, a few frames in.
Future<void> _drive(
  NumberamaGame game,
  Future<void> action, {
  void Function()? midway,
}) async {
  var done = false;
  action.then((_) => done = true);
  for (var frame = 0; !done && frame < 600; frame++) {
    if (frame == 15) midway?.call();
    game.update(1 / 60);
    await game.ready();
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
  expect(done, isTrue, reason: 'power-up animation never finished');
  // Let the bouncy drop and any leftover particles settle.
  for (var i = 0; i < 60; i++) {
    game.update(1 / 60);
    await game.ready();
  }
}

NumberamaGame _game({bool reduceMotion = false}) => NumberamaGame(
      gameStateNotifier: GameStateNotifier(),
      random: Random(1),
      autoRowIntervalSeconds: _noAutoRows,
      reduceMotion: reduceMotion,
    );

void main() {
  _mockAudioPlatformChannels();

  testWithGame<NumberamaGame>(
    'clear row sweeps away exactly the bottom row and lands the stack',
    _game,
    (game) async {
      await game.ready();
      final grid = game.gridComponent;
      final bottom = grid.bottomRowTiles;
      expect(bottom, hasLength(GridComponent.columns));

      await _drive(game, game.selectionManager.clearRow());

      expect(grid.tileCount, GridComponent.columns * 2);
      expect(bottom.any((tile) => tile.isMounted), isFalse);
      expect(
        grid.activeTiles.every((t) => t.visualState == TileVisualState.idle),
        isTrue,
      );
    },
  );

  testWithGame<NumberamaGame>(
    'a row rising mid-animation is not the one that gets cleared',
    _game,
    (game) async {
      await game.ready();
      final grid = game.gridComponent;
      final bottom = grid.bottomRowTiles;

      late List<TileComponent> risen;
      await _drive(
        game,
        game.selectionManager.clearRow(),
        midway: () {
          grid.addRow();
          risen = grid.bottomRowTiles;
        },
      );

      expect(grid.tileCount, GridComponent.columns * 3);
      expect(bottom.any((tile) => tile.isMounted), isFalse);
      expect(risen.every((tile) => tile.isMounted), isTrue);
    },
  );

  testWithGame<NumberamaGame>(
    'Reduce Motion still clears the row, via the plain animation',
    () => _game(reduceMotion: true),
    (game) async {
      await game.ready();
      await _drive(game, game.selectionManager.clearRow());
      expect(game.gridComponent.tileCount, GridComponent.columns * 2);
    },
  );

  testWithGame<NumberamaGame>(
    'shuffle wave only rearranges numbers and keeps a selected tile selected',
    _game,
    (game) async {
      await game.ready();
      final grid = game.gridComponent;
      final before = [for (final t in grid.activeTiles) t.value]..sort();
      final picked = grid.activeTiles.first;
      game.selectionManager.onTileTapped(picked);

      await _drive(game, game.selectionManager.shuffle());

      expect([for (final t in grid.activeTiles) t.value]..sort(), before);
      expect(picked.visualState, TileVisualState.selected);
      expect(
        grid.activeTiles
            .where((t) => t != picked)
            .every((t) => t.visualState == TileVisualState.idle),
        isTrue,
      );
    },
  );

  testWithGame<NumberamaGame>(
    'shuffle and hint flourishes finish and leave the board intact',
    _game,
    (game) async {
      await game.ready();
      final grid = game.gridComponent;
      final count = grid.tileCount;

      await _drive(game, game.selectionManager.shuffle());
      expect(grid.tileCount, count);
      expect(grid.activeTiles.every((t) => t.scale.x == 1), isTrue);

      await _drive(game, game.selectionManager.hint());
      expect(grid.tileCount, count);
      expect(grid.activeTiles.any((t) => t.isHinted), isFalse);
    },
  );
}
