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
  SpotGrab(AppDatabase db) : _future = currentSpot(db);
  final Future<Spot?> _future;

  /// The position if it has arrived, waiting at most [extra] more.
  Future<Spot?> take({Duration extra = const Duration(seconds: 2)}) => _future.timeout(extra, onTimeout: () => null);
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
Future<int> fillMissingPlaces(AppDatabase db, {int max = 8}) async {
  var done = 0;
  for (final t in await db.txnsWithoutPlace(max)) {
    final name = await placeName(t.lat!, t.lng!);
    if (name == null) break; // probably offline: try again on a later sync
    final fresh = await db.getTxn(t.id);
    if (fresh == null || fresh.place != null) continue;
    await db.saveTxn(fresh.toCompanion(true).copyWith(place: Value(name), updatedAt: Value(nowIso())), await db.getItemsCompanions(t.id));
    done++;
  }
  return done;
}

/// A Google Maps link that opens at the spot.
Uri mapsLink(double lat, double lng) => Uri.parse('https://www.google.com/maps/search/?api=1&query=${lat.toStringAsFixed(6)},${lng.toStringAsFixed(6)}');
