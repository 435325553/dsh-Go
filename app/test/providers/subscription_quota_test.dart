import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/models_state.dart';
import 'package:dsh_app/state/subscriptions_state.dart';
import 'package:dsh_app/ui/providers/subscription_page.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../shell/golden_harness.dart' show goldenApp, loadGoldenFonts;
import 'support.dart';

void main() {
  Future<int Function()> open(
    WidgetTester tester,
    Subscription subscription, {
    bool signedIn = true,
    String? key,
  }) async {
    await tester.runAsync(loadGoldenFonts);
    var requests = 0;
    await tester.pumpWidget(
      goldenApp(
        home: SubscriptionPage(subscription: subscription),
        brightness: Brightness.light,
        overrides: [
          ...providerOverrides(
            FakeProviderBackend(
              profiles: [ProviderProfile(route: subscription.wire, apiKeyEnv: key)],
            ),
            subscriptions: FakeSubscriptionBackend(
              statuses: [SubscriptionStatus(subscription: subscription, signedIn: signedIn)],
            ),
          ),
          modelCatalogProvider.overrideWith(
            (ref) async => const ModelCatalog(defaultSelection: null, routableProviders: [], groups: [], failures: []),
          ),
          subscriptionUsageProvider(subscription).overrideWith((ref) async {
            requests++;
            return SubscriptionUsage(
              status: SubscriptionUsageStatus.ok,
              windows: [
                SubscriptionUsageWindow(
                  id: 'five_hour',
                  usedPercent: requests == 1 ? 22 : 30,
                  resetAt: DateTime(2027, 2, 1, 13, 15),
                ),
              ],
            );
          }),
        ],
      ),
    );
    await settle(tester);
    return () => requests;
  }

  for (final sub in [Subscription.chatgpt, Subscription.claude]) {
    testWidgets('${sub.name} shows the active quota and can refresh without opening chat', (tester) async {
      final requests = await open(tester, sub);
      expect(requests(), 1);
      expect(find.text(appL10n.activityQuotaFiveHour), findsOneWidget);
      expect(find.text(appL10n.activityQuotaUsed('22%')), findsOneWidget);
      expect(find.textContaining('2027'), findsOneWidget);
      await tester.tap(find.text(appL10n.activityQuotaRefresh));
      await settle(tester);
      expect(requests(), 2);
      expect(find.text(appL10n.activityQuotaUsed('30%')), findsOneWidget);
    });
  }

  testWidgets('a signed-out account does not request quota', (tester) async {
    final requests = await open(tester, Subscription.chatgpt, signedIn: false);
    expect(requests(), 0);
    expect(find.text(appL10n.activityQuotaRefresh), findsNothing);
  });

  testWidgets('a matching key-based route does not request subscription quota', (tester) async {
    final requests = await open(tester, Subscription.claude, key: 'MY_GATEWAY_KEY');
    expect(requests(), 0);
    expect(find.text(appL10n.activityQuotaRefresh), findsNothing);
  });
}
