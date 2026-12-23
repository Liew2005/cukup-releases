import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/accounts.dart';
import '../core/format.dart';
import '../core/pay_types.dart';
import '../data/db.dart';
import '../data/providers.dart';
import '../theme/theme.dart';
import 'account_card.dart';
import 'payment_picker.dart';
import 'widgets.dart';

/// Your accounts as cards to slide through, each with what you spent and the entries behind it. Hold a card to move,
/// edit or delete it.
class AccountsPage extends ConsumerStatefulWidget {
  const AccountsPage({super.key, this.openId});
  final String? openId; // an account's id, or 'deleted'

  @override
  ConsumerState<AccountsPage> createState() => _AccountsPageState();
}

class _AccountsPageState extends ConsumerState<AccountsPage> {
  bool _month = true;
  late int _index;
  late final PageController _pages;

  @override
  void initState() {
    super.initState();
    final at = widget.openId == null ? 0 : ref.read(accountTotalsProvider(true)).indexWhere((t) => '${t.account?.id ?? 'deleted'}' == widget.openId);
    _index = at < 0 ? 0 : at;
    _pages = PageController(initialPage: _index, viewportFraction: 0.86);
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _go(int i) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _pages.jumpToPage(i);
    } else {
      _pages.animateToPage(i, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
    }
  }

  Future<void> _hold(PayMethod a, List<PayMethod> accounts) async {
    if (a.id < 0) return needsFirstSync(context);
    final i = accounts.indexWhere((x) => x.id == a.id);
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Brand.paper,
      builder: (s) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(padding: const EdgeInsets.fromLTRB(20, 18, 20, 6), child: Text(a.name, textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
          if (i > 0) ListTile(leading: const Icon(Icons.arrow_back), title: const Text('Move left'), onTap: () => Navigator.pop(s, 'left')),
          if (i < accounts.length - 1) ListTile(leading: const Icon(Icons.arrow_forward), title: const Text('Move right'), onTap: () => Navigator.pop(s, 'right')),
          ListTile(leading: const Icon(Icons.edit_outlined), title: const Text('Edit account'), onTap: () => Navigator.pop(s, 'edit')),
          if (accounts.length > 1) ListTile(leading: const Icon(Icons.delete_outline, color: Brand.danger), title: const Text('Delete account', style: TextStyle(color: Brand.danger)), onTap: () => Navigator.pop(s, 'delete')),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'edit') {
      await editPaymentMethod(context, ref, method: a);
    } else if (action == 'delete') {
      await deletePaymentMethod(context, ref, a);
    } else {
      final to = i + (action == 'left' ? -1 : 1);
      final order = [...accounts]..removeAt(i);
      order.insert(to, a);
      final moved = await runMethodChange(context, ref, (api) async {
        for (final (n, x) in order.indexed) {
          if (x.sortOrder != n + 1) await api.putPaymentMethod(x.id, {'sort_order': n + 1});
        }
      });
      if (moved && mounted && _pages.hasClients) _go(to);
    }
  }

  @override
  Widget build(BuildContext context) {
    final accounts = ref.watch(accountsProvider);
    final totals = ref.watch(accountTotalsProvider(_month));
    final i = _index.clamp(0, totals.length); // totals.length is the Add card
    final now = i < totals.length ? totals[i] : null;
    final sum = totals.isEmpty ? 0 : totals.first.sumCents;

    Widget period(String label, bool month) {
      final on = _month == month;
      return Semantics(
        button: true,
        selected: on,
        child: InkWell(
          onTap: () => setState(() => _month = month),
          borderRadius: BorderRadius.circular(999),
          child: Container(
            constraints: const BoxConstraints(minHeight: 40),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.center,
            decoration: BoxDecoration(color: on ? Brand.card : Colors.transparent, borderRadius: BorderRadius.circular(999)),
            child: Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
          ),
        ),
      );
    }

    final header = [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Spent from all accounts', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Brand.muted)),
          const SizedBox(height: 4),
          FittedBox(fit: BoxFit.scaleDown, child: Text(rm(sum), style: const TextStyle(fontSize: 44, height: 1.1, letterSpacing: -1.6, fontWeight: FontWeight.w800, color: Brand.forest))),
        ]),
      ),
      SizedBox(
        height: 188,
        child: Padding(
          padding: const EdgeInsets.only(left: 20),
          child: PageView.builder(
            controller: _pages,
            padEnds: false,
            clipBehavior: Clip.none,
            itemCount: totals.length + 1,
            onPageChanged: (n) => setState(() => _index = n),
            itemBuilder: (context, n) => Padding(
              padding: const EdgeInsets.only(right: 14),
              child: n == totals.length
                  ? AddAccountCard(onTap: () => editPaymentMethod(context, ref))
                  : GestureDetector(
                      onLongPress: totals[n].account == null ? null : () => _hold(totals[n].account!, accounts),
                      child: AccountCard.of(totals[n], month: _month),
                    ),
            ),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 6, 8, 0),
        child: Row(children: [
          Expanded(child: Text(now == null ? 'New account' : 'Account ${i + 1} of ${totals.length}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Brand.muted))),
          IconButton(icon: const Icon(Icons.chevron_left_rounded), tooltip: 'Previous account', onPressed: i == 0 ? null : () => _go(i - 1)),
          IconButton(icon: const Icon(Icons.chevron_right_rounded), tooltip: 'Next account', onPressed: now == null ? null : () => _go(i + 1)),
        ]),
      ),
      if (now?.account != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          child: Row(children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => editPaymentMethod(context, ref, method: now!.account),
                style: OutlinedButton.styleFrom(foregroundColor: Brand.forest, side: const BorderSide(color: Brand.forest, width: 1.5), minimumSize: const Size.fromHeight(50), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)), textStyle: const TextStyle(fontFamily: 'PlusJakartaSans', fontWeight: FontWeight.w800, fontSize: 15)),
                child: const Text('Edit account', textAlign: TextAlign.center),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(child: FilledButton(onPressed: () => context.push('/quick?account=${now!.account!.id}'), style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)), child: const Text('Add spending', textAlign: TextAlign.center))),
          ]),
        ),
      if (now != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(now.account == null ? 'Paid with deleted accounts' : 'Paid with ${shownName(now.account!.name, now.account!.last4)}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            if (now.account == null && now.txns.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('${{for (final t in now.txns) paidWith(t.paymentType, t.paymentMethod)}.join(', ')}. Add an account with the same name to bring its entries back.', style: const TextStyle(fontSize: 13, height: 1.4, color: Brand.muted)),
              ),
            if (now.txns.isEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_month ? 'Nothing paid with it this month.' : 'Nothing paid with it yet.', style: const TextStyle(color: Brand.muted))),
          ]),
        ),
    ];

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(icon: const Icon(Icons.arrow_back), tooltip: 'Back', onPressed: () => context.pop()),
        actions: [
          Center(
            child: Container(
              height: 46,
              margin: const EdgeInsets.only(right: 16),
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(color: const Color(0xFFE9E2D1), borderRadius: BorderRadius.circular(999)),
              child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.2, child: Row(mainAxisSize: MainAxisSize.min, children: [period('This month', true), period('All time', false)])),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: CustomScrollView(slivers: [
          SliverList.list(children: header),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
            sliver: SliverList.builder(itemCount: now?.txns.length ?? 0, itemBuilder: (_, n) => TxnTile(txn: now!.txns[n])),
          ),
        ]),
      ),
    );
  }
}
