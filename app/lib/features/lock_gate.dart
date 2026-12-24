import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/api.dart';
import '../data/app_lock.dart';
import '../data/providers.dart';
import '../theme/theme.dart';
import 'login_page.dart' show signInError;

/// Sits above the whole app. Shows the lock screen while the app is locked and signed in.
class LockGate extends ConsumerStatefulWidget {
  const LockGate({super.key, required this.child});
  final Widget child;
  @override
  ConsumerState<LockGate> createState() => _LockGateState();
}

class _LockGateState extends ConsumerState<LockGate> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    final lock = ref.read(appLockProvider.notifier);
    if (s == AppLifecycleState.paused) lock.appPaused();
    if (s == AppLifecycleState.resumed) lock.appResumed();
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final signedIn = auth == AuthStatus.signedIn || auth == AuthStatus.expired; // your entries are on screen in both
    final lock = ref.watch(appLockProvider);
    final cover = signedIn && (!lock.ready || (lock.enabled && lock.locked));
    return Stack(children: [
      widget.child,
      if (cover) Positioned.fill(child: lock.ready ? Overlay.wrap(child: const _LockScreen()) : const ColoredBox(color: Brand.paper)),
    ]);
  }
}

class _LockScreen extends ConsumerStatefulWidget {
  const _LockScreen();
  @override
  ConsumerState<_LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends ConsumerState<_LockScreen> {
  bool _failed = false;
  final _pw = TextEditingController();
  final _code = TextEditingController();
  bool _byPassword = false;
  bool _needsCode = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _try());
  }

  @override
  void dispose() {
    _pw.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _withPassword() async {
    if (_busy || _pw.text.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final wants = await ref.read(apiProvider).totpRequired();
    if (!mounted) return;
    final code = _code.text.replaceAll(' ', '');
    if (wants == true && code.length != 6) {
      return setState(() {
        _busy = false;
        _needsCode = true;
        _error = 'Enter the 6-digit code from your authenticator app.';
      });
    }
    try {
      await ref.read(appLockProvider.notifier).unlockWithPassword(_pw.text, code: wants == true ? code : null);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = signInError(e, withCode: wants == true));
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not unlock. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _try() async {
    final ok = await ref.read(appLockProvider.notifier).unlock();
    if (!ok && mounted) setState(() => _failed = true);
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Brand.paper,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(32, 32, 32, 32 + MediaQuery.viewInsetsOf(context).bottom),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(color: Brand.forest, borderRadius: BorderRadius.circular(18)),
                alignment: Alignment.center,
                child: const Text('C', style: TextStyle(color: Brand.paper, fontSize: 34, fontWeight: FontWeight.w800)),
              ),
              const SizedBox(height: 20),
              const Text('Cukup is locked', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -0.5, decoration: TextDecoration.none, color: Brand.ink)),
              const SizedBox(height: 6),
              Text(_failed ? 'Not recognised. Try again.' : 'Use your fingerprint or phone PIN.', style: TextStyle(fontSize: 15, decoration: TextDecoration.none, color: _failed ? Brand.danger : Brand.muted)),
              const SizedBox(height: 28),
              SizedBox(
                width: 240,
                child: FilledButton.icon(
                  onPressed: () {
                    setState(() => _failed = false);
                    _try();
                  },
                  icon: const Icon(Icons.fingerprint),
                  label: const Text('Unlock'),
                ),
              ),
              if (_failed && !_byPassword) ...[
                const SizedBox(height: 8),
                TextButton(onPressed: () => setState(() => _byPassword = true), child: const Text('Use my Cukup password', style: TextStyle(color: Brand.forest, fontWeight: FontWeight.w700))),
              ],
              if (_byPassword) ...[
                const SizedBox(height: 20),
                TextField(
                  controller: _pw,
                  obscureText: true,
                  autofillHints: const [AutofillHints.password],
                  onSubmitted: (_) => _withPassword(),
                  decoration: InputDecoration(labelText: 'Cukup password', helperText: 'Needs internet', errorText: _error, errorMaxLines: 2),
                ),
                if (_needsCode) ...[
                  const SizedBox(height: 12),
                  TextField(controller: _code, keyboardType: TextInputType.number, maxLength: 7, onSubmitted: (_) => _withPassword(), decoration: const InputDecoration(labelText: '6-digit code', counterText: '')),
                ],
                const SizedBox(height: 12),
                OutlinedButton(onPressed: _busy ? null : _withPassword, style: OutlinedButton.styleFrom(minimumSize: const Size(240, 48), foregroundColor: Brand.forest), child: Text(_busy ? 'Checking...' : 'Unlock with password')),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}
