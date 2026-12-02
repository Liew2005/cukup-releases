import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/detected.dart';
import '../data/location.dart';
import '../data/providers.dart';
import '../theme/theme.dart';

/// Settings: "Save where I paid". Turning it on asks for location, then explains the "Allow all the time" step
/// Android needs before Cukup can note the place when a payment notification arrives with the app closed.
class LocationSetting extends ConsumerStatefulWidget {
  const LocationSetting({super.key});
  @override
  ConsumerState<LocationSetting> createState() => _LocationSettingState();
}

class _LocationSettingState extends ConsumerState<LocationSetting> with WidgetsBindingObserver {
  bool _on = false;
  String _access = 'none';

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
    final on = await locationOn(ref.read(dbProvider));
    final access = await locationAccess();
    if (mounted) {
      setState(() {
        _on = on;
        _access = access;
      });
    }
  }

  Future<void> _always() async {
    final go = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('One more step'),
        content: const Text(
          'To note where you were when a payment notification arrives while Cukup is closed, Android needs location set to '
          '"Allow all the time".\n\nOn the next screen tap Permissions, then Location, then "Allow all the time".\n\n'
          'Cukup only reads your location at the moment a payment is detected or saved. It never tracks you, and the place stays on your phone and your own server.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Not now')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Open settings', style: TextStyle(color: Brand.forest, fontWeight: FontWeight.w800))),
        ],
      ),
    );
    if (go == true) await openLocationAppSettings();
  }

  Future<void> _toggle(bool v) async {
    final db = ref.read(dbProvider);
    if (!v) {
      await db.setKv(locationKey, '0');
      ref.read(detectedProvider.notifier).refresh();
      return _load();
    }
    final access = await askForLocation();
    if (access == 'none') {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Location was not allowed. You can allow it in Cukup\'s app settings.')));
      await openLocationAppSettings();
      return _load();
    }
    await db.setKv(locationKey, '1');
    ref.read(detectedProvider.notifier).refresh(); // tells the payment listener to start noting places
    await _load();
    if (access != 'always' && mounted) await _always();
  }

  @override
  Widget build(BuildContext context) {
    final String sub;
    if (!_on) {
      sub = 'Notes where you were with each new spending entry, to tell outlets apart';
    } else if (_access == 'always') {
      sub = 'On, including payments detected while Cukup is closed';
    } else if (_access == 'foreground') {
      sub = 'On while Cukup is open. Detected payments need "Allow all the time"';
    } else {
      sub = 'Location is not allowed. Tap to fix';
    }
    return Column(mainAxisSize: MainAxisSize.min, children: [
      SwitchListTile(
        title: const Text('Save where I paid'),
        subtitle: Text(sub, style: TextStyle(fontSize: 12, color: _on && _access != 'always' ? Brand.danger : Brand.muted)),
        value: _on,
        activeThumbColor: Brand.paper,
        activeTrackColor: Brand.forest,
        onChanged: _toggle,
      ),
      if (_on && _access != 'always')
        ListTile(
          leading: const Icon(Icons.my_location, color: Brand.forest),
          title: const Text('Allow all the time', style: TextStyle(color: Brand.forest, fontWeight: FontWeight.w700)),
          onTap: _access == 'none' ? openLocationAppSettings : _always,
        ),
    ]);
  }
}
