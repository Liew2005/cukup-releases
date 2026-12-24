import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';

import '../core/format.dart';
import '../core/pay_notif.dart';
import '../data/detected.dart';
import '../data/providers.dart';
import '../theme/theme.dart';

/// Settings > Detect payments: turn it on, and see exactly what was read.
class DetectedPage extends ConsumerStatefulWidget {
  const DetectedPage({super.key});
  @override
  ConsumerState<DetectedPage> createState() => _DetectedPageState();
}

class _DetectedPageState extends ConsumerState<DetectedPage> with WidgetsBindingObserver {
  bool _on = false;
  bool _forced = false; // "Ask right after I pay"
  bool _evening = true; // the 9 pm check
  bool _overlay = false; // "Display over other apps" allowed
  bool _shots = false; // "Notice payment screenshots"
  String _photos = 'none'; // see photoAccess
  ({bool connected, DateTime? heardAt})? _health; // is the listener alive
  List<LogLine> _log = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load(); // back from Android settings
  }

  Future<void> _load() async {
    final on = await detectAccess();
    final log = await detectedLog();
    final db = ref.read(dbProvider);
    final forced = await db.getKv(forcedKey) == '1';
    final evening = await db.getKv(eveningKey) != '0';
    final overlay = await canOverlay();
    final shots = await db.getKv(shotsKey) == '1';
    final photos = await photoAccess();
    final health = await listenerHealth();
    if (mounted) {
      setState(() {
        _on = on;
        _log = log;
        _forced = forced;
        _evening = evening;
        _overlay = overlay;
        _shots = shots;
        _photos = photos;
        _health = health;
      });
    }
  }

  /// "Last heard a notification 3 minutes ago", so a listener Android has quietly stopped shows up here.
  Widget _healthLine() {
    final h = _health;
    if (!_on || h == null) return const SizedBox.shrink();
    final String text;
    if (!h.connected) {
      text = 'Android has disconnected it. Turn notification access off and on again below.';
    } else if (h.heardAt == null) {
      text = 'Connected. No notification heard yet.';
    } else {
      final m = DateTime.now().difference(h.heardAt!).inMinutes;
      text = 'Last heard a notification ${m < 1 ? 'just now' : m < 60 ? '$m min ago' : m < 1440 ? '${m ~/ 60} h ago' : '${m ~/ 1440} days ago'}.';
    }
    return Padding(padding: const EdgeInsets.only(top: 8), child: Text(text, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: h.connected ? Brand.forest : Brand.danger)));
  }

  String _when(int at) {
    final d = DateTime.fromMillisecondsSinceEpoch(at, isUtc: true).add(const Duration(hours: 8));
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)} ${two(d.hour)}:${two(d.minute)}';
  }

  Future<void> _share() async {
    final b = StringBuffer('Cukup detected payments log\n');
    for (final l in _log.take(300)) {
      b.writeln('${_when(l.at)} | ${l.app} | ${l.kind == 'pay' ? 'PAY ${rm(l.cents ?? 0)}' : l.kind == 'merge' ? 'same payment ${rm(l.cents ?? 0)}' : 'skipped'} | ${l.title} | ${l.text.replaceAll('\n', ' ')}');
    }
    await SharePlus.instance.share(ShareParams(text: b.toString()));
  }

  Future<void> _setForced(bool v) async {
    await ref.read(detectedProvider.notifier).setSwitch(forcedKey, v);
    if (v && !await canOverlay()) await openOverlaySettings(); // Android asks once: allow "Display over other apps" for Cukup
    await _load();
  }

  Future<void> _setShots(bool v) async {
    await ref.read(detectedProvider.notifier).setSwitch(shotsKey, v);
    if (v && await photoAccess() != 'all') await askPhotoAccess();
    await _load();
  }

  Future<void> _setEvening(bool v) async {
    await ref.read(detectedProvider.notifier).setSwitch(eveningKey, v);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    const small = TextStyle(fontSize: 13, color: Brand.muted, height: 1.4);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(icon: const Icon(Icons.arrow_back), tooltip: 'Back', onPressed: () => context.pop()),
        title: const Text('Detect payments', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [if (_log.isNotEmpty) IconButton(icon: const Icon(Icons.ios_share), tooltip: 'Share log', onPressed: _share)],
      ),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 28), children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: Brand.card, borderRadius: BorderRadius.circular(16), border: Border.all(color: Brand.line)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(_on ? Icons.check_circle : Icons.radio_button_unchecked, color: _on ? Brand.forest : Brand.muted),
                const SizedBox(width: 10),
                Expanded(child: Text(_on ? 'On. Cukup is watching for payments.' : 'Off', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
              ]),
              _healthLine(),
              const SizedBox(height: 10),
              const Text(
                'When TNG eWallet, ShopeePay, Grab, Google Wallet or your bank app (AmBank, UOB, HSBC, CIMB, GXBank, Ryt Bank, HLB) tells you a payment went through, '
                'a banner asks whether to save it. Nothing is recorded until you tap Save. Notifications from other apps are ignored, and nothing is sent anywhere: it is all read on this phone.',
                style: small,
              ),
              const SizedBox(height: 12),
              FilledButton(onPressed: openDetectSettings, child: Text(_on ? 'Open notification access' : 'Turn on: allow notification access')),
              if (!_on) ...[
                const SizedBox(height: 12),
                const Text(
                  'If Android says "Restricted setting": open App info below, tap the three dots at the top right, choose "Allow restricted settings", then try again. '
                  'Android asks this once for apps installed outside the Play Store.',
                  style: small,
                ),
                TextButton(onPressed: openAppInfo, style: TextButton.styleFrom(foregroundColor: Brand.forest, padding: EdgeInsets.zero), child: const Text('Open App info')),
              ],
            ]),
          ),
          const SizedBox(height: 14),
          Container(
            decoration: BoxDecoration(color: Brand.card, borderRadius: BorderRadius.circular(16), border: Border.all(color: Brand.line)),
            child: Material(type: MaterialType.transparency, child: Column(children: [
              SwitchListTile(
                title: const Text('Ask right after I pay', style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(
                  !_forced
                      ? 'Opens a full-screen card over whatever app you are in as soon as a payment is detected: Save, Split bill, Delete, or Later.'
                      : _overlay
                          ? 'On. Later asks again after 10 minutes. If the phone is locked, it opens when you unlock. Three or more waiting come as one list.'
                          : 'Needs “Display over other apps”. Tap Allow below, then turn it on for Cukup.',
                  style: TextStyle(fontSize: 12, color: _forced && !_overlay ? Brand.danger : Brand.muted),
                ),
                value: _forced,
                activeThumbColor: Brand.paper,
                activeTrackColor: Brand.forest,
                onChanged: _setForced,
              ),
              if (_forced && !_overlay)
                const ListTile(
                  leading: Icon(Icons.open_in_new, color: Brand.forest),
                  title: Text('Allow “Display over other apps”', style: TextStyle(color: Brand.forest, fontWeight: FontWeight.w700)),
                  onTap: openOverlaySettings,
                ),
              const Divider(height: 1, color: Brand.line),
              SwitchListTile(
                title: const Text('Notice payment screenshots', style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(
                  !_shots
                      ? 'For online orders that send no notification, like SPayLater. Take a screenshot of the order page and a banner offers to log it.'
                      : !_on
                          ? 'Needs notification access: turn on payment detection above.'
                          : _photos == 'all'
                              ? 'On. Only new screenshots are looked at, on this phone. The text goes to your server when you tap Check and save.'
                              : 'Needs access to all photos. "Selected photos" is not enough, because a new screenshot is never among them.',
                  style: TextStyle(fontSize: 12, color: _shots && (!_on || _photos != 'all') ? Brand.danger : Brand.muted),
                ),
                value: _shots,
                activeThumbColor: Brand.paper,
                activeTrackColor: Brand.forest,
                onChanged: _setShots,
              ),
              if (_shots && _photos != 'all') ...[
                ListTile(leading: const Icon(Icons.photo_library_outlined, color: Brand.forest), title: const Text('Allow all photos', style: TextStyle(color: Brand.forest, fontWeight: FontWeight.w700)), onTap: () => askPhotoAccess()),
                const ListTile(
                  leading: Icon(Icons.open_in_new, color: Brand.forest),
                  title: Text('Nothing happened? Open App info', style: TextStyle(color: Brand.forest, fontWeight: FontWeight.w700)),
                  subtitle: Text('Permissions, Photos and videos, Always allow all', style: TextStyle(fontSize: 12, color: Brand.muted)),
                  onTap: openAppInfo,
                ),
              ],
              const Divider(height: 1, color: Brand.line),
              SwitchListTile(
                title: const Text('Evening check at 9 pm', style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: const Text('One reminder if any of today’s payments are not saved yet.', style: TextStyle(fontSize: 12, color: Brand.muted)),
                value: _evening,
                activeThumbColor: Brand.paper,
                activeTrackColor: Brand.forest,
                onChanged: _setEvening,
              ),
            ])),
          ),
          const SizedBox(height: 22),
          const Text('What Cukup has seen', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          const Text('Long numbers are hidden. Use the share button at the top to send this list when a payment was missed or read wrongly.', style: small),
          const SizedBox(height: 8),
          if (_log.isEmpty) const Padding(padding: EdgeInsets.only(top: 12), child: Text('Nothing yet. Make a payment and it will show up here.', style: small)),
          for (final l in _log.take(100))
            Container(
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Brand.line))),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text('${l.app} · ${_when(l.at)}', style: const TextStyle(fontSize: 12, color: Brand.muted))),
                  Text(l.kind == 'pay' ? rm(l.cents ?? 0) : l.kind == 'merge' ? 'Same payment' : 'Skipped', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: l.kind == 'pay' ? Brand.forest : Brand.muted)),
                ]),
                const SizedBox(height: 2),
                Text([l.title, l.text].where((s) => s.isNotEmpty).join(': '), maxLines: 4, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14)),
              ]),
            ),
        ]),
      ),
    );
  }
}
