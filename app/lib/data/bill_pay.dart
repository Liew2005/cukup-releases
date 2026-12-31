import 'package:drift/drift.dart' show Value;
import 'package:uuid/uuid.dart';

import '../core/bills.dart';
import '../core/recurring.dart' show shiftMonth;
import '../core/time.dart';
import 'db.dart';

/// What the Bills screen does to the data. Each is one database transaction, so a bill and its entry never part ways.

Future<BillBook> loadBillBook(AppDatabase db) async => BillBook(
      txns: await db.allTxns(),
      bills: await db.getBills(),
      accounts: await db.getPaymentMethods(),
      kv: {for (final p in billPrefixes) ...await db.kvPrefix(p)},
      today: todayKL(),
    );

/// Marks [bill] paid and writes the spending entry for it, or changes both when it was paid already. [countCents]: the part
/// of it that is new spending (a statement's purchases counted when they were bought); all of it when left out.
/// False when there are no categories yet to file it under: the phone has never synced.
Future<bool> payBill(AppDatabase db, Bill bill, {required String date, required PayMethod from, int? countCents}) => db.transaction(() async {
      final cats = (await db.getCategories()).where((c) => c.kind == 'spend');
      final cat = cats.where((c) => c.name == 'Bills').firstOrNull ?? cats.where((c) => c.name == 'Other').firstOrNull ?? cats.firstOrNull;
      if (cat == null) return false;
      await db.saveBill(bill.copyWith(paidAt: Value(date)).toCompanion(false));
      final id = billEntryId(bill.id);
      final old = await db.getTxn(id);
      final live = old != null && old.deletedAt == null;
      final now = nowIso();
      await db.saveTxn(
        TxnsCompanion.insert(
          id: id,
          spentAt: date,
          merchant: bill.name,
          amountCents: countCents ?? bill.amountCents,
          receiptTotalCents: Value(bill.amountCents), // all that was paid, which is what a notification reports
          categoryId: live ? old.categoryId : cat.id,
          paymentType: from.type,
          paymentMethod: Value(from.name),
          createdAt: live ? old.createdAt : now,
          updatedAt: now,
          deletedAt: const Value(null),
          countsTowardCap: const Value(false),
          source: const Value('recurring'), // the server knows no source of its own for bills; the id tells them apart
        ),
        const [],
      );
      return true;
    });

/// Back to unpaid. The entry goes with it; one ticked before 2.6.0 has none.
Future<void> unpayBill(AppDatabase db, Bill bill) => db.transaction(() async {
      final entry = await db.getTxn(billEntryId(bill.id));
      if (entry != null && entry.deletedAt == null) await db.softDelete(entry.id);
      await db.saveBill(bill.copyWith(paidAt: const Value(null)).toCompanion(false));
    });

Future<String> saveBillType(AppDatabase db, String name, {String? id}) async {
  final type = BillType(id ?? const Uuid().v4(), name);
  await db.setKv('$billTypePrefix${type.id}', type.encode());
  return type.id;
}

/// The bill stops coming back each round. What was entered and paid stays.
Future<void> deleteBillType(AppDatabase db, String id) => db.setKv('$billTypePrefix$id', deletedBillValue);

/// Puts a purchase on instalments: [purchase], or something not logged in Cukup. [paid]: how many payments were made before;
/// they are left out, except the latest when [latest] says when and from which account it was paid.
Future<String> savePlan(AppDatabase db, {Txn? purchase, required String name, required PayMethod account, required StatementDates dates, required int totalCents, required int count, required String firstMonth, int paid = 0, ({String date, PayMethod from})? latest}) =>
    db.transaction(() async {
      final plan = purchase?.id ?? const Uuid().v4();
      await db.setKv('$planPrefix$plan', '{"a":${account.id}}');
      final back = latest == null ? 0 : 1;
      final rows = planRows(plan: plan, name: name, account: account, dates: dates, totalCents: totalCents, count: count, paid: paid - back, firstMonth: shiftMonth(firstMonth, -back));
      for (final row in rows) {
        await db.saveBill(row.toCompanion(false));
      }
      if (latest != null && !await payBill(db, rows.first, date: latest.date, from: latest.from)) throw StateError('no categories yet');
      if (purchase != null && purchase.countsTowardCap) await _setCap(db, purchase, false);
      return plan;
    });

/// Removes the payments still to come. With none paid, the purchase counts itself again.
Future<void> deletePlan(AppDatabase db, String plan) => db.transaction(() async {
      final book = await loadBillBook(db);
      var paid = false;
      for (final row in book.rowsOfPlan(plan).toList()) {
        if (book.paidOn(row) != null) {
          paid = true;
        } else {
          await db.deleteBill(row.id);
        }
      }
      if (paid) return;
      await db.setKv('$planPrefix$plan', deletedBillValue);
      final purchase = await db.getTxn(plan);
      if (purchase == null || purchase.deletedAt != null || purchase.paymentType == 'spaylater') return;
      final cat = (await db.getCategories()).where((c) => c.id == purchase.categoryId).firstOrNull;
      if (cat?.capDefault ?? true) await _setCap(db, purchase, true);
    });

Future<void> _setCap(AppDatabase db, Txn t, bool counts) async =>
    db.saveTxn(t.copyWith(countsTowardCap: counts, updatedAt: nowIso()).toCompanion(false), await db.getItemsCompanions(t.id));

/// Sets an account's statement day and due day. The first statement is the one open now; later changes keep it, and move
/// the instalments along to the new due dates.
Future<StatementDates> saveStatementDates(AppDatabase db, int account, {required int day, required int due}) => db.transaction(() async {
      final book = await loadBillBook(db);
      final before = book.datesOf(account);
      final bare = StatementDates(day: day, due: due);
      final next = StatementDates(day: day, due: due, from: before?.from ?? bare.closeMonthOf(todayKL()));
      if (before?.encode() == next.encode()) return next;
      for (final row in before == null ? const <Bill>[] : book.rowsOn(account).toList()) {
        await db.saveBill(row.copyWith(dueDate: next.dueDate(before!.closeMonthOfDue(row.dueDate))).toCompanion(false));
      }
      await db.setKv('$statementPrefix$account', next.encode());
      return next;
    });

/// The account is gone, or no longer has statements. Its instalments stay as bills of their own, the paid ones as paid.
Future<void> clearStatementDates(AppDatabase db, int account) => db.transaction(() async {
      final book = await loadBillBook(db);
      if (book.datesOf(account) == null) return;
      for (final row in book.rowsOn(account).toList()) {
        final paid = book.paidOn(row);
        if (paid != null) await db.saveBill(row.copyWith(paidAt: Value(paid)).toCompanion(false));
      }
      for (final plan in book.plansOn(account).toList()) {
        await db.setKv('$planPrefix$plan', deletedBillValue); // the server can give a new account the same number
      }
      await db.setKv('$statementPrefix$account', deletedBillValue);
    });
