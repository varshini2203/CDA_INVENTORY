// lib/screens/new_products/new_product_category_screen.dart
//
// Vyapar-style "Category" page for the New Products module.
//
//   LEFT  : search + "Add Category", CATEGORY | ITEM list with counts,
//           "Items not in any Category" on top, ⋮ menu (Edit / Delete).
//   RIGHT : selected category name + count, "Move To This Category",
//           ITEMS table (Name | Quantity | Stock Value) with search + sort.
//
// Wide screens show both panes side by side. Phones show the category
// list first; tapping a category opens its items (back returns).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'package:cda_inventory/models/new_product.dart';
import 'package:cda_inventory/services/new_product_service.dart';
import 'package:cda_inventory/services/new_product_category_service.dart';
import 'package:cda_inventory/widgets/products/new_product_category_picker.dart';
import 'new_product_detail_screen.dart';

enum _SortCol { name, qty, value }

class NewProductCategoryScreen extends StatefulWidget {
  const NewProductCategoryScreen({super.key, this.initialCategory});

  /// Optional category name to open first.
  final String? initialCategory;

  @override
  State<NewProductCategoryScreen> createState() =>
      _NewProductCategoryScreenState();
}

class _NewProductCategoryScreenState extends State<NewProductCategoryScreen> {
  // Vyapar-like colours
  static const Color _navy = Color(0xFF0A1628);
  static const Color _bg = Color(0xFFE6EBF1);
  static const Color _orange = Color(0xFFF5A33B);
  static const Color _blue = Color(0xFF1A8CFF);
  static const Color _selBg = Color(0xFFD3E6F5);
  static const Color _headBg = Color(0xFFF4F6F9);
  static const Color _green = Color(0xFF22B573);
  static const Color _red = Color(0xFFE5534B);

  /// Key used for the "Items not in any Category" row.
  static const String _noneKey = '__none__';

  final NumberFormat _money = NumberFormat('#,##0.00', 'en_IN');

  List<NewProduct>? _products;
  String? _loadError;

  List<NewProductCategory> _cats = const [];
  StreamSubscription<List<NewProductCategory>>? _catSub;
  bool _catsLoaded = false;

  String _selectedKey = _noneKey; // _noneKey or category id
  String _catSearch = '';
  bool _showCatSearch = false;
  String _itemSearch = '';
  _SortCol _sortCol = _SortCol.name;
  bool _sortAsc = true;

  bool _busy = false;
  bool _mobileShowItems = false;

  final TextEditingController _itemSearchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _catSub = NewProductCategoryService.streamCategories().listen((list) {
      if (!mounted) return;
      setState(() {
        _cats = list;
        if (!_catsLoaded) {
          _catsLoaded = true;
          final want = widget.initialCategory;
          if (want != null && want.trim().isNotEmpty) {
            final hit = list.where(
                    (c) => NewProductCategoryService.key(c.name) ==
                    NewProductCategoryService.key(want));
            if (hit.isNotEmpty) _selectedKey = hit.first.id;
          }
        }
        // Selected category was deleted somewhere -> back to "none".
        if (_selectedKey != _noneKey && !list.any((c) => c.id == _selectedKey)) {
          _selectedKey = _noneKey;
        }
      });
    }, onError: (e) {
      if (mounted) setState(() => _loadError = e.toString());
    });
    _loadProducts();
  }

  @override
  void dispose() {
    _catSub?.cancel();
    _itemSearchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadProducts() async {
    try {
      final list = await NewProductService.getNewProducts(forceRefresh: true);
      if (mounted) setState(() => _products = list);
    } catch (e) {
      if (mounted) setState(() => _loadError = e.toString());
    }
  }

  // ── Derived data ──────────────────────────────────────────────────────
  List<String> get _catNames => _cats.map((c) => c.name).toList();

  NewProductCategory? get _selectedCat {
    if (_selectedKey == _noneKey) return null;
    for (final c in _cats) {
      if (c.id == _selectedKey) return c;
    }
    return null;
  }

  String get _selectedTitle =>
      _selectedCat?.name ?? 'Items not in any Category';

  Map<String, int> _counts() {
    final m = <String, int>{};
    for (final p in _products ?? const <NewProduct>[]) {
      final k = NewProductCategoryService.key(p.category);
      m[k] = (m[k] ?? 0) + 1;
    }
    return m;
  }

  int _uncategorizedCount() {
    final names = _catNames;
    return (_products ?? const <NewProduct>[])
        .where((p) => NewProductCategoryService.isUncategorized(p.category, names))
        .length;
  }

  List<NewProduct> _itemsOfSelected() {
    final all = _products ?? const <NewProduct>[];
    final cat = _selectedCat;
    final names = _catNames;
    var list = cat == null
        ? all
        .where((p) =>
        NewProductCategoryService.isUncategorized(p.category, names))
        .toList()
        : all
        .where((p) => NewProductCategoryService.matches(p.category, cat.name))
        .toList();

    final q = _itemSearch.trim().toLowerCase();
    if (q.isNotEmpty) {
      list = list
          .where((p) =>
      p.productName.toLowerCase().contains(q) ||
          p.productCode.toLowerCase().contains(q) ||
          p.brand.toLowerCase().contains(q))
          .toList();
    }

    int cmp(NewProduct a, NewProduct b) {
      switch (_sortCol) {
        case _SortCol.qty:
          return a.quantity.compareTo(b.quantity);
        case _SortCol.value:
          return NewProductService.stockValueOf(a)
              .compareTo(NewProductService.stockValueOf(b));
        case _SortCol.name:
          return a.productName.toLowerCase().compareTo(b.productName.toLowerCase());
      }
    }

    list.sort((a, b) => _sortAsc ? cmp(a, b) : cmp(b, a));
    return list;
  }

  // ── Actions ───────────────────────────────────────────────────────────
  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: error ? Colors.red.shade700 : Colors.green.shade700,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ));
  }

  String _err(Object e) => e.toString().replaceFirst('Exception: ', '');

  Future<void> _addCategory() async {
    final name = await showCategoryNameDialog(context, title: 'Add Category');
    if (name == null) return;
    setState(() => _busy = true);
    try {
      final cat = await NewProductCategoryService.addCategory(name);
      if (!mounted) return;
      setState(() => _selectedKey = cat.id);
      _snack('Category "${cat.name}" added');
    } catch (e) {
      _snack(_err(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editCategory(NewProductCategory cat) async {
    final name = await showCategoryNameDialog(context,
        title: 'Edit Category', initial: cat.name, confirmLabel: 'Update');
    if (name == null || name.trim() == cat.name) return;
    setState(() => _busy = true);
    try {
      final moved = await NewProductCategoryService.renameCategory(cat, name);
      await _loadProducts();
      _snack('Category renamed${moved > 0 ? ' ($moved items updated)' : ''}');
    } catch (e) {
      _snack(_err(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteCategory(NewProductCategory cat) async {
    final count = _counts()[NewProductCategoryService.key(cat.name)] ?? 0;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Text('Delete Category',
            style: TextStyle(
                color: _navy, fontSize: 18, fontWeight: FontWeight.w700)),
        content: Text(
          count == 0
              ? 'Delete "${cat.name}"?'
              : 'Delete "${cat.name}"? Its $count item${count == 1 ? '' : 's'} '
              'will move to "Items not in any Category". Items are NOT deleted.',
          style: const TextStyle(color: Colors.black87),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red.shade700,
                foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await NewProductCategoryService.deleteCategory(cat);
      if (mounted && _selectedKey == cat.id) {
        setState(() => _selectedKey = _noneKey);
      }
      await _loadProducts();
      _snack('Category "${cat.name}" deleted');
    } catch (e) {
      _snack(_err(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _moveToThisCategory() async {
    final target = _selectedCat; // null = remove from category
    final names = _catNames;
    final candidates = (_products ?? const <NewProduct>[])
        .where((p) => target == null
        ? !NewProductCategoryService.isUncategorized(p.category, names)
        : !NewProductCategoryService.matches(p.category, target.name))
        .toList()
      ..sort((a, b) =>
          a.productName.toLowerCase().compareTo(b.productName.toLowerCase()));

    if (candidates.isEmpty) {
      _snack('No other items to move here', error: true);
      return;
    }

    final ids = await showDialog<List<String>>(
      context: context,
      builder: (_) => _MoveItemsDialog(
        targetName: target?.name ?? 'Items not in any Category',
        products: candidates,
        categoryNames: names,
      ),
    );
    if (ids == null || ids.isEmpty) return;

    setState(() => _busy = true);
    try {
      await NewProductCategoryService.moveProducts(ids, target?.name ?? '');
      await _loadProducts();
      _snack('${ids.length} item${ids.length == 1 ? '' : 's'} moved to "$_selectedTitle"');
    } catch (e) {
      _snack(_err(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeFromCategory(NewProduct p) async {
    setState(() => _busy = true);
    try {
      await NewProductCategoryService.moveProducts([p.productId], '');
      await _loadProducts();
      _snack('"${p.productName}" removed from category');
    } catch (e) {
      _snack(_err(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changeCategoryOf(NewProduct p) async {
    final names = _catNames;
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        title: Text('Move "${p.productName}" to',
            style: const TextStyle(
                color: _navy, fontSize: 16, fontWeight: FontWeight.w700)),
        children: [
          SizedBox(
            width: 360,
            height: 420,
            child: ListView(
              children: [
                for (final n in names)
                  ListTile(
                    dense: true,
                    title: Text(n, style: const TextStyle(color: Colors.black87)),
                    trailing: NewProductCategoryService.matches(p.category, n)
                        ? const Icon(Icons.check, color: _blue)
                        : null,
                    onTap: () => Navigator.pop(ctx, n),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (picked == null) return;
    setState(() => _busy = true);
    try {
      await NewProductCategoryService.moveProducts([p.productId], picked);
      await _loadProducts();
      _snack('"${p.productName}" moved to "$picked"');
    } catch (e) {
      _snack(_err(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openItem(NewProduct p) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        settings: const RouteSettings(name: 'New Product Detail'),
        builder: (_) => NewProductDetailScreen(product: p),
      ),
    );
    _loadProducts();
  }

  void _select(String key, {required bool narrow}) {
    setState(() {
      _selectedKey = key;
      _itemSearch = '';
      _itemSearchCtrl.clear();
      if (narrow) _mobileShowItems = true;
    });
  }

  // ── BUILD ─────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final narrow = box.maxWidth < 760;
      final showItemsOnly = narrow && _mobileShowItems;

      return WillPopScope(
        onWillPop: () async {
          if (showItemsOnly) {
            setState(() => _mobileShowItems = false);
            return false;
          }
          return true;
        },
        child: Scaffold(
          backgroundColor: _bg,
          appBar: AppBar(
            backgroundColor: _navy,
            foregroundColor: Colors.white,
            elevation: 0,
            leading: showItemsOnly
                ? IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: () => setState(() => _mobileShowItems = false),
            )
                : null,
            title: Text(showItemsOnly ? _selectedTitle : 'Categories',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 19)),
            actions: [
              IconButton(
                tooltip: 'Refresh',
                icon: const Icon(Icons.refresh_rounded),
                onPressed: _busy ? null : _loadProducts,
              ),
            ],
            bottom: _busy
                ? const PreferredSize(
              preferredSize: Size.fromHeight(3),
              child: LinearProgressIndicator(
                  minHeight: 3, color: _orange, backgroundColor: _navy),
            )
                : null,
          ),
          body: _buildBody(narrow, showItemsOnly),
        ),
      );
    });
  }

  Widget _buildBody(bool narrow, bool showItemsOnly) {
    if (_loadError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.cloud_off_rounded, size: 56, color: Colors.red.shade200),
              const SizedBox(height: 12),
              Text(_loadError!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.black54)),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: () {
                  setState(() => _loadError = null);
                  _loadProducts();
                },
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }
    if (_products == null || !_catsLoaded) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }

    if (narrow) {
      return Padding(
        padding: const EdgeInsets.all(8),
        child: showItemsOnly ? _rightPane() : _leftPane(narrow: true),
      );
    }

    return Padding(
      padding: const EdgeInsets.all(8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(width: 300, child: _leftPane(narrow: false)),
          const SizedBox(width: 8),
          Expanded(child: _rightPane()),
        ],
      ),
    );
  }

  // ── LEFT: category list ──────────────────────────────────────────────
  Widget _leftPane({required bool narrow}) {
    final counts = _counts();
    final q = _catSearch.trim().toLowerCase();
    final cats = q.isEmpty
        ? _cats
        : _cats.where((c) => c.name.toLowerCase().contains(q)).toList();

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(6),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withOpacity(0.06),
              blurRadius: 6,
              offset: const Offset(0, 2)),
        ],
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 12, 10, 10),
            child: Row(
              children: [
                Material(
                  color: Colors.grey.shade200,
                  shape: const CircleBorder(),
                  child: IconButton(
                    tooltip: 'Search category',
                    icon: Icon(_showCatSearch ? Icons.close : Icons.search,
                        color: Colors.black87, size: 20),
                    onPressed: () => setState(() {
                      _showCatSearch = !_showCatSearch;
                      if (!_showCatSearch) _catSearch = '';
                    }),
                  ),
                ),
                const Spacer(),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _orange,
                    foregroundColor: Colors.white,
                    elevation: 2,
                    padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: _busy ? null : _addCategory,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add Category',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                ),
              ],
            ),
          ),
          if (_showCatSearch)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
              child: TextField(
                autofocus: true,
                onChanged: (v) => setState(() => _catSearch = v),
                style: const TextStyle(color: Colors.black87, fontSize: 14),
                decoration: InputDecoration(
                  hintText: 'Search category',
                  isDense: true,
                  prefixIcon: const Icon(Icons.search, size: 18),
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(6)),
                ),
              ),
            ),
          Container(
            color: _headBg,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            child: const Row(
              children: [
                Expanded(
                    child: Text('CATEGORY',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Colors.black54))),
                SizedBox(
                  width: 70,
                  child: Text('ITEM',
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Colors.black54)),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              children: [
                if (q.isEmpty)
                  _catRow(
                    label: 'Items not in any Category',
                    count: _uncategorizedCount(),
                    selected: _selectedKey == _noneKey,
                    onTap: () => _select(_noneKey, narrow: narrow),
                  ),
                for (final c in cats)
                  _catRow(
                    label: c.name,
                    count: counts[NewProductCategoryService.key(c.name)] ?? 0,
                    selected: _selectedKey == c.id,
                    onTap: () => _select(c.id, narrow: narrow),
                    cat: c,
                  ),
                if (cats.isEmpty && q.isNotEmpty)
                  const Padding(
                    padding: EdgeInsets.all(20),
                    child: Text('No category found',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.black45)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _catRow({
    required String label,
    required int count,
    required bool selected,
    required VoidCallback onTap,
    NewProductCategory? cat,
  }) {
    return Material(
      color: selected ? _selBg : Colors.white,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.only(left: 12),
          height: 44,
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: Colors.grey.shade100)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 13.5,
                        color: Colors.black87,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
              ),
              SizedBox(
                width: 36,
                child: Text('$count',
                    textAlign: TextAlign.right,
                    style: TextStyle(
                        fontSize: 13.5,
                        color: Colors.black87,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
              ),
              SizedBox(
                width: 34,
                child: cat == null
                    ? const SizedBox.shrink()
                    : PopupMenuButton<String>(
                  tooltip: 'More',
                  color: Colors.white,
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.more_vert,
                      size: 18, color: Colors.black54),
                  onSelected: (v) {
                    if (v == 'edit') _editCategory(cat);
                    if (v == 'delete') _deleteCategory(cat);
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: 'edit',
                      child: Row(children: [
                        Icon(Icons.edit_outlined, size: 18, color: Colors.black87),
                        SizedBox(width: 8),
                        Text('Edit',
                            style: TextStyle(color: Colors.black87)),
                      ]),
                    ),
                    PopupMenuItem(
                      value: 'delete',
                      child: Row(children: [
                        Icon(Icons.delete_outline, size: 18, color: Colors.red),
                        SizedBox(width: 8),
                        Text('Delete', style: TextStyle(color: Colors.red)),
                      ]),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── RIGHT: selected category + items table ───────────────────────────
  Widget _rightPane() {
    final items = _itemsOfSelected();
    final total = _selectedCat == null
        ? _uncategorizedCount()
        : (_counts()[NewProductCategoryService.key(_selectedCat!.name)] ?? 0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Top card
        Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(6),
            boxShadow: [
              BoxShadow(
                  color: Colors.black.withOpacity(0.08),
                  blurRadius: 6,
                  offset: const Offset(0, 2)),
            ],
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_selectedTitle.toUpperCase(),
                        style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.black87)),
                    const SizedBox(height: 8),
                    Text('$total',
                        style: const TextStyle(
                            fontSize: 12.5, color: Colors.black54)),
                  ],
                ),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: _blue,
                  foregroundColor: Colors.white,
                  elevation: 2,
                  padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                ),
                onPressed: _busy ? null : _moveToThisCategory,
                child: const Text('Move To This Category',
                    style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        // Items card
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(6),
              boxShadow: [
                BoxShadow(
                    color: Colors.black.withOpacity(0.06),
                    blurRadius: 6,
                    offset: const Offset(0, 2)),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
                  child: Row(
                    children: [
                      const Text('ITEMS',
                          style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: Colors.black87)),
                      const Spacer(),
                      SizedBox(
                        width: 240,
                        height: 38,
                        child: TextField(
                          controller: _itemSearchCtrl,
                          onChanged: (v) => setState(() => _itemSearch = v),
                          style:
                          const TextStyle(color: Colors.black87, fontSize: 13.5),
                          decoration: InputDecoration(
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(vertical: 8),
                            prefixIcon: const Icon(Icons.search,
                                size: 18, color: Colors.black38),
                            enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(4),
                                borderSide:
                                BorderSide(color: Colors.grey.shade300)),
                            focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(4),
                                borderSide: const BorderSide(color: _blue)),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                // Table header
                Container(
                  color: _headBg,
                  child: Row(
                    children: [
                      _headCell('NAME', _SortCol.name, flex: 5),
                      _vLine(),
                      _headCell('QUANTITY', _SortCol.qty, flex: 2),
                      _vLine(),
                      _headCell('STOCK VALUE', _SortCol.value, flex: 2),
                    ],
                  ),
                ),
                Expanded(
                  child: items.isEmpty
                      ? Center(
                    child: Text(
                      _itemSearch.isNotEmpty
                          ? 'No matching items'
                          : 'No items in this category',
                      style: const TextStyle(color: Colors.black45),
                    ),
                  )
                      : ListView.builder(
                    itemCount: items.length,
                    itemBuilder: (_, i) => _itemRow(items[i], i),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _vLine() =>
      Container(width: 1, height: 44, color: Colors.grey.shade200);

  Widget _headCell(String label, _SortCol col, {required int flex}) {
    final active = _sortCol == col;
    final alignRight = col == _SortCol.value;
    return Expanded(
      flex: flex,
      child: InkWell(
        onTap: () => setState(() {
          if (_sortCol == col) {
            _sortAsc = !_sortAsc;
          } else {
            _sortCol = col;
            _sortAsc = true;
          }
        }),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
          child: Row(
            children: [
              Expanded(
                child: Text(label,
                    textAlign: alignRight ? TextAlign.left : TextAlign.left,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: active ? _blue : Colors.black54)),
              ),
              Icon(
                active
                    ? (_sortAsc ? Icons.arrow_upward : Icons.arrow_downward)
                    : Icons.filter_alt_outlined,
                size: 15,
                color: active ? _blue : Colors.black45,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _itemRow(NewProduct p, int index) {
    final qtyColor = p.quantity > 0 ? _green : _red;
    final value = NewProductService.stockValueOf(p);
    return Material(
      color: index.isEven ? Colors.white : const Color(0xFFFAFBFC),
      child: InkWell(
        onTap: () => _openItem(p),
        child: Container(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: Colors.grey.shade100)),
          ),
          child: Row(
            children: [
              Expanded(
                flex: 5,
                child: Padding(
                  padding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
                  child: Text(p.productName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 13.5, color: Colors.black87)),
                ),
              ),
              Expanded(
                flex: 2,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text('${p.quantity}',
                      style: TextStyle(fontSize: 13.5, color: qtyColor)),
                ),
              ),
              Expanded(
                flex: 2,
                child: Row(
                  children: [
                    Expanded(
                      child: Text('₹ ${_money.format(value)}',
                          textAlign: TextAlign.right,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 13.5, color: _green)),
                    ),
                    PopupMenuButton<String>(
                      tooltip: 'Item options',
                      color: Colors.white,
                      icon: const Icon(Icons.more_vert,
                          size: 16, color: Colors.black38),
                      onSelected: (v) {
                        if (v == 'view') _openItem(p);
                        if (v == 'move') _changeCategoryOf(p);
                        if (v == 'remove') _removeFromCategory(p);
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem(
                            value: 'view',
                            child: Text('View', style: TextStyle(color: Colors.black87))),
                        const PopupMenuItem(
                            value: 'move',
                            child: Text('Change Category',
                                style: TextStyle(color: Colors.black87))),
                        if (_selectedCat != null)
                          const PopupMenuItem(
                              value: 'remove',
                              child: Text('Remove from Category',
                                  style: TextStyle(color: Colors.black87))),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  MOVE ITEMS DIALOG — pick items to move into the selected category
// ═══════════════════════════════════════════════════════════════════════════

class _MoveItemsDialog extends StatefulWidget {
  const _MoveItemsDialog({
    required this.targetName,
    required this.products,
    required this.categoryNames,
  });

  final String targetName;
  final List<NewProduct> products;
  final List<String> categoryNames;

  @override
  State<_MoveItemsDialog> createState() => _MoveItemsDialogState();
}

class _MoveItemsDialogState extends State<_MoveItemsDialog> {
  final Set<String> _picked = <String>{};
  String _search = '';
  bool _onlyUncategorized = false;

  String _currentCat(NewProduct p) {
    final c = NewProductCategoryService.canonicalName(
        p.category, widget.categoryNames);
    return c ?? 'No Category';
  }

  List<NewProduct> get _shown {
    final q = _search.trim().toLowerCase();
    return widget.products.where((p) {
      if (_onlyUncategorized &&
          !NewProductCategoryService.isUncategorized(
              p.category, widget.categoryNames)) {
        return false;
      }
      if (q.isEmpty) return true;
      return p.productName.toLowerCase().contains(q) ||
          p.productCode.toLowerCase().contains(q) ||
          _currentCat(p).toLowerCase().contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    final allShownPicked =
        shown.isNotEmpty && shown.every((p) => _picked.contains(p.productId));
    final hasUncat = widget.products.any((p) =>
        NewProductCategoryService.isUncategorized(p.category, widget.categoryNames));

    return AlertDialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 4),
      title: Text('Move items to "${widget.targetName}"',
          style: const TextStyle(
              color: Color(0xFF0A1628), fontSize: 17, fontWeight: FontWeight.w700)),
      content: SizedBox(
        width: 520,
        height: 480,
        child: Column(
          children: [
            TextField(
              autofocus: true,
              onChanged: (v) => setState(() => _search = v),
              style: const TextStyle(color: Colors.black87, fontSize: 14),
              decoration: InputDecoration(
                hintText: 'Search item',
                isDense: true,
                prefixIcon: const Icon(Icons.search, size: 18),
                border:
                OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Checkbox(
                  value: allShownPicked,
                  onChanged: shown.isEmpty
                      ? null
                      : (v) => setState(() {
                    if (v == true) {
                      _picked.addAll(shown.map((p) => p.productId));
                    } else {
                      _picked.removeAll(shown.map((p) => p.productId));
                    }
                  }),
                ),
                const Text('Select all shown',
                    style: TextStyle(color: Colors.black87, fontSize: 13)),
                const Spacer(),
                if (hasUncat)
                  FilterChip(
                    label: const Text('Only uncategorised',
                        style: TextStyle(fontSize: 12)),
                    selected: _onlyUncategorized,
                    onSelected: (v) => setState(() => _onlyUncategorized = v),
                  ),
              ],
            ),
            const Divider(height: 1),
            Expanded(
              child: shown.isEmpty
                  ? const Center(
                  child: Text('No items',
                      style: TextStyle(color: Colors.black45)))
                  : ListView.builder(
                itemCount: shown.length,
                itemBuilder: (_, i) {
                  final p = shown[i];
                  final on = _picked.contains(p.productId);
                  return CheckboxListTile(
                    dense: true,
                    value: on,
                    controlAffinity: ListTileControlAffinity.leading,
                    activeColor: const Color(0xFF1A8CFF),
                    title: Text(p.productName,
                        style: const TextStyle(
                            color: Colors.black87, fontSize: 13.5)),
                    subtitle: Text(
                        '${_currentCat(p)}  •  Qty ${p.quantity}',
                        style: const TextStyle(
                            color: Colors.black45, fontSize: 11.5)),
                    onChanged: (_) => setState(() {
                      if (!_picked.remove(p.productId)) {
                        _picked.add(p.productId);
                      }
                    }),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF1A8CFF),
            foregroundColor: Colors.white,
          ),
          onPressed: _picked.isEmpty
              ? null
              : () => Navigator.pop(context, _picked.toList()),
          child: Text('Move (${_picked.length})'),
        ),
      ],
    );
  }
}