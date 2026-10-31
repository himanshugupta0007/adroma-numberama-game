import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/app_config.dart';
import '../config/feature_flags.dart';
import '../services/ad_service.dart';
import '../services/notification_service.dart';
import '../services/purchase_service.dart';
import '../services/rate_service.dart';
import '../state/difficulty.dart';
import '../state/preferences_service.dart';
import '../state/settings_state.dart';
import '../theme/app_colors.dart';
import '../theme/app_text_styles.dart';
import '../widgets/dialog_card.dart';
import '../widgets/graph_paper_background.dart';
import '../widgets/message_dialog.dart';
import '../widgets/max_width_box.dart';
import '../widgets/settings_row.dart';
import 'home/bottom_nav_bar.dart';
import 'onboarding/onboarding_screen.dart';

/// The full Settings screen, reached from the home screen's bottom nav.
/// Every toggle here mirrors straight to [PreferencesService] via
/// [settingsStateProvider] - see that file for why the Streak Reminder
/// toggle is the one exception driven from this screen instead.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  static const _supportEmail = 'adromagames@gmail.com';

  static const _privacyPolicyUrl =
      'https://www.adromagames.com/privacy-policy/';

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _isSharingApp = false;
  bool _isRestoring = false;
  StreamSubscription<void>? _purchaseErrorSub;

  /// Null until [PackageInfo.fromPlatform] resolves - the footer just shows
  /// nothing for that one frame rather than a hardcoded placeholder version.
  String? _appVersion;

  @override
  void initState() {
    super.initState();
    _loadAppVersion();
    if (AppConfig.adsEnabled && FeatureFlags.iapEnabled) {
      final purchases = PurchaseService.instance;
      purchases.removeAdsProduct.addListener(_onProductLoaded);
      purchases.loadProduct();
      _purchaseErrorSub = purchases.purchaseErrors.listen((_) {
        if (!mounted) return;
        showMessageDialog(
          context,
          "Purchase couldn't be completed. Please try again.",
          isError: true,
        );
      });
    }
  }

  @override
  void dispose() {
    if (AppConfig.adsEnabled && FeatureFlags.iapEnabled) {
      PurchaseService.instance.removeAdsProduct
          .removeListener(_onProductLoaded);
    }
    _purchaseErrorSub?.cancel();
    super.dispose();
  }

  void _onProductLoaded() {
    if (mounted) setState(() {});
  }

  Future<void> _loadAppVersion() async {
    final info = await PackageInfo.fromPlatform();
    if (mounted) setState(() => _appVersion = 'v${info.version}');
  }

  Future<void> _shareApp() async {
    if (_isSharingApp) return;
    setState(() => _isSharingApp = true);
    try {
      const text = 'I love playing Pairoma, a number-matching puzzle '
          "game - you should give it a try!";
      await SharePlus.instance.share(ShareParams(text: text));
    } catch (_) {
      if (mounted) {
        await showMessageDialog(context, 'Could not share Pairoma.',
            isError: true);
      }
    } finally {
      if (mounted) setState(() => _isSharingApp = false);
    }
  }

  Future<void> _handleReminderToggle(
    BuildContext context,
    WidgetRef ref,
    bool value,
  ) async {
    final settingsNotifier = ref.read(settingsStateProvider.notifier);
    final notifications = ref.read(notificationServiceProvider);

    if (value) {
      final granted = await notifications.requestPermission();
      if (!granted) {
        if (!context.mounted) return;
        await showMessageDialog(
          context,
          "Notifications are off for Pairoma at the system level - "
          'enable them in system settings to get streak reminders.',
          isError: true,
        );
        // Leave the toggle off - state was never flipped to true.
        return;
      }
      final prefs = ref.read(preferencesServiceProvider);
      final now = DateTime.now();
      final remaining = prefs.timeUntilNextDailyCycle(now);
      await notifications.scheduleDailyReadyReminder(
        now.add(remaining > Duration.zero ? remaining : dailyCycleDuration),
      );
      settingsNotifier.setDailyReminderEnabled(true);
    } else {
      await notifications.cancelStreakReminder();
      settingsNotifier.setDailyReminderEnabled(false);
    }
  }

  Future<void> _buyRemoveAds(BuildContext context) async {
    await PurchaseService.instance.buyRemoveAds();
  }

  Future<void> _restorePurchases(BuildContext context) async {
    if (_isRestoring) return;
    setState(() => _isRestoring = true);
    final result = await PurchaseService.instance.restorePurchases();
    if (!mounted) return;
    setState(() => _isRestoring = false);
    if (!context.mounted) return;
    await showMessageDialog(
      context,
      switch (result) {
        RestoreResult.restored => 'Purchase restored.',
        RestoreResult.notFound => 'No previous purchase found.',
        RestoreResult.unavailable =>
          "Couldn't reach the store. Check your connection and try again.",
      },
      isError: result == RestoreResult.unavailable,
    );
  }

  Future<void> _confirmResetProgress(
      BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => const _ResetProgressDialog(),
    );
    if (confirmed != true) return;

    await ref.read(preferencesServiceProvider).clearAll();
    await ref.read(notificationServiceProvider).cancelStreakReminder();
    ref.read(settingsStateProvider.notifier).resetToDefaults();

    if (!context.mounted) return;
    await showMessageDialog(context, 'Progress reset.');
  }

  /// Manual counterpart to the home screen's automatic prompt (see
  /// [PreferencesService.shouldShowRatePrompt]). Opens the store listing
  /// for the current OS rather than the native review sheet - Play/Apple
  /// silently drop that sheet once their quota is spent, which made this
  /// row look dead. Marks it rated so the automatic prompt doesn't also nag.
  Future<void> _rateApp(BuildContext context, WidgetRef ref) async {
    if (AppConfig.storeListingUrl == null) {
      await showMessageDialog(
          context, 'Rating Pairoma is coming soon on this device.');
      return;
    }
    final launched = await RateService.instance.openStoreListing();
    if (launched) {
      await ref.read(preferencesServiceProvider).setHasRated();
    } else if (context.mounted) {
      await showMessageDialog(context, "Couldn't open the store.",
          isError: true);
    }
  }

  Future<void> _sendFeedback(BuildContext context) async {
    final uri = Uri(
      scheme: 'mailto',
      path: SettingsScreen._supportEmail,
      queryParameters: {'subject': 'Pairoma feedback'},
    );
    final launched = await launchUrl(uri);
    if (!launched && context.mounted) {
      await showMessageDialog(context, "Couldn't open a mail app.",
          isError: true);
    }
  }

  Future<void> _openPrivacyPolicy(BuildContext context) async {
    final launched = await launchUrl(
      Uri.parse(SettingsScreen._privacyPolicyUrl),
      mode: LaunchMode.externalApplication,
    );
    if (!launched && context.mounted) {
      await showMessageDialog(context, "Couldn't open the link.",
          isError: true);
    }
  }

  void _replayTutorial(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const OnboardingScreen(isReplay: true),
      ),
    );
  }

  Widget _switch(bool value, ValueChanged<bool> onChanged) {
    return Switch(
      value: value,
      onChanged: onChanged,
      activeTrackColor: AppColors.amber,
    );
  }

  Widget _chevron() =>
      const Icon(Icons.chevron_right_rounded, color: AppColors.textLow);

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsStateProvider);
    final settingsNotifier = ref.read(settingsStateProvider.notifier);
    // "Remove Ads" can flip to purchased from PurchaseService's own async
    // stream callback, outside any state this screen owns directly - see
    // preferencesRevisionProvider's doc for why this needs an explicit
    // watch rather than following from settingsStateProvider.
    ref.watch(preferencesRevisionProvider);
    final removeAdsPurchased =
        ref.read(preferencesServiceProvider).removeAdsPurchased;
    final removeAdsProduct = PurchaseService.instance.removeAdsProduct.value;

    return Scaffold(
      body: GraphPaperBackground(
        child: SafeArea(
          child: MaxWidthBox(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 4, 16, 4),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.chevron_left_rounded,
                            color: AppColors.textHi),
                      ),
                      Text('Settings', style: AppTextStyles.heading),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SettingsSectionHeader('Sound & Feedback'),
                        SettingsSectionCard(
                          rows: [
                            SettingsRow(
                              label: 'Sound Effects',
                              trailing: _switch(
                                settings.soundEnabled,
                                settingsNotifier.setSoundEnabled,
                              ),
                            ),
                            SettingsRow(
                              label: 'Haptic Feedback',
                              trailing: _switch(
                                settings.hapticsEnabled,
                                settingsNotifier.setHapticsEnabled,
                              ),
                            ),
                            SettingsRow(
                              label: 'Reduce Motion',
                              subtitle: 'Simplifies animations',
                              trailing: _switch(
                                settings.reduceMotionEnabled,
                                settingsNotifier.setReduceMotionEnabled,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 24),
                        const SettingsSectionHeader('Notifications'),
                        SettingsSectionCard(
                          rows: [
                            SettingsRow(
                              label: 'Streak Reminder',
                              subtitle:
                                  'Get notified before your streak resets',
                              trailing: _switch(
                                settings.dailyReminderEnabled,
                                (value) =>
                                    _handleReminderToggle(context, ref, value),
                              ),
                            ),
                          ],
                        ),
                        if (AppConfig.adsEnabled) ...[
                          const SizedBox(height: 24),
                          const SettingsSectionHeader(FeatureFlags.iapEnabled
                              ? 'Purchases & Ads'
                              : 'Ads'),
                          SettingsSectionCard(
                            rows: [
                              if (FeatureFlags.iapEnabled) ...[
                                SettingsRow(
                                  label: 'Remove Ads',
                                  enabled: !removeAdsPurchased &&
                                      removeAdsProduct != null,
                                  trailing: removeAdsPurchased
                                      ? const _OwnedTag()
                                      : Text(
                                          removeAdsProduct?.price ?? '···',
                                          style: AppTextStyles.display(
                                            13,
                                            weight: FontWeight.w600,
                                            color: AppColors.textHi,
                                          ),
                                        ),
                                  onTap: removeAdsPurchased
                                      ? null
                                      : () => _buyRemoveAds(context),
                                ),
                                SettingsRow(
                                  label: 'Restore Purchases',
                                  trailing: _isRestoring
                                      ? const SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(
                                              strokeWidth: 2),
                                        )
                                      : _chevron(),
                                  onTap: _isRestoring
                                      ? null
                                      : () => _restorePurchases(context),
                                ),
                              ],
                              SettingsRow(
                                label: 'Manage Ad Preferences',
                                trailing: _chevron(),
                                // A no-op for players outside the EEA/UK, whose
                                // region never required a consent form in the
                                // first place - see AdService.
                                // showPrivacyOptionsForm. Left visible
                                // unconditionally rather than only for players
                                // it applies to, since a GDPR consent form
                                // itself only reaches EEA/UK players.
                                onTap: () =>
                                    AdService.instance.showPrivacyOptionsForm(),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 24),
                        const SettingsSectionHeader('Data'),
                        SettingsSectionCard(
                          rows: [
                            SettingsRow(
                              label: 'Reset Progress',
                              labelColor: AppColors.coral,
                              trailing: Icon(Icons.chevron_right_rounded,
                                  color:
                                      AppColors.coral.withValues(alpha: 0.7)),
                              onTap: () => _confirmResetProgress(context, ref),
                            ),
                          ],
                        ),
                        const SizedBox(height: 24),
                        const SettingsSectionHeader('Share'),
                        const SizedBox(height: 12),
                        SettingsSectionCard(
                          rows: [
                            SettingsRow(
                              label: 'Share Pairoma',
                              subtitle: 'Invite friends to play',
                              trailing: _isSharingApp
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2),
                                    )
                                  : _chevron(),
                              onTap: _isSharingApp ? null : _shareApp,
                            ),
                          ],
                        ),
                        const SizedBox(height: 24),
                        const SettingsSectionHeader('About'),
                        SettingsSectionCard(
                          rows: [
                            SettingsRow(
                              label: 'Replay Tutorial',
                              trailing: _chevron(),
                              onTap: () => _replayTutorial(context),
                            ),
                            SettingsRow(
                              label: 'Rate Pairoma',
                              trailing: _chevron(),
                              onTap: () => _rateApp(context, ref),
                            ),
                            SettingsRow(
                              label: 'Send Feedback',
                              trailing: _chevron(),
                              onTap: () => _sendFeedback(context),
                            ),
                            // TODO(cross-promo): "More Games" row hidden until
                            // there's a games-list screen (and other games) to
                            // point it at - see doc/remaining-work.md.
                            SettingsRow(
                              label: 'Privacy Policy',
                              trailing: _chevron(),
                              onTap: () => _openPrivacyPolicy(context),
                            ),
                          ],
                        ),
                        const SizedBox(height: 28),
                        Center(
                          child: Text(
                            _appVersion == null
                                ? 'Adhroma Games'
                                : 'Adhroma Games · $_appVersion',
                            style: AppTextStyles.mono(
                              10.5,
                              weight: FontWeight.w500,
                              color: AppColors.textLow,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20),
                  child: BottomNavBar(activeTab: HomeTab.settings),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _OwnedTag extends StatelessWidget {
  const _OwnedTag();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppColors.teal.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        'Owned',
        style: AppTextStyles.mono(9,
            weight: FontWeight.w600, color: AppColors.teal),
      ),
    );
  }
}

/// Dark-themed confirm/cancel dialog for the destructive "Reset Progress"
/// action - [DialogCard] rather than a default [AlertDialog] so it actually
/// picks up [AppColors] instead of Material's light dialog chrome.
class _ResetProgressDialog extends StatelessWidget {
  const _ResetProgressDialog();

  @override
  Widget build(BuildContext context) {
    return DialogCard(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Reset all progress?',
            textAlign: TextAlign.center,
            style: AppTextStyles.display(18, weight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          Text(
            "This clears your streak, scores, and saved settings. This "
            "can't be undone.",
            textAlign: TextAlign.center,
            style: AppTextStyles.display(
              13,
              weight: FontWeight.w400,
              color: AppColors.textMid,
            ),
          ),
          const SizedBox(height: 24),
          Row(
            children: [
              Expanded(
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Cancel'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.coral,
                    foregroundColor: AppColors.textHi,
                    side: BorderSide.none,
                  ),
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Reset'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
