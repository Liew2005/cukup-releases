import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/data_check.dart';
import '../core/format.dart';
import '../core/time.dart';
import '../data/api.dart';
import '../data/data_checker.dart';
import '../data/db.dart';
import '../data/detected.dart';
import '../data/providers.dart';
import '../data/updater.dart';
import '../theme/theme.dart';

typedef _Status = ({String title, String text, bool ok});

/// Settings > Check my data: is everything that was saved still there, on this phone and on the server?
/// Looking changes nothing; Fix sends and fetches what is missing.
class CheckPage extends ConsumerStatefulWidget {
  const CheckPage({super.key});
  @override
  ConsumerState<CheckPage> createState() => _CheckPageState();
}

class _CheckPageState extends ConsumerState<CheckPage> {
  DataCheck? _found;
  List<_Status> _status = const [];
  int _refused = 0;
  int _waiting = 0;
  bool _busy = false;
  bool _repaired = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    Future.microtask(_check);
  }

  Future<void> _check({bool repair = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (repair && _found != null) await repairData(ref, _found!);
      if (!mounted) return;
      final found = await checkData(ref);
      if (!mounted) return;
      final ops = await ref.read(dbProvider).pendingOpsInOrder();
      if (!mounted) return;
      setState(() {
        _found = found;
        _refused = ops.where((o) => o.rejected != null).length;
        _waiting = ops.length - _refused;
        _repaired = repair;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.status == 0 ? 'No connection, so your server could not be compared. Your entries are safe on this phone.' : e.status == 401 ? 'Sign in again, then check once more.' : 'Your server answered with an error (${e.status}). Try again in a moment.');
    } catch (_) {
      if (mounted) setState(() => _error = 'The check could not finish. Try again.');
    }
    final status = await _readStatus();
    if (mounted) {
      setState(() {
        _status = status;
        _busy = false;
      });
    }
  }

  Future<List<_Status>> _readStatus() async {
    final out = <_Status>[];
    if (await detectAccess()) {
      final h = await listenerHealth();
      out.add((title: 'Detect payments', text: h?.connected == false ? 'Android has disconnected it. Turn it off and on in Detect payments.' : 'Listening', ok: h?.connected != false));
    } else {
      out.add((title: 'Detect payments', text: 'Off. Turn it on in Detect payments if you want it.', ok: false));
    }
    if (!mounted) return out;
    final reminders = await ref.read(notificationsProvider).enabled().catchError((_) => false);
    out.add((title: 'Reminders', text: reminders ? 'Allowed' : 'Notifications are off for Cukup in Android settings.', ok: reminders));
    if (!mounted) return out;
    try {
      ref.invalidate(updateProvider);
      final u = await ref.read(updateProvider.future);
      out.add((title: 'Updates', text: u == null ? 'You have the latest version' : 'Version ${u.name} is ready in Settings', ok: true));
    } catch (e) {
      out.add((title: 'Updates', text: 'Could not check. $e', ok: false));
    }
    return out;
  }

  Widget _line(String title, String text, bool ok, {VoidCallback? onTap}) => ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(ok ? Icons.check_circle_outline : Icons.error_outline, color: ok ? Brand.forest : Brand.danger),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(text, style: const TextStyle(fontSize: 13, color: Brand.muted)),
        trailing: onTap == null ? null : const Icon(Icons.chevron_right),
        onTap: onTap,
      );

  Widget _heading(String s) => Padding(padding: const EdgeInsets.only(top: 20, bottom: 2), child: Text(s, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)));

  String _n(int n, String one, String many) => n == 1 ? '1 $one' : '$n $many';

  Widget _pair(DoublePair p) {
    Widget entry(Txn t, String how) => InkWell(
          onTap: () => context.push('/txn/${t.id}'),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(children: [
              Expanded(child: Text('${rm(t.amountCents)} at ${t.merchant}, ${shortDate(t.spentAt)}. $how', style: const TextStyle(fontSize: 14))),
              const Icon(Icons.chevron_right, color: Brand.muted),
            ]),
          ),
        );
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(14, 6, 10, 4),
      decoration: BoxDecoration(color: Brand.card, borderRadius: BorderRadius.circular(14), border: Border.all(color: Brand.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        entry(p.noticed, 'Noticed by Cukup'),
        entry(p.own, 'Logged by you'),
        TextButton(
          onPressed: () async {
            await notDouble(ref.read(dbProvider), p);
            await _check();
          },
          style: TextButton.styleFrom(foregroundColor: Brand.forest, padding: EdgeInsets.zero),
          child: const Text('They are different', style: TextStyle(fontWeight: FontWeight.w700)),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = _found;
    final photosMissing = c?.photosNotOnServer?.length ?? 0;
    final scans = c?.scansWithoutPhoto ?? const <Txn>[];
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(icon: const Icon(Icons.arrow_back), tooltip: 'Back', onPressed: () => context.pop()),
        title: const Text('Check my data', style: TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 28), children: [
          const Text('Compares this phone with your server and looks for entries that may be logged twice. Checking changes nothing.', style: TextStyle(color: Brand.muted, height: 1.4)),
          if (_busy) const Padding(padding: EdgeInsets.only(top: 18), child: LinearProgressIndicator(color: Brand.forest, backgroundColor: Brand.line)),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 16), child: Text(_error!, style: const TextStyle(color: Brand.danger, fontWeight: FontWeight.w600))),
          if (c != null) ...[
            _heading('Entries'),
            _line('On your server', c.notOnServer.isEmpty ? 'All ${_n(c.entries, 'entry', 'entries')} are there${_waiting > 0 ? ', $_waiting waiting to be sent' : ''}' : '${_n(c.notOnServer.length, 'entry is', 'entries are')} missing or older there', c.notOnServer.isEmpty),
            _line('On this phone', c.notHere == 0 ? 'Nothing is missing' : '${_n(c.notHere, 'entry is', 'entries are')} missing or older here', c.notHere == 0),
            if (_refused > 0) _line('Refused by your server', '${_n(_refused, 'change needs', 'changes need')} attention', false, onTap: () => context.push('/attention')),
            _line('Receipt photos', c.photosNotOnServer == null ? 'Your server could not list them' : photosMissing == 0 ? 'Every photo on this phone is on your server' : '${_n(photosMissing, 'photo is', 'photos are')} only on this phone', c.photosNotOnServer != null && photosMissing == 0),
            if (c.needsFix) ...[
              const SizedBox(height: 8),
              FilledButton(onPressed: _busy ? null : () => _check(repair: true), child: const Text('Fix')),
              if (_repaired) const Padding(padding: EdgeInsets.only(top: 8), child: Text('Some are still missing. Check your connection and try again.', style: TextStyle(fontSize: 13, color: Brand.danger))),
            ] else if (_repaired)
              const Padding(padding: EdgeInsets.only(top: 4), child: Text('Fixed. Both sides match.', style: TextStyle(fontWeight: FontWeight.w700, color: Brand.forest))),
            _heading('Possible doubles'),
            if (c.doubles.isEmpty) _line('None found', 'No noticed payment looks like one you logged yourself', true),
            if (c.doubles.isNotEmpty) const Text('Same amount, logged within two hours. If it was one payment, open one and delete it.', style: TextStyle(fontSize: 13, color: Brand.muted)),
            for (final p in c.doubles) _pair(p),
            if (scans.isNotEmpty) ...[
              _heading('Scans without a photo'),
              const Text('Photos were not kept before version 2.0. You can add one from the entry if you still have the receipt. It is optional.', style: TextStyle(fontSize: 13, color: Brand.muted)),
              for (final t in scans)
                ListTile(contentPadding: EdgeInsets.zero, title: Text(t.merchant), subtitle: Text('${rm(t.amountCents)}, ${shortDate(t.spentAt)}', style: const TextStyle(fontSize: 13, color: Brand.muted)), trailing: const Icon(Icons.chevron_right), onTap: () => context.push('/txn/${t.id}')),
            ],
          ],
          if (_status.isNotEmpty) ...[
            _heading('App'),
            for (final s in _status) _line(s.title, s.text, s.ok),
          ],
          const SizedBox(height: 16),
          OutlinedButton(onPressed: _busy ? null : _check, style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48), foregroundColor: Brand.forest), child: Text(_busy ? 'Checking...' : 'Check again')),
        ]),
      ),
    );
  }
}
