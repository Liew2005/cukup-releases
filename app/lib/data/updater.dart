import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import '../core/config.dart';
import '../core/update.dart';
import 'providers.dart' show authStoreProvider;

const _channel = MethodChannel('cukup/share');

class AppVersion {
  const AppVersion(this.name, this.build);
  final String name;
  final int build;
}

final appVersionProvider = FutureProvider<AppVersion>((ref) async {
  final p = await PackageInfo.fromPlatform();
  return AppVersion(p.version, int.tryParse(p.buildNumber) ?? 0);
});

/// Builds are only handed to a signed-in phone, so every update request carries the sign-in token.
Map<String, String> _signedIn(String? token) => token == null ? const {} : {'Authorization': 'Bearer $token'};

/// The token the update download needs (the API client keeps it after sign-in).
String? updateToken(WidgetRef ref) => ref.read(authStoreProvider).token;

DateTime? _checkedAt; // the last check that reached the server

bool updateCheckDue() => _checkedAt == null || DateTime.now().difference(_checkedAt!) > const Duration(hours: 24);

/// Checks your server when the app starts and then about once a day. Null means up to date, no feed set, signed out, or no connection.
final updateProvider = FutureProvider<UpdateInfo?>((ref) async {
  if (updateFeed.isEmpty) return null;
  final token = ref.read(authStoreProvider).token;
  if (token == null) return null;
  try {
    final current = await ref.watch(appVersionProvider.future);
    final res = await Dio(BaseOptions(connectTimeout: const Duration(seconds: 8), receiveTimeout: const Duration(seconds: 8), responseType: ResponseType.plain, headers: _signedIn(token))).get<Object?>(updateFeed);
    _checkedAt = DateTime.now();
    return newerThan(current.build, parseUpdate(decodeFeed(res.data)));
  } catch (_) {
    return null;
  }
});

/// Downloads the update and hands it to the Android installer. Returns a message when something needs the user's attention.
Future<String?> downloadAndInstall(UpdateInfo u, String? token, void Function(double) onProgress) async {
  if (!u.apkUrl.startsWith('$apiBase/')) return 'This update does not point at your server, so it was not downloaded.'; // the sign-in goes nowhere else
  try {
    final dir = await getTemporaryDirectory();
    final path = '${dir.path}/cukup-update.apk';
    await Dio(BaseOptions(headers: _signedIn(token))).download(u.apkUrl, path, onReceiveProgress: (got, total) {
      if (total > 0) onProgress(got / total);
    });
    final r = await _channel.invokeMethod<String>('install', path);
    if (r == 'needs_permission') return 'Allow installs from Cukup on the screen that just opened, come back, and tap Update again.';
    if (r != 'ok') return 'Could not open the installer.';
    return null;
  } catch (_) {
    return 'Download failed. Check your connection and try again.';
  }
}
