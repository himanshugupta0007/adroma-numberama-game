import 'package:in_app_review/in_app_review.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/app_config.dart';

/// Thin wrapper around the native "Rate Numberama" flow - Android's Play
/// In-App Review API, iOS/macOS's `SKStoreReviewController`. UI-independent,
/// same convention as `NotificationService`/`AudioService`, so both the
/// automatic prompt (see `PreferencesService.shouldShowRatePrompt`) and the
/// manual "Rate Numberama" settings row call straight into it.
class RateService {
  RateService._();

  static final RateService instance = RateService._();

  final InAppReview _review = InAppReview.instance;

  /// Requests the native in-app review flow if the platform reports it's
  /// available. Both platforms silently cap how often this can actually
  /// surface UI (Apple: at most 3 times per 365 days; Play: an opaque
  /// internal quota) - this only ever asks, it never guarantees a prompt
  /// actually appears.
  Future<void> requestReview() async {
    if (await _review.isAvailable()) {
      await _review.requestReview();
    }
  }

  /// Opens this OS's store listing ([AppConfig.storeListingUrl]) for the
  /// manual "Rate Pairoma" row. Unlike [requestReview] this isn't quota
  /// capped, so a deliberate tap always does something. Returns `false`
  /// when there's no listing for this OS yet or it couldn't be opened.
  Future<bool> openStoreListing() async {
    final url = AppConfig.storeListingUrl;
    if (url == null) return false;
    try {
      return await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      return false;
    }
  }
}
