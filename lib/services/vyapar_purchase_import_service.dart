// lib/services/vyapar_purchase_import_service.dart
//
// IMPORT a Vyapar "Purchase Report" Excel (Reports → Purchase → Excel in
// Vyapar) into this app's Purchases.
//
//   Sheet "Purchase Report" → one row per purchase bill
//   Sheet "Item Details"    → one row per item
//
// Vyapar leaves "Invoice No" empty on most purchase bills, so items are
// linked to their bill by Date + Party (+ Invoice No when there is one).
// When one party has 2+ bills on the same day, the items are handed out in
// file order until each bill's total is reached.
//
// Safe to run more than once — a bill is SKIPPED when the app already has
// a purchase on the same date, for the same party, with the same amount.
// History only: New Products stock is NOT changed by the import (or by
// "Clear & Import").

import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:cda_inventory/models/customer_details.dart';
import 'package:cda_inventory/models/invoice_line_item.dart';
import 'package:cda_inventory/models/new_product.dart';
import 'package:cda_inventory/models/purchase.dart';
import 'package:cda_inventory/services/excel_export_service.dart';
import 'package:cda_inventory/services/new_product_service.dart';
import 'package:cda_inventory/services/purchase_service.dart';
import 'package:cda_inventory/services/vyapar_sale_import_service.dart';

typedef _V = VyaparSaleImportService;

class VyPLine {
  final String name, code, description, unit;
  final double qty, unitPrice, discount, taxPercent, amount;
  const VyPLine({
    required this.name,
    required this.code,
    required this.description,
    required this.unit,
    required this.qty,
    required this.unitPrice,
    required this.discount,
    required this.taxPercent,
    required this.amount,
  });
}

class VyPBill {
  final DateTime date;
  final String billNo; // '' when Vyapar has none
  final String party, gstin, phone, rawPayment, status, description;
  final double total, paid, balance;
  List<VyPLine> lines = [];

  bool duplicate = false;
  String note = '';

  VyPBill({
    required this.date,
    required this.billNo,
    required this.party,
    required this.gstin,
    required this.phone,
    required this.rawPayment,
    required this.status,
    required this.description,
    required this.total,
    required this.paid,
    required this.balance,
  });
}

class VyPParseResult {
  final List<VyPBill> bills;
  final List<String> warnings;
  VyPParseResult(this.bills, this.warnings);

  List<Purchase> appOnly = [];
  int appInRange = 0;

  List<VyPBill> get toImport => bills.where((b) => !b.duplicate).toList();
  List<VyPBill> get duplicates => bills.where((b) => b.duplicate).toList();
  DateTime get firstDate => bills.first.date;
  DateTime get lastDate => bills.last.date;
}

class VyaparPurchaseImportService {
  static const String importedBy = VyaparSaleImportService.importedBy;

  static String _k(String s) => s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  static String _cell(List<String> row, List<String> cols, List<String> names) {
    for (final n in names) {
      final i = cols.indexOf(n);
      if (i >= 0) return i < row.length ? row[i].trim() : '';
    }
    return '';
  }

  /// "\" or "-" in Vyapar's Invoice No column means no number.
  static String _cleanNo(String s) => RegExp(r'[A-Za-z0-9]').hasMatch(s) ? s.trim() : '';

  // ── 1. PARSE ────────────────────────────────────────────────────────────
  static VyPParseResult parse(Uint8List bytes) {
    final book = _V.readSheets(bytes);
    List<List<String>>? sheet(String want) {
      for (final e in book.entries) {
        if (_V.normName(e.key) == _V.normName(want)) return e.value;
      }
      return null;
    }

    final warnings = <String>[];
    final billSheet = sheet('Purchase Report') ?? (book.isEmpty ? null : book.values.first);
    if (billSheet == null) throw const FormatException('This file has no "Purchase Report" sheet.');
    final hb = _V.headerRow(billSheet);
    if (hb == null) throw const FormatException('Header row ("Date", "Invoice No", …) not found.');

    // Bills, in file order, grouped by date|party|raw invoice no
    final bills = <VyPBill>[];
    final groups = <String, List<VyPBill>>{};
    for (final row in billSheet.skip(hb.$1 + 1)) {
      final c = hb.$2;
      final dateText = _cell(row, c, ['date']);
      final type = _cell(row, c, ['transaction type']).toLowerCase();
      if (dateText.isEmpty || !type.startsWith('purchase')) continue; // blank / total / other rows
      final date = _V.parseDate(dateText);
      if (date == null) {
        warnings.add('Date "$dateText" not understood — row skipped.');
        continue;
      }
      final rawNo = _cell(row, c, ['invoice no']);
      final party = _cell(row, c, ['party name']);
      final b = VyPBill(
        date: date,
        billNo: _cleanNo(rawNo),
        party: party,
        gstin: _cell(row, c, ['gstin']),
        phone: _cell(row, c, ['party phone no', 'party phone', 'phone']),
        rawPayment: _cell(row, c, ['payment type']),
        status: _cell(row, c, ['payment status', 'status']),
        description: _cell(row, c, ['description']),
        total: _V.parseNum(_cell(row, c, ['total amount'])),
        paid: _V.parseNum(_cell(row, c, ['received paid amount', 'paid amount'])),
        balance: _V.parseNum(_cell(row, c, ['balance due', 'balance'])),
      );
      bills.add(b);
      groups.putIfAbsent('${_V.dmy(date)}|${_k(party)}|${rawNo.trim()}', () => []).add(b);
    }

    // Items grouped the same way
    final itemSheet = sheet('Item Details');
    final items = <String, List<VyPLine>>{};
    if (itemSheet == null) {
      warnings.add('No "Item Details" sheet — bills are imported without items.');
    } else {
      final hi = _V.headerRow(itemSheet);
      if (hi != null) {
        final c = hi.$2;
        for (final row in itemSheet.skip(hi.$1 + 1)) {
          final name = _cell(row, c, ['item name']);
          final date = _V.parseDate(_cell(row, c, ['date']));
          final type = _cell(row, c, ['transaction type']).toLowerCase();
          if (name.isEmpty || date == null || !type.startsWith('purchase')) continue;
          final qty = _V.parseNum(_cell(row, c, ['quantity']));
          items
              .putIfAbsent(
              '${_V.dmy(date)}|${_k(_cell(row, c, ['party name']))}|${_cell(row, c, ['invoice no txn no', 'invoice no'])}',
                  () => [])
              .add(VyPLine(
            name: name,
            code: _cell(row, c, ['item code']),
            description: _cell(row, c, ['description']),
            unit: _cell(row, c, ['unit']),
            qty: qty == 0 ? 1 : qty,
            unitPrice: _V.parseNum(_cell(row, c, ['unitprice', 'unit price'])),
            discount: _V.parseNum(_cell(row, c, ['discount'])),
            taxPercent: _V.parseNum(_cell(row, c, ['tax percent'])),
            amount: _V.parseNum(_cell(row, c, ['amount'])),
          ));
        }
      }
    }

    // Hand the items to the bills
    groups.forEach((key, list) {
      final its = List<VyPLine>.of(items[key] ?? const []);
      if (list.length == 1) {
        list.first.lines = its;
        return;
      }
      var k = 0;
      final zero = <VyPBill>[];
      for (final b in list) {
        if (b.total.abs() < 0.005) {
          zero.add(b);
          continue;
        }
        var sum = 0.0;
        final mine = <VyPLine>[];
        while (k < its.length && (mine.isEmpty || sum < b.total - 0.5)) {
          sum += its[k].amount;
          mine.add(its[k]);
          k++;
        }
        b.lines = mine;
      }
      final rest = its.sublist(k);
      if (zero.isNotEmpty && rest.isNotEmpty) {
        final per = (rest.length / zero.length).ceil();
        for (var z = 0; z < zero.length; z++) {
          final from = z * per;
          if (from >= rest.length) break;
          zero[z].lines = rest.sublist(from, (from + per).clamp(0, rest.length));
        }
      } else if (rest.isNotEmpty && list.isNotEmpty) {
        list.last.lines = [...list.last.lines, ...rest];
      }
    });

    bills.sort((a, b) => a.date.compareTo(b.date));
    return VyPParseResult(bills, warnings);
  }

  // ── 2. COMPARE ──────────────────────────────────────────────────────────
  static String _party(Purchase p) => p.displayVendorName.trim();
  static DateTime? _dateOf(Purchase p) => _V.parseDate(p.purchaseDate) ?? p.createdAt;
  static String _dayAmount(DateTime d, double a) => '${d.year}-${d.month}-${d.day}|${a.round()}';
  static bool _inFile(VyPParseResult r, DateTime? d) {
    if (d == null || r.bills.isEmpty) return false;
    final day = DateTime(d.year, d.month, d.day);
    return !day.isBefore(r.firstDate) && !day.isAfter(r.lastDate);
  }

  static Future<void> analyze(VyPParseResult r) async {
    final all = await PurchaseService.getAllPurchases(forceRefresh: true);
    final sameDay = <String, List<Purchase>>{};
    for (final p in all) {
      final d = _dateOf(p);
      if (d != null) sameDay.putIfAbsent(_dayAmount(d, p.displayAmount), () => []).add(p);
    }
    final matched = <String>{};
    for (final b in r.bills) {
      b.duplicate = false;
      b.note = '';
      final cands = (sameDay[_dayAmount(b.date, b.total)] ?? const <Purchase>[])
          .where((p) => _V.samePerson(_party(p), b.party) && (p.id == null || !matched.contains(p.id)))
          .toList()
        ..sort((x, y) => (y.addedBy == importedBy ? 1 : 0).compareTo(x.addedBy == importedBy ? 1 : 0));
      final m = cands.isEmpty ? null : cands.first;
      if (m != null) {
        if (m.id != null) matched.add(m.id!);
        b.duplicate = true;
        b.note = m.addedBy == importedBy
            ? 'Already imported'
            : 'Already in app (${_party(m)}${m.invoiceNumber.isEmpty ? '' : ', bill ${m.invoiceNumber}'})';
      }
    }
    r.appOnly = all
        .where((p) =>
    _inFile(r, _dateOf(p)) &&
        p.addedBy != importedBy &&
        !(p.description ?? '').startsWith('Imported from Vyapar') &&
        (p.id == null || !matched.contains(p.id)))
        .toList()
      ..sort((a, b) => (_dateOf(a) ?? DateTime(2000)).compareTo(_dateOf(b) ?? DateTime(2000)));
    r.appInRange = all.where((p) => _inFile(r, _dateOf(p))).length;
  }

  // ── CLEAR (for "Clear & Import") ───────────────────────────────────────
  /// Deletes every purchase dated inside the file's period after
  /// downloading a JSON backup. Stock is NOT rolled back.
  static Future<int> clearPeriod(VyPParseResult r) async {
    final db = FirebaseFirestore.instance;
    final snap = await db.collection('purchases').get();
    final del = snap.docs.where((d) {
      final m = d.data();
      final at = m['created_at'];
      return _inFile(r, _V.parseDate(m['purchase_date']?.toString() ?? '') ?? (at is Timestamp ? at.toDate() : null));
    }).toList();
    if (del.isEmpty) return 0;

    Object? plain(Object? v) {
      if (v is Timestamp) return v.toDate().toIso8601String();
      if (v is Map) return v.map((k, e) => MapEntry(k.toString(), plain(e)));
      if (v is List) return v.map(plain).toList();
      if (v is num || v is String || v is bool || v == null) return v;
      return v.toString();
    }

    final backup = {
      'backup_of': 'Purchases deleted before Vyapar re-import',
      'period': '${_V.dmy(r.firstDate)} to ${_V.dmy(r.lastDate)}',
      'taken_at': DateTime.now().toIso8601String(),
      'purchases': [
        for (final d in del)
          <String, Object?>{'id': d.id, for (final e in d.data().entries) e.key: plain(e.value)},
      ],
    };
    final now = DateTime.now();
    await ExcelExportService.download(
      utf8.encode(const JsonEncoder.withIndent(' ').convert(backup)),
      'Purchases_backup_before_Vyapar_import_${_V.dmy(now)}_${now.hour}${now.minute.toString().padLeft(2, '0')}.json',
    );

    var batch = db.batch();
    var n = 0;
    for (final d in del) {
      batch.delete(d.reference);
      if (++n % 400 == 0) {
        await batch.commit();
        batch = db.batch();
      }
    }
    await batch.commit();
    PurchaseService.clearCache();
    return del.length;
  }

  // ── 3. WRITE ────────────────────────────────────────────────────────────
  static Future<int> importBills(
      List<VyPBill> bills, {
        required String branch,
        void Function(int done, int total)? onProgress,
      }) async {
    final db = FirebaseFirestore.instance;
    final col = db.collection('purchases');
    final products = await NewProductService.getNewProducts(forceRefresh: true);
    final byCode = <String, NewProduct>{};
    final byName = <String, NewProduct>{};
    for (final p in products) {
      if (p.productCode.trim().isNotEmpty) byCode[_k(p.productCode)] = p;
      byName.putIfAbsent(_k(p.productName), () => p);
    }

    var batch = db.batch();
    var inBatch = 0, done = 0;
    for (final b in bills) {
      final p = _toPurchase(b, branch, byCode, byName);
      final data = p.toFirestore()
        ..['created_at'] = Timestamp.fromDate(b.date)
        ..['import_source'] = 'Vyapar'
        ..['paid_amount'] = b.paid
        ..['balance_due'] = b.balance
        ..['payment_status'] = b.status;
      batch.set(col.doc(), data);
      inBatch++;
      done++;
      if (inBatch >= 300) {
        await batch.commit();
        batch = db.batch();
        inBatch = 0;
      }
      onProgress?.call(done, bills.length);
    }
    if (inBatch > 0) await batch.commit();
    PurchaseService.clearCache();
    return done;
  }

  static Purchase _toPurchase(
      VyPBill b, String branch, Map<String, NewProduct> byCode, Map<String, NewProduct> byName) {
    final (mode, payNote) = _V.payment(b.rawPayment);
    final items = <InvoiceLineItem>[];
    var n = 0;
    final tag = '${b.date.millisecondsSinceEpoch}';
    for (final l in b.lines) {
      n++;
      final qty = l.qty.round() == 0 ? 1 : l.qty.round();
      final price = (l.qty - qty).abs() > 0.0001 ? l.unitPrice * l.qty / qty : l.unitPrice;
      final gross = qty * price;
      final np = (l.code.isNotEmpty ? byCode[_k(l.code)] : null) ?? byName[_k(l.name)];
      items.add(InvoiceLineItem(
        id: 'vyp${tag}_$n',
        description: l.description.isEmpty ? l.name : '${l.name} - ${l.description}',
        skuCode: l.code.isEmpty ? null : l.code,
        quantity: qty,
        unit: l.unit.isEmpty ? 'NONE' : l.unit.toUpperCase(),
        unitPrice: price,
        discountPercent: gross > 0 ? l.discount / gross * 100 : 0,
        taxPercent: l.taxPercent,
        newProductId: np?.productId,
      ));
    }

    // Make the app total exactly the Vyapar total.
    final itemsTotal = items.fold<double>(0, (s, li) => s + li.lineTotal);
    var shipping = 0.0;
    var roundOff = false;
    if (items.isNotEmpty) {
      final diff = b.total - itemsTotal;
      if (diff.abs() <= 0.009) {
        // exact
      } else if (diff.abs() < 1 && itemsTotal.roundToDouble() == b.total) {
        roundOff = true;
      } else if (diff > 0) {
        shipping = double.parse(diff.toStringAsFixed(2));
      } else {
        items.add(InvoiceLineItem(
          id: 'vyp${tag}_adj',
          description: 'Discount / Round off',
          quantity: 1,
          unitPrice: double.parse(diff.toStringAsFixed(2)),
        ));
      }
    }

    final party = b.party.trim().isEmpty
        ? null
        : CustomerDetails(
      name: b.party.trim(),
      phone: b.phone.trim().isEmpty ? null : b.phone.trim(),
      gstin: b.gstin.trim().isEmpty ? null : b.gstin.trim(),
    );
    final notes = [
      'Imported from Vyapar${b.billNo.isEmpty ? '' : ' (bill ${b.billNo})'}',
      if (payNote.isNotEmpty) payNote,
      if (shipping > 0) 'Other charges / shipping: ${shipping.toStringAsFixed(2)}',
      if (b.balance > 0.009) 'Balance due in Vyapar: ${b.balance.toStringAsFixed(2)}',
      if (b.description.isNotEmpty) b.description,
    ].join('\n');

    return Purchase(
      productName: items.isEmpty ? 'Purchase' : (items.length == 1 ? items.first.description : '${items.length} items'),
      vendorName: b.party,
      quantity: items.isEmpty ? 1 : items.fold(0, (s, li) => s + li.quantity),
      cost: items.isEmpty ? b.total : 0,
      invoiceNumber: b.billNo,
      branch: branch,
      purchaseDate: _V.dmy(b.date),
      addedBy: importedBy,
      createdAt: b.date,
      lineItems: items,
      party: party,
      partyPhone: party?.phone,
      paymentType: mode,
      shipping: shipping,
      roundOffEnabled: roundOff,
      termsTitle: 'Purchase Bill',
      description: notes,
    );
  }
}
