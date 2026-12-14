// lib/services/new_product_purchase_service.dart
//
// Links Purchases -> New Products (stock IN).
//
//  Save a purchase        -> every line item is added to New Products with
//                            the exact purchased quantity:
//                              • row picked from New Products  -> that
//                                product's quantity goes UP by the qty
//                              • row added with "Add Products" / a new
//                                typed name                    -> a new
//                                New Product is created with that qty
//                                (same name already there -> qty merged)
//  Edit a purchase        -> the old stock-in is rolled back first, then
//                            the new rows are applied again.
//  Delete a purchase      -> its stock-in is rolled back (a product that
//                            this purchase created and that now has 0 qty
//                            is removed).
//  Sale (invoice)         -> handled by NewProductSaleService: quantity
//                            goes DOWN and the product is removed from New
//                            Products when it reaches 0.
//
// Each applied line is stored in `new_product_purchases`
// (doc id = "<purchaseId>_<lineId>") so a rollback knows exactly what to
// undo.

import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:cda_inventory/models/invoice_line_item.dart';
import 'package:cda_inventory/models/new_product.dart';
import 'package:cda_inventory/models/purchase.dart';
import 'current_user_service.dart';
import 'inventory_service.dart';
import 'new_product_service.dart';

class NewProductPurchaseService {
  NewProductPurchaseService._();

  static final CollectionReference<Map<String, dynamic>> _records =
  FirebaseFirestore.instance.collection('new_product_purchases');
  static final CollectionReference<Map<String, dynamic>> _products =
  FirebaseFirestore.instance.collection('new_products');

  /// Purchase stores 'Branch 1' / 'Branch 2'; New Products uses labels.
  static String branchLabel(String raw) {
    final v = raw.trim().toLowerCase();
    if (v.contains('2') || v.contains('ops')) return 'CDA Ops';
    return 'CDA Admin';
  }

  static int _branchId(String label) =>
      label.toLowerCase().contains('ops') ? 2 : 1;

  static InvoiceLineItem _withProductId(InvoiceLineItem li, String? pid) =>
      InvoiceLineItem(
        id: li.id,
        description: li.description,
        hsnCode: li.hsnCode,
        skuCode: li.skuCode,
        quantity: li.quantity,
        unit: li.unit,
        unitPrice: li.unitPrice,
        discountPercent: li.discountPercent,
        taxPercent: li.taxPercent,
        newProductId: pid,
      );

  static String _unitFromPurchase(String unit, String fallback) {
    switch (unit.toUpperCase()) {
      case 'PCS':
        return 'Pcs';
      case 'BOX':
        return 'Box';
      case 'KG':
        return 'Kg';
      case 'GM':
        return 'Gram';
      case 'LITRE':
        return 'Litre';
      case 'METER':
        return 'Meter';
      case 'SET':
        return 'Set';
      default:
        return fallback;
    }
  }

  /// Adds every line of [purchase] to New Products and returns the line
  /// items with `newProductId` filled in (save them back on the purchase so
  /// an edit stays linked).
  ///
  /// [drafts] = product details typed in the "Add Products" popup, keyed by
  /// line-item id. Rows without a draft and without a link are created
  /// from the row itself (name, price, tax, unit, serial/HSN).
  static Future<List<InvoiceLineItem>> recordPurchase(
      Purchase purchase, {
        Map<String, NewProduct> drafts = const {},
      }) async {
    final purchaseId = purchase.id;
    if (purchaseId == null || purchaseId.isEmpty) return purchase.lineItems;

    // Remember which products THIS purchase created before (edit case) so
    // they keep that flag after re-applying.
    final previous = await _records
        .where('purchaseId', isEqualTo: purchaseId)
        .get();
    final createdBefore = <String>{
      for (final d in previous.docs)
        if (d.data()['created'] == true) (d.data()['productId'] ?? '').toString(),
    };

    await rollbackPurchase(purchaseId, deleteCreatedEmpty: false);

    final branch = branchLabel(purchase.branch);
    final vendor = purchase.displayVendorName;
    final user = CurrentUserService.nameSync;
    final out = <InvoiceLineItem>[];
    final usedProductIds = <String>{};

    for (final li in purchase.lineItems) {
      final name = li.description.trim();
      if (name.isEmpty || li.quantity <= 0) {
        out.add(li);
        continue;
      }

      String? productId = li.newProductId;
      bool created = false;

      // ── 1. Linked to an existing New Product -> quantity UP ────────────
      if (productId != null && productId.isNotEmpty) {
        final doc = await _products.doc(productId).get();
        if (doc.exists) {
          final cur = NewProduct.fromFirestore(doc);
          final newQty = cur.quantity + li.quantity;
          await doc.reference.update({
            'quantity': newQty,
            'availableQuantityForSale':
            cur.availableQuantityForSale + li.quantity,
            if (li.unitPrice > 0) 'purchaseCost': li.unitPrice,
            if (cur.stockValue > 0)
              'stockValue': cur.stockValue + li.quantity * li.unitPrice,
            if (vendor.isNotEmpty) 'vendorName': vendor,
            'status': NewProductService.stockIn,
            'updatedAt': FieldValue.serverTimestamp(),
          });
          try {
            await InventoryService.incrementQuantityByName(
              name: cur.productName,
              delta: li.quantity,
              branch: _branchId(cur.branch),
            );
          } catch (_) {}
          created = createdBefore.contains(productId);
        } else {
          productId = null; // was removed (sold out) -> create again below
        }
      }

      // ── 2. New item -> create it in New Products with this qty ─────────
      if (productId == null || productId.isEmpty) {
        final draft = drafts[li.id];
        final existing =
        await _products.where('productName', isEqualTo: name).get();
        final base = draft ??
            NewProduct(
              productId: '',
              productName: name,
              vendorName: vendor,
              purchaseDate: DateTime.now(),
              branch: branch,
              addedBy: user,
            );
        final product = base.copyWith(
          productName: name,
          quantity: li.quantity,
          availableQuantityForSale: li.quantity,
          purchaseCost: li.unitPrice,
          vendorName: vendor.isNotEmpty ? vendor : base.vendorName,
          purchaseDate: DateTime.now(),
          gstRate: base.gstRate > 0 ? base.gstRate : li.taxPercent,
          unit: _unitFromPurchase(li.unit, base.unit),
          itemHsn: base.itemHsn.isNotEmpty ? base.itemHsn : (li.hsnCode ?? ''),
          status: NewProductService.stockIn,
          addedBy: base.addedBy.isNotEmpty ? base.addedBy : user,
          remarks: 'Added from purchase ${purchase.invoiceNumber}',
        );
        final saved = await NewProductService.addNewProduct(product);
        productId = saved.productId;
        created = existing.docs.isEmpty;
      }

      usedProductIds.add(productId);

      await _records.doc('${purchaseId}_${li.id}').set({
        'purchaseId': purchaseId,
        'lineId': li.id,
        'productId': productId,
        'productName': name,
        'quantity': li.quantity,
        'unitPrice': li.unitPrice,
        'created': created,
        'billNo': purchase.invoiceNumber,
        'vendorName': vendor,
        'branch': branch,
        'purchasedAt': FieldValue.serverTimestamp(),
      });

      out.add(_withProductId(li, productId));
    }

    // Edit case: a product this purchase created earlier but that is no
    // longer on the bill and has 0 left -> remove it.
    for (final pid in createdBefore.difference(usedProductIds)) {
      if (pid.isEmpty) continue;
      final doc = await _products.doc(pid).get();
      if (!doc.exists) continue;
      final p = NewProduct.fromFirestore(doc);
      if (p.quantity <= 0) {
        try {
          await NewProductService.deleteNewProduct(p);
        } catch (_) {}
      }
    }

    NewProductService.clearCache();
    return out;
  }

  /// Takes back the stock that purchase [purchaseId] added.
  /// [deleteCreatedEmpty] -> a product this purchase created and that now
  /// has 0 qty is removed from New Products (used by Delete Purchase).
  static Future<void> rollbackPurchase(
      String purchaseId, {
        bool deleteCreatedEmpty = true,
      }) async {
    final snap =
    await _records.where('purchaseId', isEqualTo: purchaseId).get();
    if (snap.docs.isEmpty) return;

    for (final d in snap.docs) {
      final m = d.data();
      final pid = (m['productId'] ?? '').toString();
      final q = (m['quantity'] as num?)?.toInt() ?? 0;
      final created = m['created'] == true;

      if (pid.isNotEmpty && q > 0) {
        final doc = await _products.doc(pid).get();
        if (doc.exists) {
          final p = NewProduct.fromFirestore(doc);
          final left = p.quantity - q;
          if (left <= 0 && created && deleteCreatedEmpty) {
            try {
              await NewProductService.deleteNewProduct(p);
            } catch (_) {}
          } else {
            final avail = p.availableQuantityForSale - q;
            await doc.reference.update({
              'quantity': left < 0 ? 0 : left,
              'availableQuantityForSale': avail < 0 ? 0 : avail,
              'updatedAt': FieldValue.serverTimestamp(),
            });
            try {
              await InventoryService.incrementQuantityByName(
                name: p.productName,
                delta: -q,
                branch: _branchId(p.branch),
              );
            } catch (_) {}
          }
        }
        // Product already gone (sold out / deleted) -> nothing to undo.
      }
      await d.reference.delete();
    }
    NewProductService.clearCache();
  }
}
