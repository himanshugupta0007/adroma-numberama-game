import 'package:flutter_test/flutter_test.dart';
import 'package:numberama/config/app_config.dart';

void main() {
  test('share link is the Play listing tagged with an install referrer', () {
    final uri = Uri.parse(AppConfig.sharePlayStoreUrl('daily_score'));
    expect(uri.host, 'play.google.com');
    expect(uri.queryParameters['id'], 'com.adroma.numberama');
    expect(Uri.splitQueryString(uri.queryParameters['referrer']!), {
      'utm_source': 'pairoma_app',
      'utm_medium': 'share',
      'utm_campaign': 'daily_score',
    });
  });
}
