// lib/services/new_product_service.dart
//
// Data-access layer for the New Products module. Follows the exact same
// shape as FixedAssetService / ConsumableService / InvoiceService in this
// project:
//   • static, no instances
//   • one in-memory cache for the "fetch once, reuse everywhere" list
//     screens rely on, invalidated on every write
//   • a live Stream variant for screens that want real-time updates
//   • every CRUD method logs to ActivityLogService right where the
//     Firestore write happens
//
// Attachments (product photo / invoice photo) are stored as Base64
// strings directly on the document — same approach as BillsService — so
// no Firebase Storage bucket / Blaze plan is required anywhere in the
// app.

import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:image/image.dart' as img;

import 'package:cda_inventory/models/new_product.dart';
import 'activity_log_service.dart';
import 'gamification_service.dart';
import 'inventory_service.dart';
import 'inventory_sync_service.dart';

class NewProductService {
  NewProductService._(); // static-only, no instances

  static final CollectionReference<Map<String, dynamic>> _col =
  FirebaseFirestore.instance.collection('new_products');

  static final CollectionReference<Map<String, dynamic>> _notifications =
  FirebaseFirestore.instance.collection('notifications');

  // ── IN-MEMORY CACHE (full list, newest first) ────────────────────────
  // Same pattern as FixedAssetService/ProductService: fetch once, reuse
  // across navigation/rebuilds, invalidate on any write.
  static List<NewProduct>? _cache;

  static void clearCache() => _cache = null;

  /// Same convention as InventorySyncService._branchIdFromLabel — kept as
  /// a local copy since that one is private to its own file.
  static int _branchIdFromLabel(String label) {
    final l = label.trim().toLowerCase();
    if (l.contains('admin')) return 1;
    if (l.contains('ops')) return 2;
    return 1;
  }

  // ── Image / attachment compression ───────────────────────────────────
  // Firestore caps a document at 1,048,487 bytes. Both attachments are
  // capped well under that so the two together plus the rest of the
  // document's fields stay safely inside the limit.
  static const int _maxRawBytes = 450000;
  static const int _maxDimension = 1600;

  static String encodeImageForFirestore(Uint8List bytes) {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      // Not a decodable image — encode as-is and let Firestore reject it
      // if it's genuinely too large, rather than silently corrupt it.
      return base64Encode(bytes);
    }

    img.Image working = decoded;

    if (working.width > _maxDimension || working.height > _maxDimension) {
      working = img.copyResize(
        working,
        width: working.width >= working.height ? _maxDimension : null,
        height: working.height > working.width ? _maxDimension : null,
      );
    }

    var quality = 85;
    Uint8List out = Uint8List.fromList(img.encodeJpg(working, quality: quality));

    while (out.length > _maxRawBytes && quality > 30) {
      quality -= 10;
      out = Uint8List.fromList(img.encodeJpg(working, quality: quality));
    }

    while (out.length > _maxRawBytes &&
        working.width > 400 &&
        working.height > 400) {
      working = img.copyResize(working, width: (working.width * 0.8).round());
      out = Uint8List.fromList(img.encodeJpg(working, quality: quality));
    }

    return base64Encode(out);
  }

  // ── GET ALL (cached one-shot fetch — call once from initState and
  //    reuse the result, do NOT call this from build()) ────────────────
  // NOTE: We deliberately do NOT use .orderBy('createdAt', ...) here.
  // Firestore's orderBy() silently EXCLUDES any document that is missing
  // the field being ordered on (e.g. docs added by hand via the Firebase
  // Console, or older/imported docs without a createdAt timestamp) —
  // they don't just sort last, they vanish from the result set entirely.
  // Fetching everything and sorting client-side avoids that trap.
  static int _byCreatedAtDesc(NewProduct a, NewProduct b) {
    final aTime = a.createdAt;
    final bTime = b.createdAt;
    if (aTime == null && bTime == null) return 0;
    if (aTime == null) return 1; // docs without a timestamp go last
    if (bTime == null) return -1;
    return bTime.compareTo(aTime); // descending (newest first)
  }

  static Future<List<NewProduct>> getNewProducts(
      {bool forceRefresh = false}) async {
    if (!forceRefresh && _cache != null) return List<NewProduct>.from(_cache!);

    final snap = await _col.get();
    final list = snap.docs.map(NewProduct.fromFirestore).toList()
      ..sort(_byCreatedAtDesc);

    _cache = list;
    return List<NewProduct>.from(list);
  }

  /// Live stream of all new products, newest first. Useful for screens
  /// that want real-time dashboard counts without a manual refresh.
  static Stream<List<NewProduct>> streamNewProducts() {
    return _col.snapshots().map((snap) =>
    snap.docs.map(NewProduct.fromFirestore).toList()
      ..sort(_byCreatedAtDesc));
  }

  static Future<NewProduct?> getNewProductById(String id) async {
    final doc = await _col.doc(id).get();
    if (!doc.exists) return null;
    return NewProduct.fromFirestore(doc);
  }

  // ── ADD ───────────────────────────────────────────────────────────────
  // If a product with the same name (and branch) already exists, this
  // bumps that existing item's quantity instead of creating a duplicate
  // row — matches the request "adding a product that's already listed
  // should update the quantity, not add a second entry".
  static Future<NewProduct> addNewProduct(NewProduct product) async {
    final trimmedName = product.productName.trim();

    if (trimmedName.isNotEmpty) {
      final existingSnap =
      await _col.where('productName', isEqualTo: trimmedName).get();
      final branchMatches = existingSnap.docs
          .where((d) => (d.data()['branch'] as String?) == product.branch)
          .toList();
      final matches = branchMatches.isNotEmpty ? branchMatches : existingSnap.docs;

      if (matches.isNotEmpty) {
        final existingDoc = matches.first;
        final existing = NewProduct.fromFirestore(existingDoc);
        final newQuantity = existing.quantity + product.quantity;
        final newAvailable = existing.availableQuantityForSale + product.quantity;

        // If this add came with a GST rate (With GST ...), carry it onto the
        // existing record too — otherwise the GST the user just chose would
        // be silently dropped. A plain "Without GST" add never overwrites a
        // GST rate that was already saved; use Edit to switch a product back.
        final newGstRate = product.gstRate > 0 ? product.gstRate : existing.gstRate;

        // New units bring their own serials -> add them (no duplicates).
        final newSerials = parseSerialList(
            [...existing.serialNumbers, ...product.serialNumbers]);

        await existingDoc.reference.update({
          'quantity': newQuantity,
          'serialNumbers': newSerials,
          'availableQuantityForSale': newAvailable,
          'gstRate': newGstRate,
          'gstType': newGstRate > 0 ? 'With GST' : 'Without GST',
          'updatedAt': FieldValue.serverTimestamp(),
        });

        final updated = existing.copyWith(
          quantity: newQuantity,
          availableQuantityForSale: newAvailable,
          gstRate: newGstRate,
          serialNumbers: newSerials,
          updatedAt: DateTime.now(),
        );

        // Keep the in-memory cache in sync (replace, don't duplicate).
        if (_cache != null) {
          final idx = _cache!.indexWhere((p) => p.productId == existing.productId);
          if (idx != -1) _cache![idx] = updated;
        }

        ActivityLogService.logEdit(
          module: 'New Products',
          itemName: trimmedName,
          before: {'Quantity': existing.quantity},
          after: {'Quantity': newQuantity},
        );

        // Mirror the same quantity bump into Inventory instead of a fresh
        // Inventory row; only create a new one there if no match exists.
        try {
          final merged = await InventoryService.incrementQuantityByName(
            name: trimmedName,
            delta: product.quantity,
            branch: _branchIdFromLabel(product.branch),
          );
          if (!merged) {
            await InventoryService().addProduct(
              name: trimmedName,
              category: product.category,
              location: product.storageLocation,
              quantity: product.quantity,
              description: product.description,
              branch: _branchIdFromLabel(product.branch),
              addedBy: product.addedBy,
              skipDownstreamSync: true,
            );
          }
        } catch (_) {
          // Cross-module sync failures must never block the primary update.
        }

        return updated;
      }
    }

    final data = {
      ...product.toMap(),
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    };

    final docRef = await _col.add(data);
    final created = product.copyWith(
      productId: docRef.id,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );

    // Keep cache in sync instead of clearing it, so the list screen can
    // show the new item immediately without an extra round-trip.
    _cache?.insert(0, created);

    ActivityLogService.logAdd(
      module: 'New Products',
      itemName: product.productName.isEmpty ? 'New product' : product.productName,
      data: product.toActivityLogMap(),
    );

    await _createNotification(
      title: 'New Product Added',
      body: '${product.productName} was added by ${product.addedBy}.',
      productId: docRef.id,
    );

    // Automatically fan this item out to Inventory, Search Products,
    // Branch, Stock Management, and Fixed Assets/Consumables (auto
    // segregated) so it shows up everywhere without manual re-entry.
    try {
      await InventorySyncService.syncFromNewProductAdd(created);
    } catch (_) {
      // Cross-module sync failures must never block the primary add —
      // InventorySyncService already isolates + logs each module's own
      // failure internally.
    }

    // The Firestore add + activity log above already succeeded, so
    // it's safe to award XP exactly once for this creation. Best
    // effort: a gamification hiccup must never block the primary add.
    try {
      await GamificationService.recordProductAdded();
    } catch (_) {}

    return created;
  }

  // ── UPDATE ────────────────────────────────────────────────────────────
  static Future<void> updateNewProduct(
      String id, NewProduct before, NewProduct after) async {
    await _col.doc(id).update({
      ...after.toMap(),
      'updatedAt': FieldValue.serverTimestamp(),
    });

    clearCache();

    ActivityLogService.logEdit(
      module: 'New Products',
      itemName: after.productName.isEmpty ? id : after.productName,
      before: before.toActivityLogMap(),
      after: after.toActivityLogMap(),
    );

    // Status-change notifications.
    if (before.status != after.status) {
      if (after.status == 'Approved') {
        await _createNotification(
          title: 'Product Approved',
          body: '${after.productName} was approved${after.approvedBy.isEmpty ? '' : ' by ${after.approvedBy}'}.',
          productId: id,
        );
      } else if (after.status == 'Rejected') {
        await _createNotification(
          title: 'Product Rejected',
          body: '${after.productName} was rejected${after.approvedBy.isEmpty ? '' : ' by ${after.approvedBy}'}.',
          productId: id,
        );
      }
    }
  }

  // ── LIST OF WEBSITE tick (cheap single-field update, batched) ─────────
  static Future<void> setListedOnWebsite(List<String> ids, bool value) async {
    for (var i = 0; i < ids.length; i += 400) {
      final batch = FirebaseFirestore.instance.batch();
      for (final id in ids.skip(i).take(400)) {
        batch.update(_col.doc(id), {
          'listedOnWebsite': value,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }
      await batch.commit();
    }
    clearCache();
  }

  // ── DELETE ────────────────────────────────────────────────────────────
  static Future<void> deleteNewProduct(NewProduct product) async {
    await _col.doc(product.productId).delete();
    clearCache();

    ActivityLogService.logDelete(
      module: 'New Products',
      itemName: product.productName.isEmpty ? product.productId : product.productName,
      data: product.toActivityLogMap(),
    );

    // Mirror addNewProduct's fan-out: remove this item from Inventory,
    // Search Products, Branch, Stock Management, and Fixed Assets/
    // Consumables too, so a delete here doesn't leave stale copies
    // behind everywhere else.
    try {
      await InventorySyncService.syncFromNewProductDelete(product);
    } catch (_) {
      // Cross-module sync failures must never block the primary delete —
      // InventorySyncService already isolates + logs each module's own
      // failure internally.
    }
  }

  // ── BULK DELETE ───────────────────────────────────────────────────────
  // Deletes many New Products at once. The primary `new_products` docs go
  // in Firestore batches of 400 (fast, atomic per batch); the cross-module
  // clean-up (Inventory / Search Products / Branch / Stock / Fixed Assets /
  // Consumables) then runs a few products at a time, exactly like the
  // single [deleteNewProduct] does. One summary entry is written to the
  // activity log instead of hundreds of separate rows.
  static Future<int> deleteNewProducts(
      List<NewProduct> products, {
        void Function(int done, int total)? onProgress,
      }) async {
    if (products.isEmpty) return 0;
    final total = products.length;

    for (var i = 0; i < total; i += 400) {
      final batch = FirebaseFirestore.instance.batch();
      for (final p in products.skip(i).take(400)) {
        batch.delete(_col.doc(p.productId));
      }
      await batch.commit();
    }
    clearCache();

    final names = products
        .map((p) => p.productName.isEmpty ? p.productId : p.productName)
        .toList();
    ActivityLogService.logDelete(
      module: 'New Products',
      itemName: '$total products (bulk delete)',
      data: {
        'Count': total,
        'Products': names.take(50).join(', ') +
            (names.length > 50 ? ' …and ${names.length - 50} more' : ''),
      },
    );

    var done = 0;
    onProgress?.call(0, total);
    const concurrency = 4;
    for (var i = 0; i < total; i += concurrency) {
      await Future.wait(products.skip(i).take(concurrency).map((p) async {
        try {
          await InventorySyncService.syncFromNewProductDelete(p);
        } catch (_) {
          // Never let one failed clean-up stop the rest of the batch.
        }
        done++;
        onProgress?.call(done, total);
      }));
    }
    return total;
  }

  // ── NOTIFICATIONS ─────────────────────────────────────────────────────
  static Future<void> _createNotification({
    required String title,
    required String body,
    required String productId,
  }) async {
    try {
      await _notifications.add({
        'title': title,
        'body': body,
        'module': 'New Products',
        'referenceId': productId,
        'read': false,
        'createdAt': FieldValue.serverTimestamp(),
      });
    } catch (_) {
      // Notifications are best-effort — never block a save on this.
    }
  }

  // ── STOCK STATUS ──────────────────────────────────────────────────────
  /// These products are the branch's sale-stock: bought in, sold to
  /// customers, and reordered once quantity runs down to (or below) the
  /// configured [NewProduct.minimumStockLevel]. This classifies a single
  /// product's current stock position for the dashboard / list UI.
  static const String stockOutOfStock = 'Out of Stock';
  static const String stockLow = 'Low Stock';
  static const String stockIn = 'In Stock';

  /// Live stock value: uses the stored value when present (bulk import),
  /// otherwise quantity x purchase cost, so manually added products
  /// don't show ₹0.00 in reports.
  static double stockValueOf(NewProduct p) =>
      p.stockValue > 0 ? p.stockValue : p.quantity * p.purchaseCost;

  static String stockStatus(NewProduct p) {
    if (p.quantity <= 0) return stockOutOfStock;
    if (p.quantity <= p.minimumStockLevel) return stockLow;
    return stockIn;
  }

  // ── DASHBOARD STATISTICS ──────────────────────────────────────────────
  /// Computed client-side from whatever list the caller already has
  /// loaded (e.g. from [getNewProducts]) — no extra Firestore reads.
  ///
  /// These products are sale stock (bought in, sold to customers,
  /// restocked when quantity runs low/out) so the dashboard is built
  /// around stock position and branch split rather than an approval
  /// workflow.
  static Map<String, int> computeStats(List<NewProduct> products) {
    final now = DateTime.now();
    int addedThisMonth = 0;
    int inStock = 0;
    int lowStock = 0;
    int outOfStock = 0;
    int cdaAdmin = 0;
    int cdaOps = 0;

    for (final p in products) {
      switch (stockStatus(p)) {
        case stockOutOfStock:
          outOfStock++;
          break;
        case stockLow:
          lowStock++;
          break;
        default:
          inStock++;
      }

      if (p.branch == 'CDA Admin') {
        cdaAdmin++;
      } else if (p.branch == 'CDA Ops') {
        cdaOps++;
      }

      final created = p.createdAt;
      if (created != null &&
          created.year == now.year &&
          created.month == now.month) {
        addedThisMonth++;
      }
    }

    return {
      'total': products.length,
      'inStock': inStock,
      'lowStock': lowStock,
      'outOfStock': outOfStock,
      'cdaAdmin': cdaAdmin,
      'cdaOps': cdaOps,
      'addedThisMonth': addedThisMonth,
    };
  }
}