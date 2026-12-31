import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart' show ImageSource;
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/bills.dart';
import '../core/format.dart';
import '../core/pay_types.dart';
import '../core/time.dart';
import '../data/camera.dart';
import '../data/db.dart';
import '../data/ledger.dart';
import '../data/location.dart' show mapsLink;
import '../data/receipt_photos.dart';
import '../data/providers.dart';
import '../theme/theme.dart';
import 'bill_forms.dart' show showPlanForm;

const _sourceLabels = {'scan': 'Scanned receipt', 'manual': 'Added by hand', 'quick': 'Quick add', 'import': 'Shared screenshot', 'recurring': 'Recurring entry'};

String _when(String iso) {
  final d = DateTime.tryParse(iso);
  return d == null ? iso : DateFormat('d MMM y, HH:mm').format(d.toLocal());
}

/// The receipt photo kept with an entry (downloaded from your server the first time on another phone).
final _photoProvider = FutureProvider.autoDispose.family<File?, String>((ref, id) => photoFor(ref.read(apiProvider), id));

class TxnDetailPage extends ConsumerWidget {
  const TxnDetailPage({super.key, required this.id});
  final String id;

  Future<void> _delete(BuildContext context, WidgetRef ref, Txn t) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Delete this entry?'),
        content: Text('${t.merchant} · ${rm(t.amountCents)}'),
        actions: [
          TextButton(onPressed: () => c.pop(false), child: const Text('Cancel')),
          TextButton(onPressed: () => c.pop(true), child: const Text('Delete', style: TextStyle(color: Brand.danger, fontWeight: FontWeight.w800))),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final db = ref.read(dbProvider);
    final messenger = ScaffoldMessenger.of(context);
    final ledger = ref.read(ledgerProvider.notifier);
    final snap = await ledger.removeForTxn(t.id); // what friends owe for this receipt goes with it
    await db.softDelete(t.id);
    ref.read(syncProvider.notifier).run();
    if (context.mounted) context.pop();
    messenger
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text('Deleted ${t.merchant}'),
        persist: false, // Flutter keeps one with a button open until it is tapped
        action: SnackBarAction(
            label: 'Undo',
            textColor: Brand.amber,
            onPressed: () async {
              if (snap != null) await ledger.restoreSnapshot(snap);
              await undoDelete(db, t.id);
              ref.read(syncProvider.notifier).run();
            }),
      ));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(txnProvider(id)).asData?.value;
    final items = ref.watch(itemsProvider(id)).asData?.value ?? const <TxnItem>[];
    final cats = ref.watch(categoriesProvider).asData?.value ?? const <Cat>[];
    final ledger = ref.watch(ledgerProvider);
    final shared = ledger.splits.containsKey(id) || ledger.debts.any((d) => d.txnId == id); // split with friends, items or not

    if (t == null || t.deletedAt != null) {
      return Scaffold(appBar: AppBar(), body: const Center(child: Text('This entry is gone.', style: TextStyle(color: Brand.muted))));
    }

    final income = t.direction == 'income';
    final later = t.paymentType == 'spaylater';
    final bill = isBillEntry(t.id);
    final planned = ref.watch(plannedProvider).contains(t.id);
    final account = income || bill || planned ? null : ref.watch(accountsProvider).where((a) => hasStatements(a.type) && a.name.toLowerCase() == paidWith(t.paymentType, t.paymentMethod).toLowerCase()).firstOrNull;
    final catName = cats.where((c) => c.id == t.categoryId).map((c) => c.name).firstOrNull ?? '—';
    final split = t.receiptTotalCents != null && t.receiptTotalCents != t.amountCents;
    final capNote = income ? 'No, income never counts' : bill ? 'No, bills never count' : planned ? 'No, it is on instalments' : later ? 'No, it is paid back through Bills' : t.countsTowardCap ? 'Yes' : 'No';

    Widget row(String label, String value) => Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: Brand.line))),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 118, child: Text(label, style: const TextStyle(fontSize: 14, color: Brand.muted))),
            Expanded(child: Text(value, textAlign: TextAlign.right, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600))),
          ]),
        );

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(icon: const Icon(Icons.arrow_back), tooltip: 'Back', onPressed: () => context.pop()),
        actions: [
          IconButton(icon: const Icon(Icons.edit_outlined), tooltip: 'Edit', onPressed: () => bill ? context.go('/bills') : context.push(items.isNotEmpty || shared ? '/review/$id' : '/edit/$id')),
          IconButton(icon: const Icon(Icons.delete_outline), tooltip: 'Delete', onPressed: () => _delete(context, ref, t)),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
          children: [
            Text(t.merchant, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -0.5)),
            const SizedBox(height: 6),
            Text(rm(t.amountCents, plus: income), style: TextStyle(fontSize: 44, fontWeight: FontWeight.w800, letterSpacing: -1.8, height: 1.05, color: income ? Brand.forest : Brand.ink)),
            if (split) Padding(padding: const EdgeInsets.only(top: 4), child: Text(bill ? 'New spending in a ${rm(t.receiptTotalCents!)} payment. The rest counted when you bought it.' : 'Your share of a ${rm(t.receiptTotalCents!)} receipt', style: const TextStyle(fontSize: 14, color: Brand.muted))),
            const SizedBox(height: 20),
            row('Date', shortDate(t.spentAt)),
            row(income ? 'Type' : 'Category', income ? 'Income · $catName' : catName),
            if (!income) row('Paid with', paidWith(t.paymentType, t.paymentMethod)),
            row('Counts toward cap', capNote),
            row('Added', bill ? 'Bill payment' : t.id.startsWith('det-') ? 'Detected payment' : _sourceLabels[t.source] ?? t.source),
            if ((t.note ?? '').trim().isNotEmpty) row('Description', t.note!),
            if (t.reference != null) row('Reference', t.reference!),
            if (t.lat != null && t.lng != null)
              Container(
                padding: const EdgeInsets.only(top: 12, bottom: 4),
                decoration: const BoxDecoration(border: Border(top: BorderSide(color: Brand.line))),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const SizedBox(width: 118, child: Text('Where you were', style: TextStyle(fontSize: 14, color: Brand.muted))),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Text(t.place ?? '${t.lat!.toStringAsFixed(5)}, ${t.lng!.toStringAsFixed(5)}', textAlign: TextAlign.right, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                      TextButton.icon(
                        onPressed: () => launchUrl(mapsLink(t.lat!, t.lng!), mode: LaunchMode.externalApplication),
                        icon: const Icon(Icons.map_outlined, size: 18),
                        label: const Text('Open in Maps'),
                        style: TextButton.styleFrom(foregroundColor: Brand.forest, padding: const EdgeInsets.symmetric(horizontal: 4), minimumSize: const Size(48, 40)),
                      ),
                    ]),
                  ),
                ]),
              ),
            if (planned) const Padding(padding: EdgeInsets.only(top: 12), child: Text('On instalments. Its payments are in Bills, and count as you pay them.', style: TextStyle(fontSize: 14, color: Brand.muted))),
            if (account != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: OutlinedButton.icon(
                  onPressed: () => showPlanForm(context, purchase: t, account: account),
                  icon: const Icon(Icons.event_repeat, size: 20),
                  label: const Text('Pay in instalments'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46), foregroundColor: Brand.forest, side: const BorderSide(color: Brand.line)),
                ),
              ),
            if (items.isNotEmpty) ...[
              const SizedBox(height: 26),
              const Text('Items on the receipt', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              for (final i in items)
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: const BoxDecoration(border: Border(top: BorderSide(color: Brand.line))),
                  child: Row(children: [
                    Icon(i.included ? Icons.check_circle : Icons.circle_outlined, size: 20, color: i.included ? Brand.forest : Brand.muted),
                    const SizedBox(width: 10),
                    Expanded(child: Text(i.name, style: TextStyle(fontSize: 15, color: i.included ? Brand.ink : Brand.muted, decoration: i.included ? null : TextDecoration.lineThrough))),
                    Text(rm(i.priceCents), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: i.included ? Brand.ink : Brand.muted)),
                  ]),
                ),
              if (t.taxCents > 0) row('Tax', rm(t.taxCents)),
              if (t.receiptTotalCents != null) row('Receipt total', rm(t.receiptTotalCents!)),
            ],
            if (!income) kIsWeb ? _WebPhoto(txnId: t.id) : _ReceiptPhoto(txnId: t.id),
            const SizedBox(height: 22),
            Text('Created ${_when(t.createdAt)}${t.updatedAt != t.createdAt ? ' · Edited ${_when(t.updatedAt)}' : ''}', style: const TextStyle(fontSize: 12, color: Brand.muted)),
          ],
        ),
      ),
    );
  }
}

final _webPhotoProvider = FutureProvider.autoDispose.family<Uint8List?, String>((ref, id) async {
  final bytes = await ref.read(apiProvider).receipt(id);
  return bytes == null ? null : Uint8List.fromList(bytes);
}, retry: (_, _) => null);

/// On the website the photo is only shown: it is taken, shrunk and kept on the phone.
class _WebPhoto extends ConsumerWidget {
  const _WebPhoto({required this.txnId});
  final String txnId;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bytes = ref.watch(_webPhotoProvider(txnId)).asData?.value;
    if (bytes == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 26),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Receipt photo', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        const SizedBox(height: 10),
        ClipRRect(borderRadius: BorderRadius.circular(14), child: Image.memory(bytes, semanticLabel: 'Receipt photo', width: double.infinity, fit: BoxFit.fitWidth)),
      ]),
    );
  }
}

/// The entry's receipt photo, or a button to add one. Entirely up to you: an entry is complete without it.
class _ReceiptPhoto extends ConsumerStatefulWidget {
  const _ReceiptPhoto({required this.txnId});
  final String txnId;
  @override
  ConsumerState<_ReceiptPhoto> createState() => _ReceiptPhotoState();
}

class _ReceiptPhotoState extends ConsumerState<_ReceiptPhoto> {
  bool _busy = false;
  String get txnId => widget.txnId;

  Future<void> _add() async {
    if (_busy) return;
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: Brand.paper,
      builder: (s) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(height: 8),
          ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('Take a photo'), onTap: () => Navigator.pop(s, ImageSource.camera)),
          ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('Choose from gallery'), onTap: () => Navigator.pop(s, ImageSource.gallery)),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (source == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final db = ref.read(dbProvider);
    final sync = ref.read(syncProvider.notifier);
    setState(() => _busy = true);
    final photo = await rememberCamera(db, 'photo:$txnId', () => ref.read(pickPhotoProvider)(source));
    final kept = photo.path != null && await keepPhoto(db, photo.path!, txnId);
    if (kept) sync.run();
    if (photo.failed || (photo.path != null && !kept)) {
      messenger
        ..clearSnackBars()
        ..showSnackBar(const SnackBar(content: Text('Could not keep that photo. Try again.')));
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (kept) ref.invalidate(_photoProvider(txnId));
  }

  Future<void> _remove() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Remove the photo?'),
        content: const Text('The entry stays. Only the receipt photo is removed, here and on your server.'),
        actions: [
          TextButton(onPressed: () => c.pop(false), child: const Text('Cancel')),
          TextButton(onPressed: () => c.pop(true), child: const Text('Remove', style: TextStyle(color: Brand.danger, fontWeight: FontWeight.w800))),
        ],
      ),
    );
    if (ok != true) return;
    await removePhoto(ref.read(dbProvider), txnId);
    ref.invalidate(_photoProvider(txnId));
    ref.read(syncProvider.notifier).run();
  }

  void _open(BuildContext context, File f) => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, title: const Text('Receipt')),
          body: InteractiveViewer(minScale: 1, maxScale: 6, child: Center(child: Image.file(f))),
        ),
      ));

  @override
  Widget build(BuildContext context) {
    final photo = ref.watch(_photoProvider(txnId));
    final f = photo.asData?.value;
    if (f == null) {
      return Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _busy || photo.isLoading ? null : _add, // still looking on your server for one
            icon: const Icon(Icons.add_a_photo_outlined, size: 20),
            label: Text(_busy ? 'Adding the photo...' : 'Add receipt photo (optional)'),
            style: TextButton.styleFrom(foregroundColor: Brand.forest, padding: const EdgeInsets.symmetric(horizontal: 4), minimumSize: const Size(48, 48)),
          ),
        ),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 26),
      const Text('Receipt photo', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
      const SizedBox(height: 10),
      Semantics(
        button: true,
        label: 'Open the receipt photo',
        child: GestureDetector(
          onTap: () => _open(context, f),
          child: ClipRRect(borderRadius: BorderRadius.circular(14), child: Image.file(f, height: 220, width: double.infinity, fit: BoxFit.cover, alignment: Alignment.topCenter)),
        ),
      ),
      Row(children: [
        TextButton.icon(onPressed: () => _open(context, f), icon: const Icon(Icons.zoom_in, size: 18), label: const Text('View'), style: TextButton.styleFrom(foregroundColor: Brand.forest)),
        const Spacer(),
        TextButton(onPressed: _remove, child: const Text('Remove photo', style: TextStyle(color: Brand.danger))),
      ]),
    ]);
  }
}