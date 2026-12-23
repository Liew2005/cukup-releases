import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/accounts.dart';
import '../core/format.dart';
import '../core/pay_types.dart';
import '../data/providers.dart';
import '../theme/theme.dart';

const _soft = Color(0xFFEFEAE0);

/// One account as a card: full size on the Accounts screen, small on Home, and as the preview on the edit form
/// (which has a bank in place of an amount).
class AccountCard extends StatelessWidget {
  const AccountCard({super.key, required this.name, required this.color, this.type = '', this.last4, this.amount, this.caption = '', this.share, this.small = false});

  AccountCard.of(AccountTotal t, {Key? key, required bool month, bool small = false})
      : this(
          key: key,
          name: t.account == null ? 'Deleted accounts' : shownName(t.account!.name, t.account!.last4),
          color: Color(t.account == null ? deletedColor : accountColors[colorKeyOf(t.account!)]!),
          type: t.account == null ? '' : (payTypeLabels[t.account!.type] ?? t.account!.type),
          last4: t.account?.last4,
          amount: rm(t.cents),
          caption: small ? (month ? 'this month' : 'all time') : t.shareText(month),
          share: t.share,
          small: small,
        );

  final String name;
  final Color color;
  final String type;
  final String? last4;
  final String? amount;
  final String caption;
  final double? share; // 0 to 1, drawn as the bar along the bottom
  final bool small;

  @override
  Widget build(BuildContext context) {
    final digits = (last4 ?? '').isEmpty ? '' : '\u2022\u2022 $last4';
    final soft = TextStyle(fontSize: small ? 12 : 13, height: 1.35, fontWeight: FontWeight.w600, color: _soft);
    // A card has a fixed shape, so very large text is held back a little inside it.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.25,
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(small ? 16 : 20)),
        child: Stack(children: [
          if (share != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SizedBox(
                height: small ? 6 : 8,
                child: ColoredBox(
                  color: Colors.black26,
                  child: FractionallySizedBox(alignment: Alignment.centerLeft, widthFactor: share!.clamp(0, 1).toDouble(), child: const ColoredBox(color: Brand.amber)),
                ),
              ),
            ),
          Padding(
            padding: small ? const EdgeInsets.fromLTRB(16, 13, 16, 14) : const EdgeInsets.fromLTRB(20, 18, 20, 22),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: Text(name, maxLines: small ? 1 : 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: small ? 14 : 16, height: 1.3, fontWeight: FontWeight.w800, color: Brand.card))),
                if (!small && type.isNotEmpty) Padding(padding: const EdgeInsets.only(left: 12, top: 1), child: Text(type, style: soft.copyWith(fontSize: 12))),
              ]),
              const Spacer(),
              if (amount != null)
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(amount!, style: TextStyle(fontSize: small ? 21 : 32, height: 1.25, letterSpacing: small ? -0.5 : -1, fontWeight: FontWeight.w800, color: Brand.card)),
                ),
              Row(children: [
                Expanded(child: Text(caption, maxLines: 1, overflow: TextOverflow.ellipsis, style: soft)),
                if (!small && digits.isNotEmpty) Text(digits, semanticsLabel: 'ending $last4', style: soft.copyWith(letterSpacing: 1)),
              ]),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// The empty card at the end of the row.
class AddAccountCard extends StatelessWidget {
  const AddAccountCard({super.key, required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: _Dashes(),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(20),
          child: const Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Icon(Icons.add_rounded, size: 30, color: Brand.forest),
            SizedBox(height: 6),
            Text('Add an account', textAlign: TextAlign.center, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Brand.forest)),
          ]),
        ),
      );
}

class _Dashes extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final edge = Path()..addRRect(RRect.fromRectAndRadius((Offset.zero & size).deflate(1), const Radius.circular(20)));
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = const Color(0xFFA9A48F);
    for (final m in edge.computeMetrics()) {
      for (var at = 0.0; at < m.length; at += 13) {
        canvas.drawPath(m.extractPath(at, at + 7), pen);
      }
    }
  }

  @override
  bool shouldRepaint(_Dashes old) => false;
}

/// Home: a small sliding row of the accounts and what each came to this month.
class AccountsRow extends ConsumerWidget {
  const AccountsRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final totals = ref.watch(accountTotalsProvider(true));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        const Flexible(child: Text('Accounts', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
        TextButton(onPressed: () => context.push('/accounts'), child: const Text('See all', style: TextStyle(color: Brand.forest, fontWeight: FontWeight.w600))),
      ]),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none, // cards run to the edge of the screen
        child: Row(children: [
          for (final (i, t) in totals.indexed)
            Padding(
              padding: EdgeInsets.only(left: i == 0 ? 0 : 12),
              child: Semantics(
                button: true,
                child: GestureDetector(
                  onTap: () => context.push('/accounts/${t.account?.id ?? 'deleted'}'),
                  child: SizedBox(width: 196, height: 120, child: AccountCard.of(t, month: true, small: true)),
                ),
              ),
            ),
        ]),
      ),
    ]);
  }
}
