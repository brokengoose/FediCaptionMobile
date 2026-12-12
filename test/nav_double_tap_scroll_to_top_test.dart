// Copyright (c) 2026 brokengoose <brokengoose@users.noreply.github.com>
// SPDX-License-Identifier: MIT

import 'package:fedicaption_mobile/core/theme/app_theme.dart';
import 'package:fedicaption_mobile/models/mastodon_models.dart';
import 'package:fedicaption_mobile/state/app_controller.dart';
import 'package:fedicaption_mobile/ui/screens/home_shell.dart';
import 'package:fedicaption_mobile/ui/screens/notifications_screen.dart';
import 'package:fedicaption_mobile/ui/screens/timeline_screen.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

MastodonAccount _account(String id) => MastodonAccount(
  id: 'acc_$id',
  username: 'user$id',
  acct: 'user$id@example.social',
  displayName: 'User $id',
  avatar: '',
);

MastodonStatus _status(String id, String text) => MastodonStatus(
  id: id,
  createdAt: DateTime.utc(2026, 12, 12, 10),
  account: _account(id),
  contentHtml: '<p>$text</p>',
);

MastodonNotification _notification(String id) => MastodonNotification(
  id: id,
  type: 'mention',
  createdAt: DateTime.utc(2026, 12, 12, 10),
  account: _account(id),
  status: _status('st_$id', 'Notification post number $id'),
);

void _seedAllPrimaryFeeds(AppController app) {
  for (final type in [
    TimelineType.home,
    TimelineType.local,
    TimelineType.federated,
  ]) {
    app.timelineCache.putTimeline(type, [
      for (var i = 1; i <= 25; i++)
        _status('${type.name}_$i', '${type.shortLabel} post number $i'),
    ], hasMore: false);
  }
  app.timelineCache.putNotifications([
    for (var i = 1; i <= 25; i++) _notification('$i'),
  ], hasMore: false);
}

void main() {
  group('Double-tap / double-click navigation scroll-to-top', () {
    testWidgets(
      'mobile NavigationBar: single tap does not scroll; double-tap on Home, Local, Federated, and Alerts scrolls to top',
      (tester) async {
        final app = AppController();
        addTearDown(app.dispose);
        _seedAllPrimaryFeeds(app);

        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(430, 800);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: HomeShell(app: app),
          ),
        );
        await tester.pumpAndSettle();

        Future<void> verifyTab({
          required String label,
          required Type screenType,
          required String topItemText,
          bool checkSingleTapIgnored = false,
        }) async {
          final navButton = find.descendant(
            of: find.byType(NavigationBar),
            matching: find.text(label),
          );
          expect(navButton, findsOneWidget);

          // Switch to the tab first (if not already selected) and let the
          // double-tap window expire before scrolling down.
          await tester.tap(navButton);
          await tester.pump(const Duration(milliseconds: 600));
          await tester.pumpAndSettle();

          final feedScrollableFinder = find
              .descendant(
                of: find.byType(screenType),
                matching: find.byType(Scrollable),
              )
              .first;
          final scrollable = tester.state<ScrollableState>(
            feedScrollableFinder,
          );
          scrollable.position.jumpTo(700);
          await tester.pumpAndSettle();
          expect(scrollable.position.pixels, greaterThan(500));

          if (checkSingleTapIgnored) {
            await tester.tap(navButton);
            await tester.pump(const Duration(milliseconds: 600));
            await tester.pumpAndSettle();
            expect(scrollable.position.pixels, greaterThan(500));
          }

          // Double-tap within the timeout -> scrolls smoothly back to top.
          await tester.tap(navButton);
          await tester.pump(const Duration(milliseconds: 120));
          await tester.tap(navButton);
          await tester.pumpAndSettle();

          expect(scrollable.position.pixels, closeTo(0.0, 0.5));
          expect(find.textContaining(topItemText), findsWidgets);
        }

        await verifyTab(
          label: 'Home',
          screenType: TimelineScreen,
          topItemText: 'Home post number 1',
          checkSingleTapIgnored: true,
        );
        await verifyTab(
          label: 'Local',
          screenType: TimelineScreen,
          topItemText: 'Local post number 1',
        );
        await verifyTab(
          label: 'Federated',
          screenType: TimelineScreen,
          topItemText: 'Federated post number 1',
        );
        await verifyTab(
          label: 'Alerts',
          screenType: NotificationsScreen,
          topItemText: 'Notification post number 1',
        );
      },
    );

    testWidgets(
      'desktop NavigationRail: double-click on Home, Local, Federated, and Alerts scrolls to top',
      (tester) async {
        final app = AppController();
        addTearDown(app.dispose);
        _seedAllPrimaryFeeds(app);

        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1200, 800);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: HomeShell(app: app),
          ),
        );
        await tester.pumpAndSettle();

        Future<void> mouseClick(Finder target) async {
          final center = tester.getCenter(target);
          final gesture = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await gesture.down(center);
          await gesture.up();
        }

        for (final entry in [
          ('Home', TimelineScreen, 'Home post number 1'),
          ('Local', TimelineScreen, 'Local post number 1'),
          ('Federated', TimelineScreen, 'Federated post number 1'),
          ('Alerts', NotificationsScreen, 'Notification post number 1'),
        ]) {
          final (label, screenType, topItemText) = entry;
          final railButton = find.descendant(
            of: find.byType(NavigationRail),
            matching: find.text(label),
          );
          expect(railButton, findsOneWidget);

          await mouseClick(railButton);
          await tester.pump(const Duration(milliseconds: 600));
          await tester.pumpAndSettle();

          final feedScrollableFinder = find
              .descendant(
                of: find.byType(screenType),
                matching: find.byType(Scrollable),
              )
              .first;
          final scrollable = tester.state<ScrollableState>(
            feedScrollableFinder,
          );
          scrollable.position.jumpTo(700);
          await tester.pumpAndSettle();
          expect(scrollable.position.pixels, greaterThan(500));

          // Double-click with mouse within timeout -> scrolls back to top.
          await mouseClick(railButton);
          await tester.pump(const Duration(milliseconds: 120));
          await mouseClick(railButton);
          await tester.pumpAndSettle();

          expect(scrollable.position.pixels, closeTo(0.0, 0.5));
          expect(find.textContaining(topItemText), findsWidgets);
        }
      },
    );
  });
}
