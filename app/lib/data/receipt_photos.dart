import 'dart:io';

import 'package:flutter/painting.dart' show FileImage;
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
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

/// Takes or picks a photo and shrinks it. [path] is null when nothing was picked, or ([failed]) when it could not be read.
typedef PickPhoto = Future<({String? path, bool failed})> Function(ImageSource source);

final pickPhotoProvider = Provider<PickPhoto>((_) => (source) async {
      try {
        final file = await ImagePicker().pickImage(source: source, imageQuality: 88, maxWidth: 2400);
        if (file == null) return (path: null, failed: false);
        final small = await shrinkPhoto(file.path);
        await dropShrunk(file.path); // the picker's own copy; a photo in your gallery stays there
        return (path: small, failed: small == null);
      } catch (_) {
        return (path: null, failed: true);
      }
    });

/// Keeps a shrunk photo for a saved entry and queues it for upload. False when it could not be kept.
Future<bool> keepPhoto(AppDatabase db, String shrunkPath, String txnId) async {
  try {
    final src = File(shrunkPath);
    if (!await src.exists()) return false;
    final to = await _fileFor(txnId);
    await src.copy(to.path);
    await FileImage(to).evict(); // an earlier photo of this entry may still be in memory
    await db.queuePhoto(txnId, 'put');
    await dropShrunk(shrunkPath);
    return true;
  } catch (_) {
    return false;
  }
}

/// The entries that have a photo on this phone.
Future<Set<String>> photosOnPhone() async {
  try {
    return {
      await for (final f in (await _dir()).list())
        if (f is File && f.path.endsWith('.jpg')) f.uri.pathSegments.last.replaceFirst(RegExp(r'\.jpg$'), ''),
    };
  } catch (_) {
    return const {};
  }
}

/// Is there a photo of this entry on this phone?
Future<bool> hasPhotoHere(String txnId) async {
  try {
    return await (await _fileFor(txnId)).exists();
  } catch (_) {
    return false;
  }
}

/// Undo of a delete. A photo that was still waiting to go up lost its place in the queue with the delete, so it goes in again.
Future<void> undoDelete(AppDatabase db, String txnId) async {
  await db.restore(txnId);
  if (await hasPhotoHere(txnId)) await db.queuePhoto(txnId, 'put');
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
  _none.add(txnId); // the server still has it until the next sync: do not fetch it back
  await db.queuePhoto(txnId, 'delete');
}
