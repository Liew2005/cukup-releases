import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'data/forced_cards.dart';
import 'data/providers.dart';
import 'data/wake.dart';
import 'data/widget_sync.dart';
import 'features/activity_page.dart';
import 'features/attention_page.dart';
import 'features/add_page.dart';
import 'features/quick_page.dart';
import 'features/friends_page.dart';
import 'features/bills_page.dart';
import 'features/categories_page.dart';
import 'features/accounts_page.dart';
import 'features/confirm_sheet.dart';
import 'features/detected_card.dart';
import 'features/home_page.dart';
import 'features/insights_page.dart';
import 'features/login_page.dart';
import 'features/month_review_page.dart';
import 'core/month_review.dart';
import 'core/time.dart';
import 'features/lock_gate.dart';
import 'features/recurring_page.dart';
import 'features/check_page.dart';
import 'features/fund_page.dart';
import 'features/reading_page.dart';
import 'features/review_page.dart';
import 'features/settings_page.dart';
import 'features/scan_page.dart';
import 'features/shell.dart';
import 'data/receipt_models.dart';
import 'features/txn_detail_page.dart';
import 'theme/theme.dart';

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = ValueNotifier<int>(0);
  ref.listen(authProvider, (_, _) => refresh.value++);
  ref.onDispose(refresh.dispose);

  return GoRouter(
    initialLocation: '/',
    refreshListenable: refresh,
    redirect: (context, state) {
      final auth = ref.read(authProvider);
      final here = state.matchedLocation;
      if (auth == AuthStatus.unknown) return here == '/splash' ? null : '/splash';
      if (auth == AuthStatus.signedOut) return here == '/login' ? null : '/login';
      if (auth == AuthStatus.expired) return here == '/splash' ? '/' : null; // keep logging; signing in is offered, not forced
      if (here == '/login' || here == '/splash') return '/';
      return null;
    },
    routes: [
      GoRoute(path: '/splash', builder: (_, _) => const Scaffold(body: Center(child: CircularProgressIndicator(color: Brand.forest)))),
      GoRoute(path: '/login', builder: (_, _) => const LoginPage()),
      GoRoute(path: '/settings', builder: (_, _) => const SettingsPage()),
      GoRoute(path: '/attention', builder: (_, _) => const AttentionPage()),
      GoRoute(path: '/recurring', builder: (_, _) => const RecurringPage()),
      GoRoute(path: '/add', builder: (_, _) => const AddPage()),
      GoRoute(path: '/quick', builder: (_, state) => QuickPage(accountId: int.tryParse(state.uri.queryParameters['account'] ?? ''))),
      GoRoute(path: '/categories', builder: (_, _) => const CategoriesPage()),
      GoRoute(path: '/accounts', builder: (_, _) => const AccountsPage()),
      GoRoute(path: '/accounts/:id', builder: (_, state) => AccountsPage(openId: state.pathParameters['id'])),
      GoRoute(
        path: '/confirm/:id',
        pageBuilder: (_, state) => CustomTransitionPage(
          key: state.pageKey,
          opaque: false,
          barrierColor: Colors.black54,
          transitionDuration: const Duration(milliseconds: 220),
          child: ConfirmPage(id: state.pathParameters['id']!, forced: state.uri.queryParameters['forced'] == '1'),
          transitionsBuilder: (_, a, _, child) => SlideTransition(position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)), child: child),
        ),
      ),
      GoRoute(path: '/month', builder: (_, _) => const MonthReviewPage()),
      GoRoute(path: '/month/:ym', builder: (_, state) => MonthReviewPage(month: state.pathParameters['ym'] == 'last' ? shiftMonth(todayKL().substring(0, 7), -1) : state.pathParameters['ym'])),
      GoRoute(path: '/check', builder: (_, _) => const CheckPage()),
      GoRoute(path: '/fund', builder: (_, _) => const FundPage()),
      GoRoute(path: '/reading', redirect: (_, state) => state.extra is String ? null : '/', builder: (_, state) => ReadingPage(path: state.extra as String)),
      GoRoute(path: '/detected', builder: (_, _) => const DetectedPage()),
      GoRoute(path: '/friends', builder: (_, _) => const FriendsPage()),
      GoRoute(path: '/friends/:id', builder: (_, state) => FriendDetailPage(id: state.pathParameters['id']!)),
      GoRoute(path: '/edit/:id', builder: (_, state) => AddPage(editId: state.pathParameters['id']!)),
      GoRoute(path: '/review', builder: (_, state) => ReviewPage(parsed: state.extra as ParsedReceipt?, detectionId: state.uri.queryParameters['det'], forced: state.uri.queryParameters['forced'] == '1')),
      GoRoute(path: '/split/:id', builder: (_, state) => ScanPage(detectionId: state.pathParameters['id']!, forced: state.uri.queryParameters['forced'] == '1')),
      GoRoute(path: ForcedCards.listPath, builder: (_, _) => const WaitingPage()),
      GoRoute(path: '/review/:id', builder: (_, state) => ReviewPage(editId: state.pathParameters['id']!)),
      GoRoute(path: '/txn/:id', builder: (_, state) => TxnDetailPage(id: state.pathParameters['id']!)),
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => AppShell(shell: shell),
        branches: [
          StatefulShellBranch(routes: [GoRoute(path: '/', builder: (_, _) => const HomePage())]),
          StatefulShellBranch(routes: [GoRoute(path: '/activity', builder: (_, _) => const ActivityPage())]),
          StatefulShellBranch(routes: [GoRoute(path: '/scan', builder: (_, _) => const ScanPage())]),
          StatefulShellBranch(routes: [GoRoute(path: '/insights', builder: (_, _) => const InsightsPage())]),
          StatefulShellBranch(routes: [GoRoute(path: '/bills', builder: (_, _) => const BillsPage())]),
        ],
      ),
    ],
  );
});

/// Rows of chips and cards can be dragged with a mouse, as with a finger.
class _MouseScroll extends MaterialScrollBehavior {
  const _MouseScroll();
  @override
  Set<PointerDeviceKind> get dragDevices => PointerDeviceKind.values.toSet();
}

/// On a wide window the app is one column in the middle. A phone is never that wide.
class _Column extends StatelessWidget {
  const _Column({required this.child});
  final Widget child;
  static const _width = 560.0;
  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    if (!kIsWeb || mq.size.width <= _width) return child;
    return ColoredBox(
      color: Brand.line,
      child: Center(child: SizedBox(width: _width, child: ClipRect(child: MediaQuery(data: mq.copyWith(size: Size(_width, mq.size.height)), child: child)))),
    );
  }
}

class CukupApp extends ConsumerWidget {
  const CukupApp({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The jobs that run behind every screen. They are held here, at the top, because a provider that nothing on a visible
    // screen is watching gets paused and stops noticing changes.
    final auth = ref.watch(authProvider);
    if (auth == AuthStatus.signedIn || auth == AuthStatus.expired) {
      ref.watch(notificationsProvider); // reminders
      ref.watch(capRuleProvider); // which categories stay out of the weekly cap
      ref.watch(widgetSyncProvider); // the home-screen widget
      ref.watch(wakeProvider); // coming back to the app, and midnight
    }
    return MaterialApp.router(title: 'Cukup', debugShowCheckedModeBanner: false, theme: buildTheme(), routerConfig: ref.watch(routerProvider), scrollBehavior: kIsWeb ? const _MouseScroll() : null, builder: (context, child) => _Column(child: LockGate(child: child ?? const SizedBox.shrink())));
  }
}



