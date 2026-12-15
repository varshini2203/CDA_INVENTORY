// lib/widgets/products/new_product_category_picker.dart
//
// Category dropdown for New Products (Add Product screen + Add Item popup).
// Shows the live category list from NewProductCategoryService, a
// "No Category" option, and "+ Add New Category" at the bottom which opens
// a small dialog, saves the category and selects it straight away.

import 'package:flutter/material.dart';

import 'package:cda_inventory/services/new_product_category_service.dart';

const String _addNewValue = '__add_new_category__';

/// Small dialog used for both "Add Category" and "Edit Category".
/// Returns the typed name, or null when cancelled.
Future<String?> showCategoryNameDialog(
    BuildContext context, {
      String title = 'Add Category',
      String initial = '',
      String confirmLabel = 'Save',
    }) {
  final ctrl = TextEditingController(text: initial);
  final formKey = GlobalKey<FormState>();
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      title: Text(title,
          style: const TextStyle(
              color: Color(0xFF0A1628), fontSize: 18, fontWeight: FontWeight.w700)),
      content: SizedBox(
        width: 360,
        child: Form(
          key: formKey,
          child: TextFormField(
            controller: ctrl,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            style: const TextStyle(color: Colors.black87),
            decoration: InputDecoration(
              labelText: 'Category Name',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              isDense: true,
            ),
            validator: (v) =>
            (v == null || v.trim().isEmpty) ? 'Enter a category name' : null,
            onFieldSubmitted: (_) {
              if (formKey.currentState!.validate()) {
                Navigator.pop(ctx, ctrl.text.trim());
              }
            },
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFFF5A33B),
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          onPressed: () {
            if (formKey.currentState!.validate()) {
              Navigator.pop(ctx, ctrl.text.trim());
            }
          },
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
}

class NewProductCategoryPicker extends StatefulWidget {
  const NewProductCategoryPicker({
    super.key,
    required this.value,
    required this.onChanged,
    this.decoration,
    this.label = 'Category',
  });

  /// Current category ('' = No Category).
  final String value;
  final ValueChanged<String> onChanged;

  /// Optional decoration so the dropdown matches the host form's style.
  final InputDecoration? decoration;
  final String label;

  @override
  State<NewProductCategoryPicker> createState() =>
      _NewProductCategoryPickerState();
}

class _NewProductCategoryPickerState extends State<NewProductCategoryPicker> {
  late final Stream<List<NewProductCategory>> _stream;
  int _resetTick = 0; // bumps so the dropdown never stays on "Add New"

  @override
  void initState() {
    super.initState();
    _stream = NewProductCategoryService.streamCategories();
  }

  Future<void> _addNew() async {
    final name = await showCategoryNameDialog(context);
    if (!mounted) return;
    setState(() => _resetTick++);
    if (name == null) return;
    try {
      final cat = await NewProductCategoryService.addCategory(name);
      widget.onChanged(cat.name);
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().replaceFirst('Exception: ', '');
      // Already exists -> just select it.
      final existing = NewProductCategoryService.canonicalName(
          name, NewProductCategoryService.cachedNames);
      if (existing != null) {
        widget.onChanged(existing);
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(msg),
        backgroundColor: Colors.red.shade700,
        behavior: SnackBarBehavior.floating,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<NewProductCategory>>(
      stream: _stream,
      builder: (context, snap) {
        final names = (snap.data ?? const <NewProductCategory>[])
            .map((c) => c.name)
            .toList();

        // Use the saved spelling when the product's value matches a category.
        final canonical =
            NewProductCategoryService.canonicalName(widget.value, names);
        final current = canonical ?? widget.value.trim();
        final unknown = current.isNotEmpty && canonical == null;

        final items = <DropdownMenuItem<String>>[
          const DropdownMenuItem(
            value: '',
            child: Text('No Category',
                style: TextStyle(fontSize: 14, color: Colors.black54)),
          ),
          if (unknown)
            DropdownMenuItem(
              value: current,
              child: Text('$current (not in list)',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, color: Colors.black54)),
            ),
          for (final n in names)
            DropdownMenuItem(
              value: n,
              child: Text(n,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, color: Colors.black87)),
            ),
          const DropdownMenuItem(
            value: _addNewValue,
            child: Row(
              children: [
                Icon(Icons.add_circle_outline, size: 18, color: Color(0xFFF5A33B)),
                SizedBox(width: 6),
                Text('Add New Category',
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFF5A33B))),
              ],
            ),
          ),
        ];

        return DropdownButtonFormField<String>(
          // Key forces a rebuild when the value or list changes, because
          // initialValue is only read once.
          key: ValueKey('cat|$current|${names.length}|$_resetTick'),
          initialValue: current,
          isExpanded: true,
          dropdownColor: Colors.white,
          menuMaxHeight: 420,
          style: const TextStyle(color: Colors.black87, fontSize: 14),
          decoration: widget.decoration ??
              InputDecoration(
                labelText: widget.label,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                isDense: true,
              ),
          items: items,
          onChanged: (v) {
            if (v == null) return;
            if (v == _addNewValue) {
              _addNew();
              return;
            }
            widget.onChanged(v);
          },
        );
      },
    );
  }
}
