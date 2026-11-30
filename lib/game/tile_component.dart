import 'dart:async';
import 'dart:math';

import 'package:flame/components.dart';
import 'package:flame/effects.dart';
import 'package:flame/events.dart';
import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_text_styles.dart';
import 'power_up_effects.dart';

/// Visual/interaction state of a tile. Purely presentational - whether a
/// tile *should* be selected, cleared, etc. is decided by SelectionManager,
/// never by this component itself.
enum TileVisualState { idle, selected, clearing, shaking }

/// Renders a single number tile and reports taps upward. Contains no game
/// rules (no pairing/validity logic, no score/move bookkeeping) - all of
/// that lives in SelectionManager.
class TileComponent extends PositionComponent with TapCallbacks {
  TileComponent({
    required this.value,
    required this.onTileTapped,
    required super.position,
    required super.size,
  }) : super(anchor: Anchor.topLeft);

  /// The face value of this tile, 1-10. Mutable only for the shuffle
  /// power-up (see [setValue]) - every other rule in the game treats a
  /// tile's value as fixed for its lifetime.
  int value;

  /// Callback invoked on tap. SelectionManager passes itself in via this
  /// function reference so the tile never needs to know about it directly.
  final void Function(TileComponent tile) onTileTapped;

  TileVisualState visualState = TileVisualState.idle;

  /// Whether the hint power-up is currently pulsing this tile. Kept
  /// separate from [visualState] (rather than adding a `hint` case) since a
  /// hint is a transient highlight, not an interaction-gating state - the
  /// tile stays tappable and idle/selected logic is unaffected while it's
  /// hinted.
  bool isHinted = false;

  static const _idleColor = AppColors.surfaceRaised;
  static const _selectedColor = AppColors.amber;
  static const _idleTextColor = AppColors.textMid;
  static const _selectedTextColor = AppColors.bgNavy;
  static const _hintRingColor = AppColors.teal;
  static const _cornerRadiusFactor = 0.16;

  /// Render-only power-up flourish state (see [playChargeAnimation]/
  /// [playShatterAnimation]), applied around the tile's *center* in
  /// [render]. Kept off the component's own [scale]/[angle] on purpose:
  /// tiles are anchored top-left (layout positions assume it), so a real
  /// [ScaleEffect] would shrink toward the corner instead of in place.
  double _fxScale = 1;
  double _fxAngle = 0;

  /// 0-1 white-hot overlay - the moment the clear-row beam hits.
  double _fxFlash = 0;

  /// 0-1 teal halo behind the tile - the "charging" read before a clear.
  double _fxGlow = 0;

  @override
  void render(Canvas canvas) {
    final rect = size.toRect();
    final rrect = RRect.fromRectAndRadius(
      rect,
      Radius.circular(size.x * _cornerRadiusFactor),
    );

    final hasFx = _fxScale != 1 || _fxAngle != 0;
    if (hasFx) {
      canvas.save();
      canvas.translate(size.x / 2, size.y / 2);
      canvas.rotate(_fxAngle);
      canvas.scale(_fxScale);
      canvas.translate(-size.x / 2, -size.y / 2);
    }

    if (_fxGlow > 0) {
      canvas.drawRRect(
        rrect.inflate(size.x * 0.06),
        Paint()
          ..color = AppColors.teal.withValues(alpha: 0.7 * _fxGlow)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, size.x * 0.12),
      );
    }

    final isSelected = visualState == TileVisualState.selected;
    final bgColor = isSelected ? _selectedColor : _idleColor;
    canvas.drawRRect(rrect, Paint()..color = bgColor);

    if (isHinted) {
      canvas.drawRRect(
        rrect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = _hintRingColor,
      );
    }

    final textColor = isSelected ? _selectedTextColor : _idleTextColor;
    final textPaint = TextPaint(
      style: AppTextStyles.mono(
        size.y * 0.5,
        weight: FontWeight.bold,
        color: textColor,
      ),
    );
    textPaint.render(
      canvas,
      '$value',
      Vector2(size.x / 2, size.y / 2),
      anchor: Anchor.center,
    );

    if (_fxGlow > 0) {
      canvas.drawRRect(
        rrect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = AppColors.teal.withValues(alpha: _fxGlow),
      );
    }
    if (_fxFlash > 0) {
      canvas.drawRRect(
        rrect,
        Paint()..color = AppColors.textHi.withValues(alpha: 0.9 * _fxFlash),
      );
    }

    if (hasFx) canvas.restore();
  }

  @override
  void onTapDown(TapDownEvent event) {
    // Ignore taps while an animation owns this tile's state.
    if (visualState == TileVisualState.clearing) return;
    // TODO(sound): trigger tile-tap sound effect here - needs a dedicated
    // clip; every existing SFX already fires on the 2nd tile of a pair
    // (match/mismatch), so reusing one here would double up on that tap.
    onTileTapped(this);
  }

  /// Toggles idle <-> selected. Called by SelectionManager once it has
  /// decided a tap should register as a selection.
  void setSelected(bool selected) {
    if (visualState == TileVisualState.clearing) return;
    visualState = selected ? TileVisualState.selected : TileVisualState.idle;
  }

  /// Reassigns the number this tile displays, for the shuffle power-up.
  /// Deliberately doesn't touch position/identity/callbacks - only the
  /// rendered face value changes, which [render] picks up on its next
  /// frame with no extra signal needed.
  void setValue(int newValue) {
    value = newValue;
  }

  /// The shuffle power-up's "flip" flourish: squashes flat on the
  /// horizontal axis, swaps to [newValue] at the midpoint (while the tile
  /// is edge-on and the old number isn't visible), then unfolds back open -
  /// a card-flip read rather than the number just silently changing. The
  /// returned future resolves once the reveal finishes, so callers can
  /// stagger many tiles without their effects colliding.
  Future<void> playShuffleAnimation(int newValue) {
    final completer = Completer<void>();
    // Sound plays once per shuffle in SelectionManager.shuffle(), not once
    // per tile here.
    add(
      ScaleEffect.to(
        Vector2(0, 1),
        EffectController(duration: 0.12, curve: Curves.easeIn),
        onComplete: () {
          value = newValue;
          add(
            ScaleEffect.to(
              Vector2(1, 1),
              EffectController(duration: 0.15, curve: Curves.easeOut),
              onComplete: () => completer.complete(),
            ),
          );
        },
      ),
    );
    return completer.future;
  }

  /// The hint power-up's flourish: rings the tile and pulses it up and back
  /// twice, then drops the ring. Deliberately leaves [visualState] alone -
  /// unlike selection/clear/shake, a hint doesn't gate interaction, it's
  /// just pointing at a pair the player can still tap for themselves. The
  /// returned future resolves once the pulse finishes, so callers can await
  /// both tiles in the hinted pair.
  Future<void> playHintAnimation() {
    final completer = Completer<void>();
    isHinted = true;
    // Sound plays once per hint in SelectionManager.hint(), not once per
    // tile here.
    add(
      ScaleEffect.to(
        Vector2.all(1.12),
        EffectController(
          duration: 0.22,
          curve: Curves.easeInOut,
          alternate: true,
          repeatCount: 2,
        ),
        onComplete: () {
          isHinted = false;
          completer.complete();
        },
      ),
    );
    return completer.future;
  }

  /// Plays the "valid pair" clear animation and removes this tile from the
  /// component tree once it finishes. The returned future resolves when the
  /// animation completes, so callers can await both tiles in a pair.
  Future<void> playClearAnimation() {
    visualState = TileVisualState.clearing;
    final completer = Completer<void>();
    // Sound plays once per pair in SelectionManager._handleValidPair, not
    // once per tile here.
    add(
      ScaleEffect.to(
        Vector2.zero(),
        EffectController(duration: 0.2, curve: Curves.easeIn),
        onComplete: () {
          removeFromParent();
          completer.complete();
        },
      ),
    );
    return completer.future;
  }

  /// Power-up beat 1 (clear row and shuffle): the tile lights up teal and
  /// lifts a touch, "charging" before the beam/wave sweeps through. Marks it [TileVisualState.
  /// clearing] straight away so it can't be tapped mid-sequence.
  Future<void> playChargeAnimation() {
    visualState = TileVisualState.clearing;
    final tween = TweenComponent(
      duration: 0.16,
      curve: Curves.easeOut,
      onUpdate: (t) {
        _fxGlow = t;
        _fxScale = 1 + 0.06 * t;
      },
    );
    add(tween);
    return tween.done;
  }

  /// Shuffle power-up, the moment the wave reaches this tile: a white-hot
  /// flash, then one full spin with a pop, swapping to [newValue] at the
  /// halfway point (mid-blur, so the change reads as part of the spin),
  /// settling back to normal and to [restoreState] - whatever it was before
  /// [playChargeAnimation] locked it.
  Future<void> playShuffleSpin(
    int newValue, {
    required bool spinClockwise,
    required TileVisualState restoreState,
  }) {
    _fxFlash = 1;
    final direction = spinClockwise ? 1 : -1;
    var swapped = false;
    final tween = TweenComponent(
      duration: 0.36,
      onUpdate: (t) {
        _fxAngle = direction * 2 * pi * Curves.easeInOutCubic.transform(t);
        _fxScale = 1.06 + 0.2 * sin(pi * t) - 0.06 * t;
        _fxFlash = (1 - t * 2.5).clamp(0.0, 1.0);
        _fxGlow = 1 - Curves.easeIn.transform(t);
        if (!swapped && t >= 0.5) {
          swapped = true;
          value = newValue;
        }
      },
    );
    add(tween);
    return tween.done.then((_) {
      value = newValue;
      _fxAngle = 0;
      _fxScale = 1;
      _fxFlash = 0;
      _fxGlow = 0;
      visualState = restoreState;
    });
  }

  /// Clear-row power-up, beat 2 - the moment the beam reaches this tile: a
  /// white-hot flash and pop, then it spins down to nothing and removes
  /// itself. [spinClockwise] alternates per column so the row doesn't all
  /// twist the same way. The shard burst itself is spawned by the grid
  /// (it outlives the tile).
  Future<void> playShatterAnimation({required bool spinClockwise}) {
    visualState = TileVisualState.clearing;
    _fxFlash = 1;
    final direction = spinClockwise ? 1 : -1;
    final tween = TweenComponent(
      duration: 0.24,
      onUpdate: (t) {
        if (t < 0.3) {
          _fxScale = 1.06 + 0.18 * Curves.easeOut.transform(t / 0.3);
        } else {
          final k = Curves.easeIn.transform((t - 0.3) / 0.7);
          _fxScale = 1.24 * (1 - k);
          _fxAngle = direction * 0.8 * k;
        }
        _fxFlash = 1 - t;
        _fxGlow = 1 - t;
      },
    );
    add(tween);
    return tween.done.then((_) => removeFromParent());
  }

  /// Plays the "invalid pair" shake animation. Resets to idle when done via
  /// [onComplete] so SelectionManager can clear its selection at the right
  /// moment.
  void playShakeAnimation({VoidCallback? onComplete}) {
    visualState = TileVisualState.shaking;
    final shakeDistance = size.x * 0.08;
    // Sound plays once per pair in SelectionManager._handleInvalidPair,
    // not once per tile here.
    add(
      MoveEffect.by(
        Vector2(shakeDistance, 0),
        EffectController(
          duration: 0.05,
          alternate: true,
          repeatCount: 4,
        ),
        onComplete: () {
          visualState = TileVisualState.idle;
          onComplete?.call();
        },
      ),
    );
  }
}
