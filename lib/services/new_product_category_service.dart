// lib/services/new_product_category_service.dart
//
// Categories for the New Products module (Vyapar-style "Category" tab).
//
//   • Categories live in the `new_product_categories` Firestore collection
//     (one doc per category: name, nameLower, createdAt).
//   • A product "belongs" to a category when its `category` field matches
//     the category name (case and spaces ignored). Anything that matches no
//     category shows under "Items not in any Category".
//   • On first run the default list (NewProductOptions.categories) is seeded
//     once. A flag doc in `app_meta` makes sure the seed never runs again,
//     so deleting categories later does not bring them back.

import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:cda_inventory/models/new_product.dart';
import 'activity_log_service.dart';
import 'new_product_service.dart';

class NewProductCategory {
  final String id;
  final String name;
  final DateTime? createdAt;

  const NewProductCategory({
    required this.id,
    required this.name,
    this.createdAt,
  });

  factory NewProductCategory.fromFirestore(
      DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? <String, dynamic>{};
    final ts = d['createdAt'];
    return NewProductCategory(
      id: doc.id,
      name: (d['name'] ?? '').toString().trim(),
      createdAt: ts is Timestamp ? ts.toDate() : null,
    );
  }
}

class NewProductCategoryService {
  NewProductCategoryService._(); // static-only

  static final FirebaseFirestore _db = FirebaseFirestore.instance;

  static final CollectionReference<Map<String, dynamic>> _col =
  _db.collection('new_product_categories');

  static final CollectionReference<Map<String, dynamic>> _products =
  _db.collection('new_products');

  static final DocumentReference<Map<String, dynamic>> _seedFlag =
  _db.collection('app_meta').doc('new_product_categories');

  static const String _module = 'New Products';

  // ── Small helpers ─────────────────────────────────────────────────────
  static String key(String? s) =>
      (s ?? '').trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  /// true when [productCategory] belongs to [categoryName].
  static bool matches(String? productCategory, String categoryName) =>
      key(productCategory).isNotEmpty &&
          key(productCategory) == key(categoryName);

  /// true when the product's category matches none of [categoryNames].
  static bool isUncategorized(String? productCategory, Iterable<String> categoryNames) {
    final k = key(productCategory);
    if (k.isEmpty) return true;
    for (final c in categoryNames) {
      if (key(c) == k) return false;
    }
    return true;
  }

  static int _byName(NewProductCategory a, NewProductCategory b) =>
      a.name.toLowerCase().compareTo(b.name.toLowerCase());

  /// Drops empty names and duplicates (same name, different case) so
  /// dropdowns never get two equal values. Sorted A-Z.
  static List<NewProductCategory> _clean(
      Iterable<DocumentSnapshot<Map<String, dynamic>>> docs) {
    final seen = <String>{};
    final out = <NewProductCategory>[];
    for (final d in docs) {
      final c = NewProductCategory.fromFirestore(d);
      if (c.name.isEmpty) continue;
      if (seen.add(key(c.name))) out.add(c);
    }
    out.sort(_byName);
    return out;
  }

  // ── Cache ─────────────────────────────────────────────────────────────
  static List<NewProductCategory>? _cache;
  static void clearCache() => _cache = null;

  /// Names only, from the last load (empty until loaded once).
  static List<String> get cachedNames =>
      (_cache ?? const <NewProductCategory>[]).map((c) => c.name).toList();

  // ── Seed defaults (runs only once ever) ──────────────────────────────
  static bool _seedChecked = false;

  static Future<void> ensureSeeded() async {
    if (_seedChecked) return;
    try {
      final flag = await _seedFlag.get();
      if (flag.exists && flag.data()?['seeded'] == true) {
        _seedChecked = true;
        return;
      }

      final existing = await _col.get();
      final have = existing.docs
          .map((d) => key((d.data()['name'] ?? '').toString()))
          .toSet();

      final batch = _db.batch();
      for (final name in NewProductOptions.categories) {
        if (have.contains(key(name))) continue;
        batch.set(_col.doc(), {
          'name': name,
          'nameLower': key(name),
          'createdAt': FieldValue.serverTimestamp(),
        });
      }
      batch.set(_seedFlag, {
        'seeded': true,
        'seededAt': FieldValue.serverTimestamp(),
      });
      await batch.commit();
      _seedChecked = true;
      clearCache();
    } catch (_) {
      // Seeding is best effort — never block the screen on it.
    }
  }

  // ── READ ──────────────────────────────────────────────────────────────
  static Future<List<NewProductCategory>> getCategories(
      {bool forceRefresh = false}) async {
    await ensureSeeded();
    if (!forceRefresh && _cache != null) {
      return List<NewProductCategory>.from(_cache!);
    }
    final snap = await _col.get();
    final list = _clean(snap.docs);
    _cache = list;
    return List<NewProductCategory>.from(list);
  }

  static Future<List<String>> getCategoryNames({bool forceRefresh = false}) async =>
      (await getCategories(forceRefresh: forceRefresh)).map((c) => c.name).toList();

  /// Live list, sorted A-Z. Also keeps the cache fresh.
  static Stream<List<NewProductCategory>> streamCategories() async* {
    await ensureSeeded();
    yield* _col.snapshots().map((snap) {
      final list = _clean(snap.docs);
      _cache = list;
      return list;
    });
  }

  /// Returns the saved spelling of [name] if such a category exists.
  static String? canonicalName(String? name, Iterable<String> categoryNames) {
    final k = key(name);
    if (k.isEmpty) return null;
    for (final c in categoryNames) {
      if (key(c) == k) return c;
    }
    return null;
  }

  // ── ADD ───────────────────────────────────────────────────────────────
  static Future<NewProductCategory> addCategory(String name) async {
    final clean = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (clean.isEmpty) throw Exception('Category name is required');

    final dup = await _col.where('nameLower', isEqualTo: key(clean)).limit(1).get();
    if (dup.docs.isNotEmpty) {
      throw Exception('Category "$clean" already exists');
    }
    // Older docs might not have nameLower — check the cache too.
    final all = await getCategories(forceRefresh: true);
    if (all.any((c) => key(c.name) == key(clean))) {
      throw Exception('Category "$clean" already exists');
    }

    final ref = await _col.add({
      'name': clean,
      'nameLower': key(clean),
      'createdAt': FieldValue.serverTimestamp(),
    });
    clearCache();

    ActivityLogService.logAdd(
      module: _module,
      itemName: 'Category: $clean',
      data: {'Category': clean},
    );

    return NewProductCategory(id: ref.id, name: clean, createdAt: DateTime.now());
  }

  // ── RENAME (also moves every product in it to the new name) ──────────
  static Future<int> renameCategory(NewProductCategory cat, String newName) async {
    final clean = newName.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (clean.isEmpty) throw Exception('Category name is required');
    if (clean == cat.name) return 0;

    final all = await getCategories(forceRefresh: true);
    if (all.any((c) => c.id != cat.id && key(c.name) == key(clean))) {
      throw Exception('Category "$clean" already exists');
    }

    await _col.doc(cat.id).update({'name': clean, 'nameLower': key(clean)});

    final ids = await _productIdsIn(cat.name);
    await _setCategory(ids, clean);

    clearCache();
    ActivityLogService.logEdit(
      module: _module,
      itemName: 'Category: ${cat.name}',
      before: {'Category': cat.name},
      after: {'Category': clean, 'Products moved': ids.length},
    );
    return ids.length;
  }

  // ── DELETE (products inside become "not in any category") ────────────
  static Future<int> deleteCategory(NewProductCategory cat) async {
    final ids = await _productIdsIn(cat.name);
    await _setCategory(ids, '');
    await _col.doc(cat.id).delete();
    clearCache();

    ActivityLogService.logDelete(
      module: _module,
      itemName: 'Category: ${cat.name}',
      data: {'Category': cat.name, 'Products un-categorised': ids.length},
    );
    return ids.length;
  }

  // ── MOVE products into a category ('' = remove from any category) ───
  static Future<void> moveProducts(List<String> productIds, String categoryName) async {
    if (productIds.isEmpty) return;
    await _setCategory(productIds, categoryName.trim());
    ActivityLogService.logEdit(
      module: _module,
      itemName: '${productIds.length} product(s) moved',
      before: const {'Category': '-'},
      after: {
        'Category': categoryName.trim().isEmpty ? 'No Category' : categoryName.trim(),
        'Count': productIds.length,
      },
    );
  }

  // ── internals ─────────────────────────────────────────────────────────
  static Future<List<String>> _productIdsIn(String categoryName) async {
    final products = await NewProductService.getNewProducts(forceRefresh: true);
    return products
        .where((p) => matches(p.category, categoryName))
        .map((p) => p.productId)
        .toList();
  }

  static Future<void> _setCategory(List<String> ids, String category) async {
    for (var i = 0; i < ids.length; i += 400) {
      final batch = _db.batch();
      for (final id in ids.skip(i).take(400)) {
        batch.update(_products.doc(id), {
          'category': category,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }
      await batch.commit();
    }
    if (ids.isNotEmpty) NewProductService.clearCache();
  }
}
