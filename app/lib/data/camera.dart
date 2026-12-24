import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import 'db.dart';
import 'providers.dart';
import 'receipt_photos.dart';

const _key = 'camera.for';

/// Android may close Cukup while the camera is open, when the phone is short of memory. This writes down what the photo
/// is for, so [recoverPhotoProvider] can carry on when the app starts again: "scan", "split:" with the
/// payment's id, or "photo:" with the entry's id.
Future<T> rememberCamera<T>(AppDatabase db, String what, Future<T> Function() open) async {
  await db.setKv(_key, what);
  try {
    return await open();
  } finally {
    await db.setKv(_key, '').catchError((_) {});
  }
}

/// The photo Android kept for us when it closed the app, or null.
final lostPhotoProvider = Provider<Future<String?> Function()>((_) => () async {
      try {
        if (defaultTargetPlatform != TargetPlatform.android) return null;
        final r = await ImagePicker().retrieveLostData();
        return r.isEmpty ? null : r.file?.path;
      } catch (_) {
        return null;
      }
    });

typedef PushRoute = void Function(String route, {Object? extra});

/// Run once when the app starts: a photo taken just before Android closed it goes on to where it was meant for.
final recoverPhotoProvider = Provider<Future<void> Function(PushRoute push)>((ref) => (push) async {
      final db = ref.read(dbProvider);
      final what = await db.getKv(_key) ?? '';
      if (what.isEmpty) return;
      await db.setKv(_key, '');
      final path = await ref.read(lostPhotoProvider)();
      if (path == null) return;
      if (what.startsWith('photo:')) {
        final id = what.substring(6);
        final small = await shrinkPhoto(path);
        if (small != null && await keepPhoto(db, small, id)) ref.read(syncProvider.notifier).run();
        return push('/txn/$id');
      }
      final split = what.startsWith('split:') ? what.substring(6) : null;
      try {
        final parsed = await ref.read(scanServiceProvider).scan(path);
        push(split == null ? '/review' : '/review?det=$split', extra: parsed);
      } catch (_) {
        push('/scan'); // it could not be read: take it again
      }
    });
