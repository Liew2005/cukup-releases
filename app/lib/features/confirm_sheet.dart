import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/format.dart';
import '../core/pay_notif.dart';
import '../data/db.dart';
import '../data/detected.dart';
import '../data/forced_cards.dart';
import '../data/providers.dart';
import '../theme/theme.dart';

import 'cap_switch.dart';
import 'category_picker.dart';
import 'payment_picker.dart';
import 'chips.dart';
import 'dup_dialog.dart';
import 'once.dart';

const _cardTypes = {'credit_card': 'Credit card', 'debit': 'Debit'};

String shortWhen(Detected d) => '${d.date.substring(8, 10)}/${d.date.substring(5, 7)} ${d.time}';

/// Home: payments Cukup noticed, waiting for a yes or no. Shows nothing when there are none.
/// Tap a row to check the details first; Save keeps the guess shown under it. Past five, "Show all" opens the full list.
class DetectedCard extends ConsumerWidget {
  const DetectedCard({super.key});

  static const _shown = 5;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pending = ref.watch(detectedProvider);
    if (pending.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 8, 6),
        decoration: BoxDecoration(color: Brand.card, borderRadius: BorderRadius.circular(16), border: Border.all(color: Brand.amber, width: 1.5)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(pending.length == 1 ? 'Did you pay this?' : 'Did you pay these?', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
          const Text('Not saved yet. Nothing is recorded until you tap Save.', style: TextStyle(fontSize: 12, color: Brand.muted)),
          for (final d in pending.take(_shown)) _DetectedRow(d),
          if (pending.length > _shown)
            TextButton(
              onPressed: () => _showAll(context),
              style: TextButton.styleFrom(foregroundColor: Brand.forest, minimumSize: const Size(48, 48), padding: const EdgeInsets.only(right: 8)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text('Show all ${pending.length}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
                const SizedBox(width: 2),
                const Icon(Icons.chevron_right, size: 20),
              ]),
            ),
        ]),
      ),
    );
  }

  void _showAll(BuildContext context) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Colors.transparent,
        builder: (_) => const _AllDetectedSheet(),
      );
}

/// Every payment waiting for a Save or Delete, over a dimmed Home. Rows leave as they are answered; it closes when none are left.
class _AllDetectedSheet extends ConsumerWidget {
  const _AllDetectedSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(detectedProvider, (_, next) {
      if (next.isEmpty && Navigator.of(context).canPop()) Navigator.of(context).pop();
    });
    final pending = ref.watch(detectedProvider);
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      minChildSize: 0.4,
      maxChildSize: 1,
      builder: (context, scroll) => Container(
        decoration: const BoxDecoration(color: Brand.card, borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
        child: CustomScrollView(controller: scroll, slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 12, 6),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: Brand.line, borderRadius: BorderRadius.circular(2)))),
                const SizedBox(height: 14),
                Row(children: [
                  Expanded(child: Text('Did you pay these? (${pending.length})', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
                  IconButton(icon: const Icon(Icons.close), tooltip: 'Close', onPressed: () => Navigator.of(context).pop()),
                ]),
                const Text('Not saved yet. Nothing is recorded until you tap Save.', style: TextStyle(fontSize: 12, color: Brand.muted)),
              ]),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 0, 12, 24),
            sliver: SliverList.builder(itemCount: pending.length, itemBuilder: (_, i) => _DetectedRow(pending[i], key: ValueKey(pending[i].id))),
          ),
        ]),
      ),
    );
  }
}

/// One detected payment: amount and shop, the guess it would be saved under, Save and Delete. Tap it to check the details first.
class _DetectedRow extends ConsumerWidget {
  const _DetectedRow(this.d, {super.key});
  final Detected d;

  Future<void> _save(BuildContext context, WidgetRef ref) async {
    final c = ref.read(detectedProvider.notifier);
    if (c.payFor(d) == null) {
      context.push('/confirm/${d.id}'); // a card Cukup has not been told about: ask
      return;
    }
    final dup = await askDuplicate(context, ref, merchant: d.merchant, amountCents: d.cents, date: d.date, detectedAt: d.at);
    if (dup.answer == DupAnswer.same) return c.combine(d, dup.entry!.id);
    if (dup.answer != DupAnswer.save) return;
    if (!await c.save(d) && context.mounted) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(const SnackBar(content: Text('Not saved: categories have not loaded yet. The payment is still here. Try again in a moment.')));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.read(detectedProvider.notifier);
    final mine = c.sameAs(d);
    return InkWell(
      onTap: () => context.push('/confirm/${d.id}'),
      child: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${rm(d.cents)} · ${d.merchant}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
              Text([c.guessFor(d)?.name, c.accountFor(d, c.payFor(d)), d.app, shortWhen(d)].whereType<String>().join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Brand.muted)),
              if (mine != null) Text('Not saved: you logged ${rm(mine.amountCents)} at ${mine.merchant} yourself around then. Tap Save to say if it is the same.', style: const TextStyle(fontSize: 12, color: Brand.danger)),
            ]),
          ),
          TextButton(onPressed: () => _save(context, ref), style: TextButton.styleFrom(foregroundColor: Brand.forest), child: const Text('Save', style: TextStyle(fontWeight: FontWeight.w800))),
          IconButton(icon: const Icon(Icons.delete_outline, size: 20), tooltip: 'Delete, do not log it', color: Brand.muted, onPressed: () => c.dismiss(d)),
        ]),
      ),
    );
  }
}

/// Three or more payments to ask about at once, for example after a while with the phone locked: one list instead of
/// card after card. Only an answer to each, or Later for all, closes it.
class WaitingPage extends ConsumerStatefulWidget {
  const WaitingPage({super.key});
  @override
  ConsumerState<WaitingPage> createState() => _WaitingPageState();
}

class _WaitingPageState extends ConsumerState<WaitingPage> {
  late final ForcedCards _cards = ref.read(forcedCardsProvider);
  bool _loading = true;
  bool _left = false;

  @override
  void initState() {
    super.initState();
    _cards;
    Future.microtask(() async {
      final c = ref.read(detectedProvider.notifier);
      for (final id in _cards.waiting) {
        await c.find(id);
        cardShown(id);
      }
      if (!mounted) return;
      setState(() => _loading = false);
      if (_mine(ref.read(detectedProvider)).isEmpty) _leave();
    });
  }

  @override
  void dispose() {
    if (!_left) _cards.listDone();
    super.dispose();
  }

  List<Detected> _mine(List<Detected> all) => [for (final d in all) if (_cards.waiting.contains(d.id)) d];

  void _leave() {
    if (_left || !mounted) return;
    _left = true;
    _cards.listDone();
    if (context.canPop()) context.pop();
    leaveToPreviousApp();
  }

  Future<void> _laterAll(List<Detected> list) async {
    for (final d in list) {
      await askAgainLater(d.id);
    }
    _leave();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(detectedProvider, (_, next) {
      if (!_loading && _mine(next).isEmpty) _leave();
    });
    final list = _mine(ref.watch(detectedProvider));
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: Brand.paper,
        body: SafeArea(
          child: ListView(padding: const EdgeInsets.fromLTRB(20, 24, 12, 24), children: [
            Text(_loading ? 'You made some payments' : 'You made ${list.length} payments. Save them?', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            const Text('Tap one to check it or split it. Nothing is recorded until you tap Save.', style: TextStyle(fontSize: 13, color: Brand.muted)),
            const SizedBox(height: 8),
            if (_loading) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator(color: Brand.forest))),
            for (final d in list) _DetectedRow(d, key: ValueKey(d.id)),
            const SizedBox(height: 16),
            Center(child: TextButton(onPressed: _loading ? null : () => _laterAll(list), style: TextButton.styleFrom(foregroundColor: Brand.muted, minimumSize: const Size(48, 44)), child: const Text('Later for all (ask again in 10 min)', style: TextStyle(fontWeight: FontWeight.w600)))),
          ]),
        ),
      ),
    );
  }
}

/// The sheet that opens when you tap a detected payment (on the banner or the Home card):
/// amount, shop, category, how it was paid and whether it counts toward the week. Save or Delete.
class ConfirmPage extends ConsumerStatefulWidget {
  const ConfirmPage({super.key, required this.id, this.forced = false});
  final String id;

  /// Opened by itself right after the payment ("Ask right after I pay"): full screen, and only Save, Split bill,
  /// Delete or Later close it.
  final bool forced;
  @override
  ConsumerState<ConfirmPage> createState() => _ConfirmPageState();
}

class _ConfirmPageState extends ConsumerState<ConfirmPage> with WidgetsBindingObserver, Once {
  late final ForcedCards _cards = ref.read(forcedCardsProvider);
  final _amount = TextEditingController();
  bool _answered = false; // saved or deleted earlier, so Already dealt with is true
  bool _leaving = false; // Save, Delete, Later or Split bill was tapped: leaving the app is on purpose
  final _openedAt = DateTime.now();
  final _shop = TextEditingController();
  final _note = TextEditingController();
  String? _method;
  Detected? _d;
  bool _loading = true;
  bool _saving = false;
  int? _catId;
  bool _catTouched = false;
  String? _pay;
  bool? _capOverride;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.forced) WidgetsBinding.instance.addObserver(this);
    _cards; // looked up now: it is needed in dispose, when ref is gone
    Future.microtask(_load);
  }

  /// Opened by itself and pushed into the background soon after without an answer: most likely the payment app
  /// showed another page on top. Android brings it back once, a few seconds later.
  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s != AppLifecycleState.paused || _leaving || (_d == null && !_loading)) return; // still loading counts as open
    if (DateTime.now().difference(_openedAt).inSeconds > 20) return;
    _leaving = true;
    _cards.closed(widget.id);
    ref.read(detectedProvider.notifier).reportCovered(widget.id);
    if (mounted) context.pop(); // it opens fresh when it comes back
  }

  @override
  void dispose() {
    if (widget.forced) WidgetsBinding.instance.removeObserver(this);
    if (widget.forced && !_leaving) _cards.closed(widget.id); // swept away by something else: do not block the next card
    _amount.dispose();
    _shop.dispose();
    _note.dispose();
    super.dispose();
  }

  /// Finds the payment. Right after it was made its line may still be landing, so look again for up to 5 seconds
  /// before saying anything; Already dealt with only when it really was saved or deleted.
  Future<void> _load() async {
    final c = ref.read(detectedProvider.notifier);
    Detected? d;
    var answered = false;
    for (var tries = 0; tries < 6; tries++) {
      await c.refresh(); // the banner may have been tapped while the app was closed
      if (!mounted) return;
      d = ref.read(detectedProvider).where((x) => x.id == widget.id).firstOrNull;
      if (d != null) break;
      if (await c.isAnswered(widget.id)) {
        answered = true;
        break;
      }
      if (!mounted) return;
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    if (!mounted) return;
    setState(() {
      _d = d;
      _answered = answered;
      _loading = false;
      if (d != null) {
        _amount.text = (d.cents / 100).toStringAsFixed(2);
        _shop.text = d.merchant;
        _catId = c.guessFor(d)?.id;
        _pay = c.payFor(d);
        _method = c.accountFor(d, _pay);
      }
    });
    if (widget.forced && d != null) cardShown(widget.id);
  }

  Future<void> _save(List<Cat> cats) => once(() => _saveNow(cats), failed: () {
        _saving = false;
        _error = saveFailed;
      });

  Future<void> _saveNow(List<Cat> cats) async {
    final d = _d!;
    final cents = parseCents(_amount.text);
    final shop = _shop.text.trim();
    final catId = _catId ?? cats.firstOrNull?.id;
    String? err;
    if (cents == null || cents <= 0 || cents > 100000000) {
      err = 'Enter an amount above zero, like 12.50.';
    } else if (shop.isEmpty) {
      err = 'Where did you spend it?';
    } else if (_pay == null) {
      err = 'Is this card credit or debit? Pick one under Paid with.';
    } else if (catId == null) {
      err = 'Categories have not loaded yet. Open Home once while online.';
    }
    if (err != null) return setState(() => _error = err);
    setState(() {
      _saving = true;
      _error = null;
    });
    final dup = await askDuplicate(context, ref, merchant: shop, amountCents: cents!, date: d.date, detectedAt: d.at);
    if (dup.answer == DupAnswer.same) {
      await ref.read(detectedProvider.notifier).combine(d, dup.entry!.id);
      return _close();
    }
    if (dup.answer != DupAnswer.save) {
      if (mounted) setState(() => _saving = false);
      return;
    }
    final catName = cats.where((c) => c.id == catId).firstOrNull?.name;
    final saved = await ref.read(detectedProvider.notifier).save(
          d,
          ConfirmChoice(merchant: shop, cents: cents, categoryId: _catTouched || shop != d.merchant ? catId : null, paymentType: _pay, paymentMethod: _method, note: _note.text.trim(), countsTowardCap: _capOverride ?? capDefault(catName)),
        );
    if (!saved) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = 'Not saved: categories have not loaded yet. Try again in a moment.';
        });
      }
      return;
    }
    _close();
  }

  Future<void> _delete() => once(() async {
        await ref.read(detectedProvider.notifier).dismiss(_d!);
        _close();
      }, failed: () => _error = 'Could not delete. Try again.');

  /// Done: back to where you were. Opened by itself, that is the next payment waiting, or the app you were using before.
  void _close() {
    _leaving = true;
    if (!mounted) return;
    if (!widget.forced) return context.pop();
    final next = _cards.next(widget.id);
    if (next != null) {
      context.pushReplacement(next);
    } else {
      if (context.canPop()) context.pop();
      leaveToPreviousApp();
    }
  }

  Future<void> _later() async {
    await askAgainLater(widget.id);
    _close();
  }

  /// Split bill: the camera for the receipt, then Check and save with this payment filled in. On the card that opened by
  /// itself the Later reminder is set first, so walking away from the split is never the end of it.
  void _split() {
    _leaving = true; // the camera opens next
    if (widget.forced) askAgainLater(widget.id);
    context.pushReplacement('/split/${widget.id}${widget.forced ? '?forced=1' : ''}');
  }

  @override
  Widget build(BuildContext context) {
    final cats = (ref.watch(categoriesProvider).asData?.value ?? const <Cat>[]).where((c) => c.kind == 'spend').toList();
    final options = {for (final c in cats) c.id: c.name};
    final selected = _catId != null && options.containsKey(_catId) ? _catId : options.keys.firstOrNull;
    final d = _d;

    final Widget body;
    if (_loading) {
      body = const Padding(
        padding: EdgeInsets.all(32),
        child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            CircularProgressIndicator(color: Brand.forest),
            SizedBox(height: 14),
            Text('Loading this payment…', style: TextStyle(color: Brand.muted, fontWeight: FontWeight.w600)),
          ]),
        ),
      );
    } else if (d == null) {
      body = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_answered ? 'Already dealt with' : 'Could not find this payment', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        Text(_answered ? 'This payment was saved or deleted earlier.' : 'It may still be arriving. If it came through, it waits on Home under Did you pay these?', style: const TextStyle(color: Brand.muted)),
        const SizedBox(height: 16),
        FilledButton(onPressed: _close, child: const Text('Close')),
      ]);
    } else {
      body = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(widget.forced ? 'You just paid. Save it?' : 'Save this payment?', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800))),
          if (!widget.forced) IconButton(icon: const Icon(Icons.close), tooltip: 'Decide later', onPressed: () => context.pop()),
        ]),
        Text(['Seen in ${d.app}', ...d.alsoSeenBy.map((a) => 'and $a'), shortWhen(d)].join(' · '), style: const TextStyle(fontSize: 12, color: Brand.muted)),
        const SizedBox(height: 14),
        TextField(controller: _amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800), decoration: const InputDecoration(labelText: 'Amount', prefixText: 'RM ')),
        const SizedBox(height: 12),
        TextField(controller: _shop, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Where')),
        const SizedBox(height: 10),
        DescriptionField(controller: _note),
        const SizedBox(height: 16),
        const FieldLabel('Category'),
        CategoryPicker(kind: 'spend', selected: selected, onSelected: (id) => setState(() {
          _catId = id;
          _catTouched = true;
        })),
        const SizedBox(height: 16),
        FieldLabel(d.card == null ? 'Paid with' : 'Paid with · ${d.card}'),
        if (d.card != null && ref.read(detectedProvider.notifier).payFor(d) == null)
          PickChips<String>(options: _cardTypes, selected: _pay, onSelected: (p) => setState(() => _pay = p))
        else
          PaymentPicker(selected: _method, onSelected: (m) => setState(() {
            _pay = m.type;
            _method = m.name;
          })),
        if (d.card != null && ref.read(detectedProvider.notifier).payFor(d) == null)
          const Padding(padding: EdgeInsets.only(top: 6), child: Text('First time Cukup has seen this card. Pick credit or debit and it will remember.', style: TextStyle(fontSize: 12, color: Brand.muted))),
        CapSwitch(value: _capOverride ?? capDefault(options[selected]), onChanged: (v) => setState(() => _capOverride = v)),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 6, bottom: 6), child: Text(_error!, style: const TextStyle(color: Brand.danger, fontWeight: FontWeight.w600))),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _saving ? null : _split,
          icon: const Icon(Icons.call_split),
          label: const Text('Split bill: scan the receipt'),
          style: OutlinedButton.styleFrom(foregroundColor: Brand.forest, side: const BorderSide(color: Brand.forest, width: 1.5), minimumSize: const Size.fromHeight(52), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)), textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
        ),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: OutlinedButton(onPressed: _saving ? null : _delete, style: OutlinedButton.styleFrom(foregroundColor: Brand.danger, side: const BorderSide(color: Brand.line), minimumSize: const Size.fromHeight(52)), child: const Text('Delete'))),
          const SizedBox(width: 12),
          Expanded(flex: 2, child: FilledButton(onPressed: _saving ? null : () => _save(cats), child: Text(_saving ? 'Saving...' : 'Save'))),
        ]),
        if (widget.forced)
          Center(child: TextButton(onPressed: _saving ? null : _later, style: TextButton.styleFrom(foregroundColor: Brand.muted, minimumSize: const Size(48, 44)), child: const Text('Later (ask again in 10 min)', style: TextStyle(fontWeight: FontWeight.w600)))),
      ]);
    }

    if (widget.forced) {
      // Full screen, and Back does nothing: Save, Split bill, Delete or Later.
      return PopScope(
        canPop: false,
        child: Scaffold(
          backgroundColor: Brand.paper,
          body: SafeArea(child: SingleChildScrollView(padding: EdgeInsets.fromLTRB(20, 24, 20, 16 + MediaQuery.of(context).viewInsets.bottom), child: body)),
        ),
      );
    }

    // A card that rises from the bottom over whatever screen was open.
    return Scaffold(
      backgroundColor: Colors.transparent,
      resizeToAvoidBottomInset: false, // the sheet pads itself above the keyboard
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => context.pop(),
        child: Align(
          alignment: Alignment.bottomCenter,
          child: GestureDetector(
            onTap: () {}, // taps inside the sheet do not close it
            child: Material(
              color: Brand.paper,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              child: SafeArea(
                top: false,
                child: SingleChildScrollView(padding: EdgeInsets.fromLTRB(20, 18, 20, 16 + MediaQuery.of(context).viewInsets.bottom), child: body),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
