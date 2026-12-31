import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/format.dart';
import '../core/guards.dart';
import '../core/pay_notif.dart';
import '../core/time.dart';
import '../data/db.dart';
import '../data/detected.dart';
import '../data/providers.dart';
import '../data/receipt_photos.dart' show hasPhotoHere;
import '../theme/theme.dart';

/// same: it is the payment that is already logged, so nothing new is saved.
enum DupAnswer { save, cancel, addPhoto, same }

/// [entry] is the look-alike that was asked about. [waiting] is a noticed payment you said is this one: hand it to
/// [DetectedController.combine] once the entry is saved.
class DupResult {
  const DupResult(this.answer, {this.entry, this.waiting});
  final DupAnswer answer;
  final Txn? entry;
  final Detected? waiting;
}

/// Asks before saving something that looks like a payment you already have.
///
/// - [detectedAt]: set when a noticed payment is being saved (when it was made). One you logged yourself within two hours
///   counts too, whatever the shop is called; with [offerSame] it can be answered with "Same payment".
/// - [photoTotal]: set for a scanned receipt (what it comes to). It can also be answered by putting the photo on the entry
///   that is there, and the only payment of that amount within a day is noticed under any name.
/// - [paidCents]: the whole bill when [amountCents] is only your share.
/// - [forBill]: a bill is being marked paid. "Same payment" then means the bill takes the place of the entry that is there.
Future<DupResult> askDuplicate(BuildContext context, WidgetRef ref,
    {required String merchant, required int amountCents, required String date, String? reference, String direction = 'spend', int? photoTotal, int? paidCents, int? detectedAt, bool offerSame = true, bool forBill = false}) async {
  final recent = await ref.read(dbProvider).watchTxns(limit: 300).first;
  final paid = paidCents ?? amountCents;
  final strict = findDuplicate(recent, merchant: merchant, amountCents: amountCents, date: date, reference: reference, direction: direction);
  var dup = strict;
  if (direction == 'spend') {
    final at = detectedAt == null ? DateTime.now() : DateTime.fromMillisecondsSinceEpoch(detectedAt);
    dup ??= findSameNow(recent, cents: paid, at: at, date: date, detected: detectedAt != null);
  }
  var canAdd = false;
  if (photoTotal != null) {
    final loose = dup ?? findSamePayment(recent, totalCents: photoTotal, date: date);
    canAdd = loose != null && !await hasPhotoHere(loose.id);
    if (canAdd) dup = loose; // one that has its receipt already is only worth asking about when it is a real look-alike
  }
  if (!context.mounted) return const DupResult(DupAnswer.cancel);

  final found = dup;
  if (found != null) {
    final canSame = forBill || (detectedAt != null && offerSame && !isDetectedEntry(found));
    final what = '${rm(found.amountCents)} at ${found.merchant} on ${shortDate(found.spentAt)}';
    final answer = await showDialog<DupAnswer>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(strict == null ? 'Is this the same payment?' : 'Already logged?'),
        content: Text(canAdd
            ? 'You have $what. If this is its receipt, you can add the photo to it.'
            : forBill
                ? 'You have $what. If this is that payment, the bill takes its place, so it is counted once.'
                : canSame
                ? 'You logged $what yourself. If this is that payment, keep yours and nothing is added.'
                : 'You have $what. This looks like the same one.'),
        actionsOverflowButtonSpacing: 4,
        actions: [
          TextButton(onPressed: () => Navigator.of(c).pop(DupAnswer.cancel), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.of(c).pop(DupAnswer.save), child: Text(canAdd ? 'Save as a new entry' : canSame ? 'Different, save both' : 'Save anyway', style: const TextStyle(color: Brand.forest, fontWeight: FontWeight.w800))),
          if (canAdd) TextButton(onPressed: () => Navigator.of(c).pop(DupAnswer.addPhoto), child: const Text('Add photo to that entry', style: TextStyle(color: Brand.forest, fontWeight: FontWeight.w800))),
          if (canSame) TextButton(onPressed: () => Navigator.of(c).pop(DupAnswer.same), child: const Text('Same payment', style: TextStyle(color: Brand.forest, fontWeight: FontWeight.w800))),
        ],
      ),
    );
    if (answer != DupAnswer.save) return DupResult(answer ?? DupAnswer.cancel, entry: found);
    if (!context.mounted) return const DupResult(DupAnswer.cancel);
  }

  // Logging by hand what Cukup has noticed as well: without this it would still be asked about, and saved a second time.
  if (detectedAt != null || direction != 'spend') return DupResult(DupAnswer.save, entry: found);
  final d = findWaiting(ref.read(detectedProvider), cents: paid, at: DateTime.now(), date: date);
  if (d == null) return DupResult(DupAnswer.save, entry: found);
  final same = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Is this the same payment?'),
      content: Text('Cukup noticed ${rm(d.cents)} at ${d.merchant} (${d.app}, ${d.time}), and it is still waiting to be saved. If it is this one, it is taken off the list.'),
      actionsOverflowButtonSpacing: 4,
      actions: [
        TextButton(onPressed: () => Navigator.of(c).pop(), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.of(c).pop(false), child: const Text('Different, keep both', style: TextStyle(color: Brand.forest, fontWeight: FontWeight.w800))),
        TextButton(onPressed: () => Navigator.of(c).pop(true), child: const Text('Same payment', style: TextStyle(color: Brand.forest, fontWeight: FontWeight.w800))),
      ],
    ),
  );
  if (same == null) return const DupResult(DupAnswer.cancel);
  return DupResult(DupAnswer.save, entry: found, waiting: same ? d : null);
}
