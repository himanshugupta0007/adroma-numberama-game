import 'package:flutter/foundation.dart';

/// App-wide feature switches that aren't tied to a single player's device,
/// unlike [PreferencesService] settings - these are compiled into the build
/// itself and apply to every install.
class AppConfig {
  const AppConfig._();

  /// Master switch for AdMob. On for Android only - iOS has no real ad units
  /// yet, so it keeps shipping ad-free until those are set up. The "Remove
  /// Ads" purchase has its own switch on top of this,
  /// `FeatureFlags.iapEnabled`.
  ///
  /// When `false`: [AdService] and [PurchaseService] are never initialized,
  /// every ad call site short-circuits to its free/granted outcome (see
  /// [PreferencesService.removeAdsPurchased]), and the "Purchases & Ads"
  /// section is hidden from Settings.
  static bool get adsEnabled =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Google Play listing - what the "Rate Pairoma" settings row opens on
  /// Android. Package ID is still `com.adroma.numberama` (pre-rename, kept
  /// so the published listing stays the same app).
  static const playStoreUrl =
      'https://play.google.com/store/apps/details?id=com.adroma.numberama';

  /// [playStoreUrl] tagged with a Play install referrer, so installs from a
  /// shared link show up per [source] in Play Console's acquisition reports
  /// (utm_source=pairoma_app, utm_medium=share, utm_campaign=[source]).
  /// Always the Play link, whatever OS the sharer is on - the recipient's
  /// OS is unknown, and Android is the only live store until iOS launches.
  static String sharePlayStoreUrl(String source) {
    final referrer = Uri(queryParameters: {
      'utm_source': 'pairoma_app',
      'utm_medium': 'share',
      'utm_campaign': source,
    }).query;
    return '$playStoreUrl&referrer=${Uri.encodeComponent(referrer)}';
  }

  /// App Store listing - placeholder until the iOS launch. Fill in the real
  /// URL (`https://apps.apple.com/app/id<APP_STORE_ID>?action=write-review`)
  /// once App Store Connect assigns an ID; while it's empty, iOS shows a
  /// "coming soon" message instead of opening a store page.
  static const appStoreUrl = '';

  /// The store listing for the OS this build is running on, or `null` when
  /// there isn't one yet (iOS before launch, web, desktop).
  static String? get storeListingUrl {
    if (kIsWeb) return null;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return playStoreUrl;
      case TargetPlatform.iOS:
        return appStoreUrl.isEmpty ? null : appStoreUrl;
      default:
        return null;
    }
  }
}
