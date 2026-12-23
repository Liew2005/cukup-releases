import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/api.dart';
import '../data/db.dart';
import '../data/providers.dart';
import '../theme/theme.dart';
import 'chips.dart';

bool isFallbackCategory(Cat c) => c.name == 'Other' || c.name == 'Other income';

/// Runs a category change on the server, then reloads the list. Returns false (with a message shown) when it fails.
Future<bool> runCategoryChange(BuildContext context, WidgetRef ref, Future<void> Function(ApiClient api) change, {String? done}) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await change(ref.read(apiProvider));
    await refreshCategories(ref.read(apiProvider), ref.read(dbProvider));
    if (done != null) messenger.showSnackBar(SnackBar(content: Text(done)));
    return true;
  } on ApiException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.isNetwork ? 'Could not save. Changing categories needs a connection.' : e.message)));
  } catch (_) {
    messenger.showSnackBar(const SnackBar(content: Text('Could not save. Try again.')));
  }
  return false;
}

/// New or edit category dialog. Returns the id of the category saved, or null when cancelled or it failed.
Future<int?> editCategory(BuildContext context, WidgetRef ref, {Cat? cat, String kind = 'spend', bool chooseKind = false}) async {
  final name = TextEditingController(text: cat?.name ?? '');
  var k = cat?.kind ?? kind;
  var cap = cat?.capDefault ?? true;
  final fixed = cat != null && isFallbackCategory(cat);
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: Text(cat == null ? 'New category' : 'Edit category'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(controller: name, autofocus: cat == null, enabled: !fixed, maxLength: 30, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Name')),
          if (cat == null && chooseKind) PickChips<String>(options: const {'spend': 'Spending', 'income': 'Income'}, selected: k, onSelected: (v) => set(() => k = v)),
          if (k == 'spend')
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Counts toward weekly cap'),
              subtitle: Text(cap ? 'New entries here come off your week' : 'New entries here stay out of your week', style: const TextStyle(fontSize: 12, color: Brand.muted)),
              value: cap,
              activeThumbColor: Brand.paper,
              activeTrackColor: Brand.forest,
              onChanged: (v) => set(() => cap = v),
            ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save', style: TextStyle(color: Brand.forest, fontWeight: FontWeight.w800))),
        ],
      ),
    ),
  );
  final n = name.text.trim();
  if (ok != true || n.isEmpty || !context.mounted) return null;
  if (cat == null) {
    int? id;
    final saved = await runCategoryChange(context, ref, (api) async => id = await api.addCategory(n, k, cap), done: 'Added $n');
    return saved ? id : null;
  }
  final saved = await runCategoryChange(context, ref, (api) => api.putCategory(cat.id, {if (!fixed) 'name': n, 'cap_default': cap}));
  return saved ? cat.id : null;
}

/// Delete with a confirm that says where its entries go. Returns true when it was deleted.
Future<bool> deleteCategory(BuildContext context, WidgetRef ref, Cat cat) async {
  final to = cat.kind == 'income' ? 'Other income' : 'Other';
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('Delete ${cat.name}?'),
      content: Text('Entries in ${cat.name} move to $to. They are not deleted.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete', style: TextStyle(color: Brand.danger, fontWeight: FontWeight.w800))),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;
  final db = ref.read(dbProvider);
  final done = await runCategoryChange(context, ref, (api) async {
    final fallback = (await db.getCategories()).where((c) => c.name == to).firstOrNull;
    await api.deleteCategory(cat.id);
    if (fallback != null) await db.moveRules(cat.id, fallback.id); // its shops go to the same place as its entries
  }, done: '${cat.name} deleted. Its entries are now in $to.');
  if (done) ref.read(syncProvider.notifier).run(); // brings the moved entries down
  return done;
}

/// The category chips used on every entry form: tap to pick, "+ New" to add one, hold a chip to rename or delete it.
class CategoryPicker extends ConsumerStatefulWidget {
  const CategoryPicker({super.key, required this.kind, required this.selected, required this.onSelected});
  final String kind; // spend | income
  final int? selected;
  final ValueChanged<int> onSelected;
  @override
  ConsumerState<CategoryPicker> createState() => _CategoryPickerState();
}

class _CategoryPickerState extends ConsumerState<CategoryPicker> {
  bool _hint = false;

  @override
  void initState() {
    super.initState();
    ref.read(dbProvider).getKv('hint.hold_category').then((v) {
      if (mounted && v == null) setState(() => _hint = true);
    });
  }

  Future<void> _hold(Cat c) async {
    if (_hint) {
      setState(() => _hint = false);
      ref.read(dbProvider).setKv('hint.hold_category', '1');
    }
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Brand.paper,
      builder: (s) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(padding: const EdgeInsets.fromLTRB(20, 18, 20, 6), child: Text(c.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
          ListTile(leading: const Icon(Icons.edit_outlined), title: Text(isFallbackCategory(c) ? 'Edit' : 'Rename or edit'), onTap: () => Navigator.pop(s, 'edit')),
          if (!isFallbackCategory(c)) ListTile(leading: const Icon(Icons.delete_outline, color: Brand.danger), title: const Text('Delete', style: TextStyle(color: Brand.danger)), onTap: () => Navigator.pop(s, 'delete')),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (!mounted) return;
    if (action == 'edit') {
      await editCategory(context, ref, cat: c);
    } else if (action == 'delete') {
      await deleteCategory(context, ref, c);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cats = (ref.watch(categoriesProvider).asData?.value ?? const <Cat>[]).where((c) => c.kind == widget.kind).toList();
    final sel = widget.selected != null && cats.any((c) => c.id == widget.selected) ? widget.selected : cats.firstOrNull?.id;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final c in cats)
          GestureDetector(
            onLongPress: () => _hold(c),
            child: ChoiceChip(
              label: Text(c.name),
              selected: sel == c.id,
              onSelected: (_) => widget.onSelected(c.id),
              selectedColor: Brand.forest,
              labelStyle: TextStyle(color: sel == c.id ? Brand.paper : Brand.ink, fontWeight: FontWeight.w600),
              showCheckmark: false,
              backgroundColor: Brand.card,
              side: const BorderSide(color: Brand.line),
            ),
          ),
        ActionChip(
          avatar: const Icon(Icons.add, size: 18, color: Brand.forest),
          label: const Text('New'),
          labelStyle: const TextStyle(color: Brand.forest, fontWeight: FontWeight.w600),
          backgroundColor: Colors.transparent,
          side: const BorderSide(color: Brand.line),
          onPressed: () async {
            final id = await editCategory(context, ref, kind: widget.kind);
            if (id != null) widget.onSelected(id);
          },
        ),
      ]),
      if (_hint) const Padding(padding: EdgeInsets.only(top: 6), child: Text('Hold a category to rename or delete it.', style: TextStyle(fontSize: 12, color: Brand.muted))),
    ]);
  }
}
