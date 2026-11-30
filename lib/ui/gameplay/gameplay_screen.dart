import 'package:flame/game.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../game/numberama_game.dart';
import '../../services/audio_service.dart';
import '../../services/notification_service.dart';
import '../../state/analytics_service.dart';
import '../../state/difficulty.dart';
import '../../state/game_mode.dart';
import '../../state/game_state.dart';
import '../../state/level_calculator.dart';
import '../../state/preferences_service.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_text_styles.dart';
import '../../widgets/dialog_card.dart';
import '../../widgets/gradient_button.dart';
import '../../widgets/graph_paper_background.dart';
import '../../widgets/max_width_box.dart';
import '../results/results_screen.dart';
import 'how_to_play_dialog.dart';
import 'power_bar.dart';
import 'sum_arc_overlay.dart';

/// The core play screen: HUD chrome (top bar, score row, power bar)
/// wrapped around the real [NumberamaGame] canvas. Owns exactly one
/// [NumberamaGame] instance for its lifetime, created once in [initState]
/// so score/phase updates (via Riverpod) never reconstruct the Flame game -
/// only narrowly-scoped HUD subtrees rebuild on state change.
class GameplayScreen extends ConsumerStatefulWidget {
  const GameplayScreen({
    super.key,
    required this.mode,
    this.difficulty = Difficulty.medium,
    this.isDaily = false,
  });

  final GameMode mode;

  /// The tier this round plays at - chosen by the player on Classic's
  /// difficulty picker, or always [Difficulty.daily] for the Daily
  /// Challenge.
  final Difficulty difficulty;

  /// Whether this round is today's Daily Challenge board rather than an
  /// ordinary Classic/Rush round - changes the top bar's pill, gates a
  /// replay to one attempt per day, and switches the results screen over
  /// to a star rating instead of "Play again".
  final bool isDaily;

  @override
  ConsumerState<GameplayScreen> createState() => _GameplayScreenState();
}

class _GameplayScreenState extends ConsumerState<GameplayScreen> {
  late final NumberamaGame _game;
  bool _navigatedToResults = false;

  /// Set the moment the round ends, to show [_RoundEndOverlay] over the
  /// board until the player taps its OK - otherwise the final row landing
  /// and the results screen arrive in the same instant and the player never
  /// actually sees *why* the round ended.
  _RoundEnd? _roundEnd;

  /// Opens the results screen; set by [_goToResults], run by the overlay's OK.
  VoidCallback? _openResults;

  @override
  void initState() {
    super.initState();
    // Riverpod forbids modifying a provider during a widget lifecycle
    // method (initState included) - no explicit reset() needed here
    // anyway, since NumberamaGame.onLoad() already calls
    // gameStateNotifier.startGame(), which fully resets score/moves/phase
    // and runs safely outside Flutter's build phase (it's Flame's own
    // async lifecycle, not a widget one).
    final notifier = ref.read(gameStateProvider.notifier);
    // Captured once per round, same as difficulty/isDaily below - Flame's
    // game-object tree has no reachable Riverpod ref to read this live.
    final prefs = ref.read(preferencesServiceProvider);
    AudioService.instance.setEnabled(prefs.soundEnabled);
    _game = NumberamaGame(
      gameStateNotifier: notifier,
      difficulty: widget.difficulty,
      isDaily: widget.isDaily,
      reduceMotion: prefs.reduceMotionEnabled,
      hapticsEnabled: prefs.hapticsEnabled,
    );
    AnalyticsService.instance.logGameStart(
      mode: widget.mode.name,
      difficulty: widget.difficulty.name,
      isDaily: widget.isDaily,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeShowHowToPlay());
  }

  /// Auto-shows the rules dialog the first time a player ever reaches this
  /// screen. Runs after the first frame (not synchronously in [initState])
  /// so `showDialog` has a [Navigator] to find, and marks the flag
  /// immediately rather than waiting on the dialog's dismissal - a player
  /// who kills the app mid-dialog shouldn't see it forced on them again.
  void _maybeShowHowToPlay() {
    if (!mounted) return;
    final prefs = ref.read(preferencesServiceProvider);
    if (prefs.hasSeenHowToPlay) return;
    prefs.setHasSeenHowToPlay();
    _showHowToPlay();
  }

  /// Shows the "How to Play" rules, pausing the round behind it - reused by
  /// both the first-time auto-show and the top bar's "?" button, so
  /// reviewing the rules mid-round doesn't let the auto-row timer or a
  /// stray tap keep advancing the game underneath the dialog.
  Future<void> _showHowToPlay() async {
    _game.pauseEngine();
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => HowToPlayDialog(
        onDismiss: () => Navigator.pop(dialogContext),
      ),
    );
    _game.resumeEngine();
  }

  void _goToResults(GameState state, {required bool won}) {
    if (_navigatedToResults) return;
    _navigatedToResults = true;
    final score = state.score;
    final pairs = state.moves;
    final bestCombo = state.bestCombo;
    final elapsed = state.startedAt != null
        ? DateTime.now().difference(state.startedAt!)
        : Duration.zero;

    // A new best counts on a loss too (a high score before getting stuck is
    // still a real achievement) - registers against every best-score
    // bucket (all-time, today, this month, this year) regardless of mode.
    final prefs = ref.read(preferencesServiceProvider);
    final isNewBest = prefs.registerRoundScore(score);

    var streakJustExtended = false;
    if (widget.isDaily) {
      // Win or loss, this cycle's one attempt is spent - there's no
      // board-state persistence to let a player resume an abandoned round
      // anyway, and gating on completion (not on tapping "Start") means
      // backing out of the pre-round dialogs doesn't cost an attempt.
      final now = DateTime.now();
      streakJustExtended = prefs.registerDailyPlayed(now);
      prefs.registerDailyCyclePlayed(now);
      // Re-arm the "ready" reminder for exactly when the next board
      // unlocks, so it never nags mid-cooldown - only once there's
      // actually something new to play.
      if (prefs.dailyReminderEnabled) {
        ref.read(notificationServiceProvider).scheduleDailyReadyReminder(
              now.add(dailyCycleDuration),
            );
      }
    }
    final dailyStars = widget.isDaily ? _starsForDaily(bestCombo, won: won) : 0;

    final analytics = AnalyticsService.instance;
    analytics.logGameOver(
      mode: widget.mode.name,
      difficulty: widget.difficulty.name,
      isDaily: widget.isDaily,
      won: won,
      score: score,
      pairs: pairs,
      bestCombo: bestCombo,
      elapsed: elapsed,
    );
    if (widget.isDaily) {
      analytics.logDailyChallengePlayed(
        streak: prefs.currentStreak,
        score: score,
        won: won,
        stars: dailyStars,
      );
    }
    // Classic has no daily puzzle index of its own - this stands in for
    // the results screen's Wordle-style "Numberama #N" share text.
    final classicRoundNumber =
        widget.isDaily ? 0 : prefs.registerClassicRoundPlayed();
    final showRatePrompt = prefs.shouldShowRoundEndRatePrompt(
      isDaily: widget.isDaily,
      roundNumber: widget.isDaily
          ? prefs.registerDailyRoundPlayed()
          : classicRoundNumber,
    );

    setState(() {
      _roundEnd = won
          ? _RoundEnd.cleared
          : widget.isDaily
              ? _RoundEnd.timeUp
              : _RoundEnd.boardFull;
    });

    _openResults = () {
      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => ResultsScreen(
            score: score,
            pairs: pairs,
            bestCombo: bestCombo,
            isNewBest: isNewBest,
            mode: widget.mode,
            won: won,
            isDaily: widget.isDaily,
            difficulty: widget.difficulty,
            dailyStars: dailyStars,
            elapsed: elapsed,
            streakJustExtended: streakJustExtended,
            classicRoundNumber: classicRoundNumber,
            showRatePrompt: showRatePrompt,
            attemptHistory: state.attemptHistory,
          ),
        ),
      );
    };
  }

  /// A simple, tunable heuristic for the Daily Challenge's star rating: 0
  /// on a loss, otherwise 1 star just for clearing the board plus one more
  /// for each combo-streak threshold reached. Scales naturally with
  /// difficulty since Hard's far-apart pair placement (see
  /// [Difficulty.rushPairDistanceRange]) makes a long combo harder to
  /// sustain in the first place - no separate per-tier thresholds needed.
  int _starsForDaily(int bestCombo, {required bool won}) {
    if (!won) return 0;
    var stars = 1;
    if (bestCombo >= 3) stars++;
    if (bestCombo >= 6) stars++;
    return stars;
  }

  /// Shows the leave-confirmation dialog and, if the player confirms, pops
  /// this screen. Returns whether the screen was actually left, so the
  /// [PopScope] below can report back on the pop attempt it intercepted.
  Future<bool> _confirmExit() async {
    final shouldLeave = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => _ConfirmDialog(
        title: 'Leave game?',
        message: "You'll lose your current progress.",
        confirmLabel: 'Leave',
        onCancel: () => Navigator.pop(dialogContext, false),
        onConfirm: () => Navigator.pop(dialogContext, true),
      ),
    );
    if (shouldLeave == true && mounted) {
      Navigator.pop(context);
      return true;
    }
    return false;
  }

  /// Pauses the Flame game loop - tile taps, tile animations, and the
  /// auto-row timer all only advance via `update()`, so this alone freezes
  /// the whole round - then blocks interaction behind a dialog until the
  /// player resumes.
  Future<void> _pause() async {
    _game.pauseEngine();
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => _PauseDialog(
        onResume: () => Navigator.pop(dialogContext),
      ),
    );
    _game.resumeEngine();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<GameState>(gameStateProvider, (previous, next) {
      if (next.phase == GamePhase.won) _goToResults(next, won: true);
      // Reached whenever the rising stack has nowhere left to go: either
      // the 5s auto-row timer or the stuck-board safety net in
      // SelectionManager tried to add a row past GridComponent.maxRows,
      // i.e. a tile would have hit the rectangle's top edge.
      if (next.phase == GamePhase.lost) _goToResults(next, won: false);
    });

    final screen = PopScope(
      // Always intercepted (system back gesture/button included) so
      // leaving mid-round always goes through the same confirmation as the
      // top bar's back button - see _confirmExit.
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        // The round's already over and results are on their way.
        if (_roundEnd != null) return;
        _confirmExit();
      },
      child: Scaffold(
        body: GraphPaperBackground(
          child: SafeArea(
            child: MaxWidthBox(
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                child: Column(
                  children: [
                    _TopBar(
                      pillLabel: widget.isDaily
                          ? 'Daily'
                          : '${widget.mode.pillLabel} · ${widget.difficulty.label}',
                      onBack: _confirmExit,
                      onHelp: _showHowToPlay,
                      onPause: _pause,
                    ),
                    const SizedBox(height: 16),
                    _ScoreRow(isDaily: widget.isDaily),
                    Expanded(
                      child: Padding(
                        // Symmetric on purpose: keeps the board equidistant
                        // from the score row above and the power bar below on
                        // every screen height, rather than one gap silently
                        // ending up bigger than the other.
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        child: Stack(
                          children: [
                            Positioned.fill(child: GameWidget(game: _game)),
                            Positioned.fill(
                              child: SumArcOverlay(
                                selectionManager: _game.selectionManager,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    PowerBar(
                      selectionManager: _game.selectionManager,
                      onAdWillShow: _game.pauseEngine,
                      onAdClosed: _game.resumeEngine,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final roundEnd = _roundEnd;
    if (roundEnd == null) return screen;
    return Stack(
      children: [
        screen,
        // Covers the whole screen (power bar included) so no stray tap
        // lands on a round that's already over.
        Positioned.fill(
          // Sits above the Scaffold, so it needs its own Material for text
          // styling - without one Flutter draws the yellow debug underline.
          child: Material(
            type: MaterialType.transparency,
            child: _RoundEndOverlay(
              roundEnd: roundEnd,
              // Cleared after the first tap so a double-tap can't push twice.
              onOk: () {
                final open = _openResults;
                _openResults = null;
                open?.call();
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.pillLabel,
    required this.onBack,
    required this.onHelp,
    required this.onPause,
  });

  final String pillLabel;
  final VoidCallback onBack;
  final VoidCallback onHelp;
  final VoidCallback onPause;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        _CircleIconButton(
          icon: Icons.chevron_left_rounded,
          onPressed: onBack,
        ),
        // Shrinks to fit instead of overflowing on narrow phones or with a
        // large system font size; unchanged whenever there's room.
        Flexible(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: AppColors.surfaceRaised,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  pillLabel,
                  style: AppTextStyles.mono(16,
                      weight: FontWeight.w600, color: AppColors.textMid),
                ),
              ),
            ),
          ),
        ),
        Row(
          children: [
            _CircleIconButton(
              icon: Icons.help_outline_rounded,
              onPressed: onHelp,
            ),
            const SizedBox(width: 8),
            _CircleIconButton(
              icon: Icons.pause_rounded,
              onPressed: onPause,
            ),
          ],
        ),
      ],
    );
  }
}

/// A solid amber badge behind an icon. Plain icons render directly on
/// [GraphPaperBackground], whose faint grid lines don't give `textHi` icons
/// enough contrast to read clearly - the circle gives both the back and
/// pause controls a solid backdrop instead.
class _CircleIconButton extends StatelessWidget {
  const _CircleIconButton({required this.icon, required this.onPressed});

  final IconData icon;
  final VoidCallback onPressed;

  static const _diameter = 40.0;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: Container(
          width: _diameter,
          height: _diameter,
          alignment: Alignment.center,
          decoration: const BoxDecoration(
            color: AppColors.amber,
            shape: BoxShape.circle,
          ),
          child: Icon(icon, color: AppColors.onAmber, size: 20),
        ),
      ),
    );
  }
}

class _ScoreRow extends ConsumerWidget {
  const _ScoreRow({required this.isDaily});

  /// Swaps the all-time "BEST" score readout for a live Rush countdown -
  /// the best score isn't very interesting mid-sprint, and the countdown
  /// is the one thing a Daily round has that Classic doesn't.
  final bool isDaily;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final score = ref.watch(gameStateProvider.select((s) => s.score));
    final combo = ref.watch(gameStateProvider.select((s) => s.combo));
    final bestScore = ref.watch(preferencesServiceProvider).bestScore;
    final rushSecondsRemaining =
        ref.watch(gameStateProvider.select((s) => s.rushSecondsRemaining));
    // No streak yet (start of round / just missed a pair) still reads as
    // "x1" rather than "x0" - it's the multiplier the *next* pair would
    // earn, not a count of pairs already cleared.
    final comboMultiplier = combo == 0 ? 1 : combo;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('$score', style: AppTextStyles.scoreDisplay),
            Text('SCORE', style: AppTextStyles.caption),
          ],
        ),
        // Daily never awards XP (see GameState.difficulty's doc), so its
        // level would just sit frozen here - hidden entirely rather than
        // inviting "why isn't this moving?" on that route. No separate
        // revision watch needed: XP changes land in the very same
        // GameStateNotifier write that bumps `score` above, so this already
        // rebuilds exactly when totalXp does.
        if (!isDaily)
          _LevelPill(
            level:
                calculateLevel(ref.watch(preferencesServiceProvider).totalXp),
          ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: AppColors.amber.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.bolt_rounded, size: 11, color: AppColors.amber),
              const SizedBox(width: 4),
              Text('x$comboMultiplier',
                  style: AppTextStyles.mono(11, color: AppColors.amber)),
            ],
          ),
        ),
        if (isDaily)
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(_formatCountdown(rushSecondsRemaining ?? 0),
                  style: AppTextStyles.mono(16, color: AppColors.coral)),
              Text('TIME', style: AppTextStyles.caption),
            ],
          )
        else
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('$bestScore',
                  style: AppTextStyles.mono(16, color: AppColors.textHi)),
              Text('BEST', style: AppTextStyles.caption),
            ],
          ),
      ],
    );
  }

  String _formatCountdown(int totalSeconds) {
    final clamped = totalSeconds < 0 ? 0 : totalSeconds;
    final minutes = clamped ~/ 60;
    final seconds = clamped % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }
}

/// Small "Lv. N" badge next to the score display - reactive to
/// [PlayerProgress] state only, no local state of its own. Classic only,
/// see [_ScoreRow]'s call site.
class _LevelPill extends StatelessWidget {
  const _LevelPill({required this.level});

  final int level;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: AppColors.surfaceRaised,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: AppColors.amber.withValues(alpha: 0.3)),
        ),
        child: Text(
          'Lv. $level',
          style: AppTextStyles.mono(11, color: AppColors.amber),
        ),
      ),
    );
  }
}

class _ConfirmDialog extends StatelessWidget {
  const _ConfirmDialog({
    required this.title,
    required this.message,
    required this.confirmLabel,
    required this.onCancel,
    required this.onConfirm,
  });

  final String title;
  final String message;
  final String confirmLabel;
  final VoidCallback onCancel;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    return DialogCard(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            textAlign: TextAlign.center,
            style: AppTextStyles.display(18, weight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: AppTextStyles.display(13,
                weight: FontWeight.w400, color: AppColors.textMid),
          ),
          const SizedBox(height: 24),
          Row(
            children: [
              Expanded(
                child: ElevatedButton(
                  onPressed: onCancel,
                  child: const Text('Cancel'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton(
                  // Amber, not a "destructive" red - the app has one accent
                  // color for every primary action (GradientButton, the
                  // back/pause badges, ...) and this dialog's primary
                  // action is no exception.
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.amber,
                    foregroundColor: AppColors.onAmber,
                    side: BorderSide.none,
                  ),
                  onPressed: onConfirm,
                  child: Text(confirmLabel),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PauseDialog extends StatelessWidget {
  const _PauseDialog({required this.onResume});

  final VoidCallback onResume;

  @override
  Widget build(BuildContext context) {
    return DialogCard(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.pause_circle_filled_rounded,
              color: AppColors.amber, size: 48),
          const SizedBox(height: 12),
          Text('Paused',
              style: AppTextStyles.display(20, weight: FontWeight.w700)),
          const SizedBox(height: 20),
          GradientButton(label: 'Resume', onPressed: onResume),
        ],
      ),
    );
  }
}

/// Why a round ended - picks [_RoundEndOverlay]'s wording and colour.
enum _RoundEnd {
  boardFull('Board Full!', 'No room left for another row', AppColors.coral,
      Icons.grid_on_rounded),
  timeUp("Time's Up!", 'The clock ran out', AppColors.coral,
      Icons.timer_off_rounded),
  cleared('Board Cleared!', 'Every tile matched', AppColors.teal,
      Icons.emoji_events_rounded);

  const _RoundEnd(this.title, this.subtitle, this.color, this.icon);

  final String title;
  final String subtitle;
  final Color color;
  final IconData icon;
}

/// A short "here's what happened" beat between the last move and the
/// results screen: the board dims, then a banner pops in naming why the
/// round ended. Blocks the board underneath; only its OK button (which
/// moves on to the results screen) is tappable.
class _RoundEndOverlay extends StatefulWidget {
  const _RoundEndOverlay({required this.roundEnd, required this.onOk});

  final _RoundEnd roundEnd;
  final VoidCallback onOk;

  @override
  State<_RoundEndOverlay> createState() => _RoundEndOverlayState();
}

class _RoundEndOverlayState extends State<_RoundEndOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..forward();

  // Scrim fades in first, so the final board state is still readable for a
  // beat, then the banner pops in over it.
  late final Animation<double> _scrim = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0, 0.45, curve: Curves.easeOut),
  );

  late final Animation<double> _banner = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0.3, 1, curve: Curves.elasticOut),
  );

  late final Animation<double> _bannerFade = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0.3, 0.55, curve: Curves.easeOut),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final end = widget.roundEnd;
    // An opaque ColoredBox swallows taps meant for the board below.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) => ColoredBox(
          color: AppColors.bgDeep.withValues(alpha: 0.7 * _scrim.value),
          child: Center(
            child: Opacity(
              opacity: _bannerFade.value,
              child: Transform.scale(scale: _banner.value, child: child),
            ),
          ),
        ),
        child: Container(
          constraints: const BoxConstraints(maxWidth: MaxWidthBox.dialog),
          margin: const EdgeInsets.symmetric(horizontal: 40),
          padding: const EdgeInsets.fromLTRB(28, 24, 28, 22),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: end.color, width: 2),
            boxShadow: [
              BoxShadow(
                color: end.color.withValues(alpha: 0.4),
                blurRadius: 28,
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(end.icon, size: 44, color: end.color),
              const SizedBox(height: 12),
              Text(
                end.title,
                style: AppTextStyles.display(26, color: AppColors.textHi),
              ),
              const SizedBox(height: 6),
              Text(
                end.subtitle,
                textAlign: TextAlign.center,
                style: AppTextStyles.display(
                  13,
                  weight: FontWeight.w500,
                  color: AppColors.textMid,
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: GradientButton(label: 'OK', onPressed: widget.onOk),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
