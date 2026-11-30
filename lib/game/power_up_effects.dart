import 'dart:async';
import 'dart:math';
import 'dart:ui';

import 'package:flame/components.dart';
import 'package:flame/particles.dart';
import 'package:flutter/animation.dart';

import '../theme/app_colors.dart';

/// Short-lived, purely visual components for the power-up flourishes (see
/// [GridComponent.playClearRowEffect] and friends). None of these touch
/// game state - each draws for a fixed duration, then removes itself.

/// Drives [onUpdate] from 0 to 1 over [duration] (eased by [curve]), then
/// removes itself and resolves [done]. A minimal stand-in for an [Effect]
/// on values that aren't a component's position/scale/angle - e.g. a
/// tile's render-only flash, glow, or centered pop scale.
class TweenComponent extends Component {
  TweenComponent({
    required this.duration,
    required this.onUpdate,
    this.curve = Curves.linear,
  });

  final double duration;
  final void Function(double t) onUpdate;
  final Curve curve;

  final _completer = Completer<void>();
  double _elapsed = 0;

  Future<void> get done => _completer.future;

  @override
  void update(double dt) {
    _elapsed += dt;
    final raw = duration <= 0 ? 1.0 : (_elapsed / duration).clamp(0.0, 1.0);
    onUpdate(curve.transform(raw));
    if (raw >= 1) {
      removeFromParent();
      if (!_completer.isCompleted) _completer.complete();
    }
  }

  @override
  void onRemove() {
    // Removed early (e.g. the game tore down mid-animation) - still let
    // anything awaiting [done] move on.
    if (!_completer.isCompleted) _completer.complete();
    super.onRemove();
  }
}

/// The clear-row power-up's laser: a glowing vertical bar that sweeps left
/// to right across one row, trailing a fading teal wash. Reports its
/// current x (local to the row) every frame via [onSweep], so the caller
/// can shatter each tile at the moment the beam actually reaches it.
class RowSweepBeam extends PositionComponent {
  RowSweepBeam({
    required super.position,
    required super.size,
    required this.duration,
    required this.onSweep,
  });

  final double duration;
  final void Function(double x) onSweep;

  final _completer = Completer<void>();
  double _elapsed = 0;

  Future<void> get done => _completer.future;

  double get _x =>
      Curves.easeInOutCubic.transform((_elapsed / duration).clamp(0.0, 1.0)) *
      size.x;

  @override
  void update(double dt) {
    super.update(dt);
    _elapsed += dt;
    onSweep(_x);
    if (_elapsed >= duration) {
      removeFromParent();
      if (!_completer.isCompleted) _completer.complete();
    }
  }

  @override
  void onRemove() {
    if (!_completer.isCompleted) _completer.complete();
    super.onRemove();
  }

  @override
  void render(Canvas canvas) {
    final x = _x;
    final h = size.y;
    final trail = size.x * 0.45;

    // Fading wash behind the beam.
    final trailRect = Rect.fromLTRB(max(0, x - trail), 0, x, h);
    if (trailRect.width > 0) {
      canvas.drawRect(
        trailRect,
        Paint()
          ..shader = Gradient.linear(
            Offset(trailRect.left, 0),
            Offset(trailRect.right, 0),
            [
              AppColors.teal.withValues(alpha: 0),
              AppColors.teal.withValues(alpha: 0.28),
            ],
          ),
      );
    }

    // Beam: wide blurred halo, then a crisp white-hot core. Overshoots the
    // row's height a little so it reads as a beam, not a cell border.
    final overshoot = h * 0.25;
    final halo = Rect.fromCenter(
        center: Offset(x, h / 2), width: h * 0.45, height: h + overshoot * 2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(halo, Radius.circular(h * 0.2)),
      Paint()
        ..color = AppColors.teal.withValues(alpha: 0.75)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, h * 0.18),
    );
    final core = Rect.fromCenter(
        center: Offset(x, h / 2), width: max(3, h * 0.07), height: h + overshoot);
    canvas.drawRRect(
      RRect.fromRectAndRadius(core, Radius.circular(core.width)),
      Paint()..color = AppColors.textHi,
    );
  }
}

/// A horizontal glow band that flashes over a just-cleared row and fades
/// out - the "impact" beat after [RowSweepBeam] finishes.
class RowFlash extends PositionComponent {
  RowFlash({
    required super.position,
    required super.size,
    this.color = AppColors.amber,
    this.spread,
    this.intensity = 0.55,
  });

  final Color color;

  /// Peak opacity of the glow.
  final double intensity;

  /// How far the glow grows past its rect as it fades - defaults to a
  /// third of its height (right for one row; a whole-board flash passes
  /// something smaller).
  final double? spread;

  static const _duration = 0.4;
  double _tween = 0;

  @override
  void update(double dt) {
    super.update(dt);
    _tween += dt / _duration;
    if (_tween >= 1) removeFromParent();
  }

  @override
  void render(Canvas canvas) {
    final fade = 1 - Curves.easeOut.transform(_tween.clamp(0.0, 1.0));
    final reach = spread ?? size.y * 0.35;
    final grow = reach * _tween;
    final rect = Rect.fromLTRB(-grow, -grow, size.x + grow, size.y + grow);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(reach * 0.85)),
      Paint()
        ..color = color.withValues(alpha: intensity * fade)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, reach * 0.85),
    );
  }
}

/// The shuffle power-up's energy wave: a bright ring expanding from
/// [center] out to [endRadius], trailing a faint teal wash. Reports its
/// current radius every frame via [onSweep], so the caller can spin each
/// tile at the moment the wavefront actually reaches it - the radial
/// counterpart to [RowSweepBeam].
class RadialSweep extends PositionComponent {
  RadialSweep({
    required Vector2 center,
    required this.endRadius,
    required this.duration,
    required this.onSweep,
    required this.thickness,
  }) : super(position: center);

  final double endRadius;
  final double duration;
  final void Function(double radius) onSweep;

  /// The ring's core stroke width - the board's cell size scales it.
  final double thickness;

  final _completer = Completer<void>();
  double _elapsed = 0;

  Future<void> get done => _completer.future;

  double get _radius =>
      Curves.easeInOutCubic.transform((_elapsed / duration).clamp(0.0, 1.0)) *
      endRadius;

  @override
  void update(double dt) {
    super.update(dt);
    _elapsed += dt;
    onSweep(_radius);
    if (_elapsed >= duration) {
      removeFromParent();
      if (!_completer.isCompleted) _completer.complete();
    }
  }

  @override
  void onRemove() {
    if (!_completer.isCompleted) _completer.complete();
    super.onRemove();
  }

  @override
  void render(Canvas canvas) {
    final r = _radius;
    if (r <= 0) return;
    final t = (_elapsed / duration).clamp(0.0, 1.0);

    // Wash inside the wavefront, brightest just behind it.
    canvas.drawCircle(
      Offset.zero,
      r,
      Paint()
        ..shader = Gradient.radial(
          Offset.zero,
          r,
          [
            AppColors.teal.withValues(alpha: 0),
            AppColors.teal.withValues(alpha: 0.22 * (1 - t * 0.5)),
          ],
          [0.55, 1],
        ),
    );
    // Halo, then white-hot core.
    canvas.drawCircle(
      Offset.zero,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = thickness * 4
        ..color = AppColors.teal.withValues(alpha: 0.7)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, thickness * 2.5),
    );
    canvas.drawCircle(
      Offset.zero,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = thickness
        ..color = AppColors.textHi,
    );
  }
}

/// An expanding, fading ring - the hint power-up's ping around each
/// hinted tile.
class ShockwaveRing extends PositionComponent {
  ShockwaveRing({
    required Vector2 center,
    required this.startRadius,
    required this.endRadius,
    this.duration = 0.5,
    this.color = AppColors.teal,
    this.strokeWidth = 4,
  }) : super(position: center);

  final double startRadius;
  final double endRadius;
  final double duration;
  final Color color;
  final double strokeWidth;

  double _elapsed = 0;

  @override
  void update(double dt) {
    super.update(dt);
    _elapsed += dt;
    if (_elapsed >= duration) removeFromParent();
  }

  @override
  void render(Canvas canvas) {
    final t = Curves.easeOutCubic.transform((_elapsed / duration).clamp(0, 1));
    final radius = startRadius + (endRadius - startRadius) * t;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth * (1 - t * 0.7)
      ..color = color.withValues(alpha: 0.85 * (1 - t));
    canvas.drawCircle(Offset.zero, radius, paint);
    canvas.drawCircle(
      Offset.zero,
      radius,
      paint
        ..strokeWidth = strokeWidth * 3
        ..color = color.withValues(alpha: 0.25 * (1 - t))
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, strokeWidth * 2),
    );
  }
}

const _shardColors = [AppColors.teal, AppColors.amber, AppColors.textHi];

/// A burst of spinning tile shards flying out of [center] under gravity,
/// fading as they fall - what a tile breaks into when the clear-row beam
/// hits it. [scale] is the board's tile size, so the burst reads the same
/// on a phone or a tablet.
ParticleSystemComponent shardBurst({
  required Vector2 center,
  required double scale,
  required Random random,
}) {
  return ParticleSystemComponent(
    position: center,
    particle: Particle.generate(
      count: 14,
      lifespan: 0.75,
      generator: (i) {
        // Mostly upward and outward - a pop, not a drip.
        final angle = -pi / 2 + (random.nextDouble() - 0.5) * pi * 1.4;
        final speed = scale * (2.5 + random.nextDouble() * 4.5);
        final shard = scale * (0.1 + random.nextDouble() * 0.12);
        final color = _shardColors[i % _shardColors.length];
        final spin = (random.nextBool() ? 1 : -1) * (2 + random.nextDouble() * 5);
        return AcceleratedParticle(
          speed: Vector2(cos(angle), sin(angle)) * speed,
          acceleration: Vector2(0, scale * 14),
          child: ComputedParticle(
            renderer: (canvas, particle) {
              final fade = 1 - Curves.easeIn.transform(particle.progress);
              canvas.save();
              canvas.rotate(spin * particle.progress);
              canvas.drawRRect(
                RRect.fromRectAndRadius(
                  Rect.fromCenter(
                      center: Offset.zero, width: shard, height: shard),
                  Radius.circular(shard * 0.25),
                ),
                Paint()..color = color.withValues(alpha: fade),
              );
              canvas.restore();
            },
          ),
        );
      },
    ),
  );
}

/// A small ring of twinkling dots drifting out of [center] - the hint
/// power-up's sparkle.
ParticleSystemComponent sparkleBurst({
  required Vector2 center,
  required double scale,
  required Random random,
  int count = 10,
}) {
  return ParticleSystemComponent(
    position: center,
    particle: Particle.generate(
      count: count,
      lifespan: 0.6,
      generator: (i) {
        final angle = i / count * 2 * pi + random.nextDouble() * 0.4;
        final speed = scale * (1.2 + random.nextDouble() * 1.2);
        return MovingParticle(
          from: Vector2.zero(),
          to: Vector2(cos(angle), sin(angle)) * speed,
          curve: Curves.easeOutCubic,
          child: ComputedParticle(
            renderer: (canvas, particle) {
              final t = particle.progress;
              canvas.drawCircle(
                Offset.zero,
                scale * 0.06 * (1 - t * 0.5),
                Paint()
                  ..color = (i.isEven ? AppColors.teal : AppColors.textHi)
                      .withValues(alpha: 1 - t),
              );
            },
          ),
        );
      },
    ),
  );
}
