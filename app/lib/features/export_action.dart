import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/csv.dart';
import '../core/time.dart';
import '../data/db.dart';

/// Builds a CSV from [txns] on the phone and opens the share sheet (save to Drive, email, etc.).
Future<void> exportCsv(BuildContext context, List<Txn> txns, Map<int, String> categoryNames, {String label = 'all'}) async {
  final messenger = ScaffoldMessenger.of(context);
  if (txns.isEmpty) {
    messenger.showSnackBar(const SnackBar(content: Text('Nothing to export yet.')));
    return;
  }
  try {
    final name = 'cukup-$label-${todayKL()}.csv';
    final csv = '﻿${buildCsv(txns, categoryNames)}'; // BOM so Excel reads accents and Chinese correctly
    if (kIsWeb) return await XFile.fromData(utf8.encode(csv), name: name, mimeType: 'text/csv').saveTo(name); // a download
    final file = File('${(await getTemporaryDirectory()).path}/$name');
    await file.writeAsString(csv);
    await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: 'text/csv')], subject: 'Cukup export'));
  } catch (_) {
    messenger.showSnackBar(const SnackBar(content: Text('Could not create the export. Try again.')));
  }
}
