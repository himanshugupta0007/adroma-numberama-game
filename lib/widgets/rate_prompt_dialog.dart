import 'package:flutter/material.dart';

import '../services/rate_service.dart';
import '../state/preferences_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_text_styles.dart';
import 'dialog_card.dart';
import 'gradient_button.dart';

/// Shows the "Enjoying Pairoma?" prompt - shared by the home screen's
/// app-open trigger ([PreferencesService.shouldShowRatePrompt]) and the
/// results screen's end-of-round trigger
/// ([PreferencesService.shouldShowRoundEndRatePrompt]). Records today as the
/// last-shown day up front (not after the dialog resolves), so the two
/// triggers share one cooldown and a quick re-launch can't re-trigger it.
/// "Not Now" just dismisses; "Rate Now" requests the native review flow and
/// permanently retires every automatic prompt via
/// [PreferencesService.setHasRated].
Future<void> showRatePrompt(
  BuildContext context,
  PreferencesService prefs,
) async {
  await prefs.setLastRatePromptDate(DateTime.now());
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => _RatePromptDialog(
      onRate: () async {
        Navigator.pop(dialogContext);
        await RateService.instance.requestReview();
        await prefs.setHasRated();
      },
      onNotNow: () => Navigator.pop(dialogContext),
    ),
  );
}

class _RatePromptDialog extends StatelessWidget {
  const _RatePromptDialog({required this.onRate, required this.onNotNow});

  final VoidCallback onRate;
  final VoidCallback onNotNow;

  @override
  Widget build(BuildContext context) {
    return DialogCard(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Icon(Icons.star_rounded, color: AppColors.amber, size: 44),
          const SizedBox(height: 12),
          Text(
            'Enjoying Pairoma?',
            textAlign: TextAlign.center,
            style: AppTextStyles.display(18, weight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Text(
            "A quick rating helps a lot and takes only a few seconds.",
            textAlign: TextAlign.center,
            style: AppTextStyles.display(13,
                weight: FontWeight.w400, color: AppColors.textMid),
          ),
          const SizedBox(height: 24),
          GradientButton(label: 'Rate Now', onPressed: onRate),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: onNotNow,
              child: const Text('Not Now'),
            ),
          ),
        ],
      ),
    );
  }
}
