import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';

import '../core/time.dart';
import 'db.dart';

/// Where you were: a position and, once looked up, a readable place.
class Spot {
  const Spot(this.lat, this.lng, {this.accuracy});
  final double lat;
  final double lng;
  final double? accuracy; // metres
}

const locationKey = 'setting.location'; // '1' when "Save where I paid" is on

Future<bool> locationOn(AppDatabase db) async => await db.getKv(locationKey) == '1';

/// none | foreground (while the app is open) | always (also when a notification arrives)
Future<String> locationAccess() async {
  try {
    final p = await Geolocator.checkPermission();
    if (p == LocationPermission.always) return 'always';
    if (p == LocationPermission.whileInUse) return 'foreground';
  } catch (_) {}
  return 'none';
}

/// Asks Android for location. Returns the access you ended up with.
Future<String> askForLocation() async {
  try {
    var p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
  } catch (_) {}
  return locationAccess();
}

Future<void> openLocationAppSettings() async {
  try {
    await Geolocator.openAppSettings();
  } catch (_) {}
}

/// Where the phone is now, or null when location is off, not allowed or too slow.
/// A fix under two minutes old is used as it is; otherwise a fresh one, waiting at most [wait].
Future<Spot?> currentSpot(AppDatabase db, {Duration wait = const Duration(seconds: 10)}) async {
  try {
    if (!await locationOn(db)) return null;
    if (await locationAccess() == 'none') return null;
    final last = await Geolocator.getLastKnownPosition();
    if (last != null && DateTime.now().difference(last.timestamp).inSeconds < 120) return Spot(last.latitude, last.longitude, accuracy: last.accuracy);
    final p = await Geolocator.getCurrentPosition(locationSettings: LocationSettings(accuracy: LocationAccuracy.high, timeLimit: wait));
    return Spot(p.latitude, p.longitude, accuracy: p.accuracy);
  } catch (_) {
    return null;
  }
}

/// Started when a form opens, read when it saves, so getting a fix never holds up Save.
class SpotGrab {
  SpotGrab(AppDatabase db) : this.of(currentSpot(db));
  SpotGrab.of(this._future) {
    _future.then((s) => now = s);
  }
  final Future<Spot?> _future;

  /// The position, if it has arrived by now.
  Spot? now;

  /// Saved before the position arrived: adds it to the entry as soon as it does, then calls [done] to send it.
  Future<void> addLater(AppDatabase db, String txnId, void Function() done) async {
    try {
      final s = await _future;
      if (s == null) return;
      final t = await db.getTxn(txnId);
      if (t == null || t.deletedAt != null || t.lat != null) return;
      await db.saveTxn(t.toCompanion(true).copyWith(lat: Value(s.lat), lng: Value(s.lng), updatedAt: Value(nowIso())), await db.getItemsCompanions(txnId));
      done();
    } catch (_) {
      // the entry is saved; it just has no place
    }
  }
}

/// "Jalan Reko, Kajang" from a position, or null when it cannot be looked up (offline, nothing found).
Future<String?> placeName(double lat, double lng) async {
  try {
    final found = await Geocoding().placemarkFromCoordinates(lat, lng).timeout(const Duration(seconds: 8));
    if (found.isEmpty) return null;
    final p = found.first;
    final parts = <String>[];
    void add(String? s) {
      final v = (s ?? '').trim();
      if (v.isEmpty || RegExp(r'^[0-9A-Z+]{4,}\+?[0-9A-Z]*$').hasMatch(v)) return; // skip plus codes
      if (parts.any((x) => x.toLowerCase().contains(v.toLowerCase()) || v.toLowerCase().contains(x.toLowerCase()))) return;
      parts.add(v);
    }

    add(p.name);
    add(p.thoroughfare ?? p.street);
    add(p.subLocality);
    add(p.locality);
    final s = parts.take(3).join(', ');
    return s.isEmpty ? null : (s.length > 120 ? s.substring(0, 120) : s);
  } catch (_) {
    return null;
  }
}

/// Entries that have a position but no place name yet (saved offline, or detected in the background).
/// Looks a few up and saves the names; the next sync carries them to the server.
/// A spot that has no name (a field, a car park) is left alone after three tries, so it does not hold back the others.
Future<int> fillMissingPlaces(AppDatabase db, {int max = 8, Future<String?> Function(double lat, double lng) lookup = placeName}) async {
  var done = 0, misses = 0;
  final tries = await db.kvPrefix(_placeTries);
  final todo = [for (final t in await db.txnsWithoutPlace(200)) if ((int.tryParse(tries['$_placeTries${t.id}'] ?? '') ?? 0) < 3) t];
  final missed = <String>[];
  for (final t in todo.take(max)) {
    final name = await lookup(t.lat!, t.lng!);
    if (name == null) {
      missed.add(t.id);
      if (++misses >= 3 && done == 0) return 0; // nothing answers: offline, so it does not count as a try
      continue;
    }
    final fresh = await db.getTxn(t.id);
    if (fresh == null || fresh.place != null) continue;
    await db.saveTxn(fresh.toCompanion(true).copyWith(place: Value(name), updatedAt: Value(nowIso())), await db.getItemsCompanions(t.id));
    done++;
  }
  if (done > 0) {
    for (final id in missed) {
      await db.setKv('$_placeTries$id', '${(int.tryParse(tries['$_placeTries$id'] ?? '') ?? 0) + 1}');
    }
  }
  return done;
}

const _placeTries = 'meta.placetry.';

/// A Google Maps link that opens at the spot.
Uri mapsLink(double lat, double lng) => Uri.parse('https://www.google.com/maps/search/?api=1&query=${lat.toStringAsFixed(6)},${lng.toStringAsFixed(6)}');
