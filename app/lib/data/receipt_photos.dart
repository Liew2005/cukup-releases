import 'dart:io';

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:path_provider/path_provider.dart';

import 'api.dart';
import 'db.dart';

/// Receipt photos: shrunk JPEGs kept in the app's private folder as `receipts/<entry id>.jpg` and synced to the server.

const _maxBytes = 1000000; // the server's limit

Future<Directory> _dir() async {
  final d = Directory('${(await getApplicationSupportDirectory()).path}/receipts');
  if (!await d.exists()) await d.create(recursive: true);
  return d;
}

Future<File> _fileFor(String txnId) async => File('${(await _dir()).path}/$txnId.jpg');

/// Shrinks a photo to a readable JPEG (about 900 px across, quality 70) in the cache folder. Null when it cannot be read.
Future<String?> shrinkPhoto(String sourcePath) async {
  try {
    final out = '${(await getTemporaryDirectory()).path}/receipt-${DateTime.now().microsecondsSinceEpoch}.jpg';
    for (final quality in [70, 50, 35]) {
      final bytes = await FlutterImageCompress.compressWithFile(sourcePath, minWidth: 900, minHeight: 900, quality: quality, format: CompressFormat.jpeg);
      if (bytes == null) return null;
      if (bytes.length <= _maxBytes) {
        await File(out).writeAsBytes(bytes, flush: true);
        return out;
      }
    }
  } catch (_) {}
  return null;
}

/// Keeps a shrunk photo for a saved entry and queues it for upload.
Future<void> keepPhoto(AppDatabase db, String shrunkPath, String txnId) async {
  try {
    final src = File(shrunkPath);
    if (!await src.exists()) return;
    await src.copy((await _fileFor(txnId)).path);
    await src.delete();
    await db.queuePhoto(txnId, 'put');
  } catch (_) {}
}

/// Throws a shrunk photo away (the entry was not saved).
Future<void> dropShrunk(String? path) async {
  if (path == null) return;
  try {
    final f = File(path);
    if (await f.exists()) await f.delete();
  } catch (_) {}
}

/// The entry's photo on this phone, downloading it first if it is only on the server. Null when it has none.
final _none = <String>{}; // entries the server said have no photo, so they are not asked again this session

Future<File?> photoFor(ApiClient api, String txnId) async {
  final f = await _fileFor(txnId);
  if (await f.exists()) return f;
  if (_none.contains(txnId)) return null;
  try {
    final bytes = await api.receipt(txnId);
    if (bytes == null) {
      _none.add(txnId);
      return null;
    }
    await f.writeAsBytes(bytes, flush: true);
    return f;
  } catch (_) {
    return null;
  }
}

/// Clears photos on this phone whose entry was deleted over 30 days ago. The server does the same with its copies.
Future<void> clearOldPhotos(AppDatabase db) async {
  try {
    final cutoff = DateTime.now().toUtc().subtract(const Duration(days: 30)).toIso8601String();
    await for (final f in (await _dir()).list()) {
      if (f is! File || !f.path.endsWith('.jpg')) continue;
      final name = f.uri.pathSegments.last;
      final t = await db.getTxn(name.substring(0, name.length - 4));
      if (t?.deletedAt != null && t!.deletedAt!.compareTo(cutoff) < 0) await f.delete();
    }
  } catch (_) {}
}

/// Bytes to upload for a queued photo, or null when it is gone.
Future<List<int>?> photoBytes(String txnId) async {
  final f = await _fileFor(txnId);
  return await f.exists() ? f.readAsBytes() : null;
}

/// Removes the photo from this phone and queues its removal from the server.
Future<void> removePhoto(AppDatabase db, String txnId) async {
  try {
    final f = await _fileFor(txnId);
    if (await f.exists()) await f.delete();
  } catch (_) {}
  await db.queuePhoto(txnId, 'delete');
}
