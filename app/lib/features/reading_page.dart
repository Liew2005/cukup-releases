import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/providers.dart';
import '../data/receipt_photos.dart' show dropShrunk;
import '../theme/theme.dart';

/// Shown while a screenshot is read, which takes a few seconds; then Check and save opens with what was found.
class ReadingPage extends ConsumerStatefulWidget {
  const ReadingPage({super.key, required this.path});
  final String path;
  @override
  ConsumerState<ReadingPage> createState() => _ReadingPageState();
}

class _ReadingPageState extends ConsumerState<ReadingPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _read());
  }

  Future<void> _read() async {
    try {
      final parsed = await ref.read(scanServiceProvider).scan(widget.path, payment: true);
      if (!mounted) {
        await dropShrunk(parsed.photoPath); // closed meanwhile
        return;
      }
      context.pushReplacement('/review', extra: parsed);
    } catch (_) {
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      context.pushReplacement('/add');
      messenger
        ..clearSnackBars()
        ..showSnackBar(const SnackBar(content: Text('Could not read that screenshot. Fill it in here instead.')));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(leading: IconButton(icon: const Icon(Icons.close), tooltip: 'Close', onPressed: () => context.pop())),
        body: const Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            CircularProgressIndicator(color: Brand.forest),
            SizedBox(height: 16),
            Text('Reading your screenshot...', style: TextStyle(fontWeight: FontWeight.w600)),
            SizedBox(height: 80),
          ]),
        ),
      );
}
