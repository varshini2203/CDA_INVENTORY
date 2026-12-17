// lib/services/vyapar_sale_import_service.dart
//
// IMPORT a Vyapar "Sale Report" Excel (Reports → Sale → Excel in Vyapar)
// into this app.
//
//   Sheet "Sale Report"   → one row per bill (Sale / Sale[Cancelled] /
//                           Credit Note) with total, payment type, received,
//                           balance, status, description
//   Sheet "Item Details"  → one row per item of each bill
//
// What gets written
//   • Sale            → `invoices` (line items, payment, balance, status)
//   • Sale[Cancelled] → `invoices` with status 'Cancelled' (not counted)
//   • Credit Note     → `sale_returns` (reference "CN-<no>")
//
// Safe to run more than once — a bill is SKIPPED when the app already has
//   • the same invoice number, or
//   • a sale on the same date for the same party with the same amount
//     (the same sale typed into both Vyapar and this app).
//
// History only: New Products stock is NOT changed by the import.
//
// The file is read with a small built-in .xlsx reader (the `excel` package
// fails on some Vyapar exports), so every sheet is read by its name.

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart' show ZipDecoder;
import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:cda_inventory/models/customer_details.dart';
import 'package:cda_inventory/models/invoice.dart';
import 'package:cda_inventory/models/invoice_line_item.dart';
import 'package:cda_inventory/models/new_product.dart';
import 'package:cda_inventory/models/payment_record.dart';
import 'package:cda_inventory/models/sale_return.dart';
import 'package:cda_inventory/services/customer_service.dart';
import 'package:cda_inventory/services/excel_export_service.dart';
import 'package:cda_inventory/services/invoice_service.dart';
import 'package:cda_inventory/services/new_product_service.dart';
import 'package:cda_inventory/services/sale_return_service.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  Parsed rows
// ═══════════════════════════════════════════════════════════════════════════
enum VyBillType { sale, cancelled, creditNote }

class VyLine {
  final String name;
  final String code;
  final String hsn;
  final String description;
  final double qty;
  final String unit;
  final double unitPrice;
  final double discount; // amount
  final double taxPercent;
  final double amount;

  const VyLine({
    required this.name,
    required this.code,
    required this.hsn,
    required this.description,
    required this.qty,
    required this.unit,
    required this.unitPrice,
    required this.discount,
    required this.taxPercent,
    required this.amount,
  });
}

class VyBill {
  final VyBillType type;
  final String invoiceNo;
  final DateTime date;
  final String party;
  final String gstin;
  final String phone;
  final double total;
  final String rawPayment;
  final double received;
  final double balance;
  final String status; // Paid / Unpaid / Partial / Cancelled
  final String description;
  final List<VyLine> lines;

  /// Filled by [VyaparSaleImportService.analyze].
  VyCheck check = VyCheck.newBill;
  String checkNote = '';

  VyBill({
    required this.type,
    required this.invoiceNo,
    required this.date,
    required this.party,
    required this.gstin,
    required this.phone,
    required this.total,
    required this.rawPayment,
    required this.received,
    required this.balance,
    required this.status,
    required this.description,
    required this.lines,
  });

  String get typeLabel => switch (type) {
    VyBillType.sale => 'Sale',
    VyBillType.cancelled => 'Sale [Cancelled]',
    VyBillType.creditNote => 'Credit Note',
  };
}

enum VyCheck { newBill, duplicate, numberUsed }

class VyParseResult {
  final List<VyBill> bills;
  final List<String> warnings;
  VyParseResult(this.bills, this.warnings);

  /// Filled by analyze: sales in the app (same dates as the file) that are
  /// NOT in this Vyapar file — the reason app totals can be higher.
  List<Invoice> appOnly = [];

  /// Filled by analyze: what "Clear & Import" would delete (same period).
  int appInvoicesInRange = 0;
  int appReturnsInRange = 0;

  DateTime get firstDate => bills.first.date;
  DateTime get lastDate => bills.last.date;

  int count(VyBillType t) => bills.where((b) => b.type == t).length;
  List<VyBill> get toImport => bills.where((b) => b.check == VyCheck.newBill).toList();
  List<VyBill> get duplicates => bills.where((b) => b.check == VyCheck.duplicate).toList();
  List<VyBill> get numberUsed => bills.where((b) => b.check == VyCheck.numberUsed).toList();
}

class VyImportResult {
  final int sales;
  final int cancelled;
  final int creditNotes;
  final int customers;
  const VyImportResult(this.sales, this.cancelled, this.creditNotes, this.customers);
}

// ═══════════════════════════════════════════════════════════════════════════
//  Service
// ═══════════════════════════════════════════════════════════════════════════
class VyaparSaleImportService {
  static const String importedBy = 'Vyapar Import';

  // ── Payment type: Vyapar name → this app's payment mode ────────────────
  /// Returns (app mode, note). The note keeps Vyapar's original text when it
  /// is not a plain account name, e.g. "Axis Bank (PAYMENT DATE 29/10/2026)"
  /// or "JP indian".
  static (String, String) mapPayment(String raw) {
    final t = raw.trim();
    final l = t.toLowerCase();
    String mode;
    if (l.contains('card machine')) {
      mode = 'Axis Card Machine';
    } else if (l.contains('razorpay') || l.contains('razor pay')) {
      mode = 'Indian Razor Pay';
    } else if (l.contains('axis')) {
      mode = 'Axis Bank';
    } else if (l.contains('hdfc')) {
      mode = 'JP HDFC';
    } else if (l.contains('indian')) {
      mode = 'Indian Bank';
    } else {
      mode = 'Cash';
    }
    const plain = {
      'cash',
      'axis bank',
      'axis bank card machine',
      'indian bank',
      'indian bank - razorpay',
      'razorpay account (indian bank)',
      'jp hdfc',
    };
    final note = (t.isEmpty || plain.contains(l)) ? '' : 'Vyapar payment type: $t';
    return (mode, note);
  }

  // ── 1. PARSE ────────────────────────────────────────────────────────────
  static VyParseResult parse(Uint8List bytes) {
    final book = _readXlsx(bytes);
    List<List<String>>? sheet(String want) {
      for (final e in book.entries) {
        if (_norm(e.key) == _norm(want)) return e.value;
      }
      return null;
    }

    final warnings = <String>[];
    final saleSheet = sheet('Sale Report') ?? (book.isEmpty ? null : book.values.first);
    if (saleSheet == null) {
      throw const FormatException('This file has no "Sale Report" sheet.');
    }
    final itemSheet = sheet('Item Details');
    if (itemSheet == null) {
      warnings.add('No "Item Details" sheet — bills are imported without items.');
    }

    // Item lines grouped by "<type>|<invoice no>"
    final linesByBill = <String, List<VyLine>>{};
    if (itemSheet != null) {
      final h = _header(itemSheet);
      if (h != null) {
        final c = h.$2;
        for (final row in itemSheet.skip(h.$1 + 1)) {
          final no = _cell(row, c.idx(['invoice no txn no', 'invoice no']));
          final name = _cell(row, c.idx(['item name']));
          if (no.isEmpty || name.isEmpty) continue;
          final type = _billType(_cell(row, c.idx(['transaction type'])));
          if (type == null) continue;
          final qty = _num(_cell(row, c.idx(['quantity'])));
          final price = _num(_cell(row, c.idx(['unitprice', 'unit price'])));
          final amount = _num(_cell(row, c.idx(['amount'])));
          linesByBill.putIfAbsent('${type.name}|$no', () => []).add(VyLine(
            name: name,
            code: _cell(row, c.idx(['item code'])),
            hsn: _cell(row, c.idx(['hsn sac'])),
            description: _cell(row, c.idx(['description'])),
            qty: qty == 0 ? 1 : qty,
            unit: _cell(row, c.idx(['unit'])),
            unitPrice: price,
            discount: _num(_cell(row, c.idx(['discount']))),
            taxPercent: _num(_cell(row, c.idx(['tax percent']))),
            amount: amount,
          ));
        }
      }
    }

    final h = _header(saleSheet);
    if (h == null) {
      throw const FormatException('Header row ("Date", "Invoice No", …) not found in "Sale Report".');
    }
    final c = h.$2;
    final bills = <VyBill>[];
    for (final row in saleSheet.skip(h.$1 + 1)) {
      final dateText = _cell(row, c.idx(['date']));
      final no = _cell(row, c.idx(['invoice no']));
      if (no.isEmpty || dateText.isEmpty) continue; // blank / total rows
      final date = _date(dateText);
      if (date == null) {
        warnings.add('Invoice $no: date "$dateText" not understood — skipped.');
        continue;
      }
      final type = _billType(_cell(row, c.idx(['transaction type'])));
      if (type == null) continue;
      bills.add(VyBill(
        type: type,
        invoiceNo: no,
        date: date,
        party: _cell(row, c.idx(['party name'])),
        gstin: _cell(row, c.idx(['gstin'])),
        phone: _cell(row, c.idx(['party phone no', 'party phone', 'phone'])),
        total: _num(_cell(row, c.idx(['total amount']))),
        rawPayment: _cell(row, c.idx(['payment type'])),
        received: _num(_cell(row, c.idx(['received paid amount', 'received']))),
        balance: _num(_cell(row, c.idx(['balance due', 'balance']))),
        status: _cell(row, c.idx(['payment status', 'status'])),
        description: _cell(row, c.idx(['description'])),
        lines: type == VyBillType.cancelled ? const [] : (linesByBill['${type.name}|$no'] ?? const []),
      ));
    }
    bills.sort((a, b) => a.date.compareTo(b.date));
    return VyParseResult(bills, warnings);
  }

  // ── 2. COMPARE with what the app already has ────────────────────────────
  static Future<void> analyze(VyParseResult r) async {
    final invoices = await InvoiceService().fetchInvoices(forceRefresh: true);
    final returns = await SaleReturnService.getAllSaleReturns(forceRefresh: true);

    final byNo = <String, Invoice>{};
    // date|amount → invoices of that day with that amount
    final sameDay = <String, List<Invoice>>{};
    for (final i in invoices) {
      byNo[_normNo(i.invoiceNo)] = i;
      final d = i.purchaseDateTime;
      if (d != null) sameDay.putIfAbsent(_dayAmount(d, i.displayAmount), () => []).add(i);
    }
    final returnRefs = returns.map((x) => x.referenceInvoice.trim().toLowerCase()).toSet();

    final matched = <String>{};
    for (final b in r.bills) {
      b.check = VyCheck.newBill;
      b.checkNote = '';
      if (b.type == VyBillType.creditNote) {
        if (returnRefs.contains(_creditRef(b).toLowerCase())) {
          b.check = VyCheck.duplicate;
          b.checkNote = 'Already imported';
        }
        continue;
      }
      if (b.type == VyBillType.sale) {
        // Prefer the copy imported earlier, so a second (typed-in) copy of
        // the same sale still shows up in "In app, not in Vyapar".
        final cands = (sameDay[_dayAmount(b.date, b.total)] ?? const <Invoice>[])
            .where((i) => _samePerson(_partyOf(i), b.party) && (i.id == null || !matched.contains(i.id)))
            .toList()
          ..sort((x, y) => (y.addedBy == importedBy ? 1 : 0).compareTo(x.addedBy == importedBy ? 1 : 0));
        final match = cands.firstOrNull;
        if (match != null) {
          if (match.id != null) matched.add(match.id!);
          b.check = VyCheck.duplicate;
          b.checkNote = 'Already in app as invoice ${match.invoiceNo} (${_partyOf(match)})';
          continue;
        }
      }
      final existing = byNo[_normNo(b.invoiceNo)];
      if (existing != null) {
        final same = _samePerson(_partyOf(existing), b.party);
        if (same && existing.id != null) matched.add(existing.id!);
        b.check = same ? VyCheck.duplicate : VyCheck.numberUsed;
        b.checkNote = same
            ? 'Already imported'
            : 'Invoice no ${b.invoiceNo} is already used for ${_partyOf(existing)}';
      }
    }
    _findAppOnly(r, invoices, matched);
    if (r.bills.isNotEmpty) {
      r.appInvoicesInRange = invoices.where((i) => _inFile(r, i.purchaseDateTime ?? i.addedAt)).length;
      r.appReturnsInRange = returns.where((x) => _inFile(r, _date(x.returnDate) ?? x.createdAt)).length;
    }
  }

  static bool _inFile(VyParseResult r, DateTime? d) {
    if (d == null) return false;
    final day = DateTime(d.year, d.month, d.day);
    return !day.isBefore(r.firstDate) && !day.isAfter(r.lastDate);
  }

  // ── CLEAR (for "Clear & Import") ───────────────────────────────────────
  /// Deletes every sale invoice and sale return dated inside the Vyapar
  /// file's period, after downloading a JSON backup of them.
  /// New Products stock is NOT given back (the sales really happened and
  /// are imported again from Vyapar right after).
  /// Returns (invoices deleted, returns deleted).
  static Future<(int, int)> clearPeriod(VyParseResult r) async {
    final db = FirebaseFirestore.instance;
    final inv = await db.collection('invoices').get();
    final ret = await db.collection('sale_returns').get();

    final delInv = inv.docs.where((d) {
      final m = d.data();
      final at = m['added_at'];
      return _inFile(r, _date(m['purchase_date']?.toString() ?? '') ?? (at is Timestamp ? at.toDate() : null));
    }).toList();
    final delRet = ret.docs.where((d) {
      final m = d.data();
      final at = m['created_at'];
      return _inFile(r, _date(m['return_date']?.toString() ?? '') ?? (at is Timestamp ? at.toDate() : null));
    }).toList();
    if (delInv.isEmpty && delRet.isEmpty) return (0, 0);

    // 1. Backup first — nothing is deleted if the backup fails.
    Object? plain(Object? v) {
      if (v is Timestamp) return v.toDate().toIso8601String();
      if (v is Map) return v.map((k, e) => MapEntry(k.toString(), plain(e)));
      if (v is List) return v.map(plain).toList();
      if (v is num || v is String || v is bool || v == null) return v;
      return v.toString();
    }

    Map<String, Object?> doc(QueryDocumentSnapshot<Map<String, dynamic>> d) => {
      'id': d.id,
      for (final e in d.data().entries) e.key: plain(e.value),
    };

    final backup = {
      'backup_of': 'Sale invoices and sale returns deleted before Vyapar re-import',
      'period': '${_dmy(r.firstDate)} to ${_dmy(r.lastDate)}',
      'taken_at': DateTime.now().toIso8601String(),
      'invoices': [for (final d in delInv) doc(d)],
      'sale_returns': [for (final d in delRet) doc(d)],
    };
    final now = DateTime.now();
    await ExcelExportService.download(
      utf8.encode(const JsonEncoder.withIndent(' ').convert(backup)),
      'Sales_backup_before_Vyapar_import_${_dmy(now)}_${now.hour}${now.minute.toString().padLeft(2, '0')}.json',
    );

    // 2. Delete in batches.
    var batch = db.batch();
    var n = 0;
    for (final d in [...delInv, ...delRet]) {
      batch.delete(d.reference);
      if (++n % 400 == 0) {
        await batch.commit();
        batch = db.batch();
      }
    }
    await batch.commit();
    InvoiceService.clearCache();
    SaleReturnService.clearCache();
    return (delInv.length, delRet.length);
  }

  static void _findAppOnly(VyParseResult r, List<Invoice> invoices, Set<String> matched) {
    if (r.bills.isEmpty) return;
    final first = r.bills.first.date, last = r.bills.last.date;
    r.appOnly = invoices.where((i) {
      final d = i.purchaseDateTime ?? i.addedAt;
      if (d == null) return false;
      final day = DateTime(d.year, d.month, d.day);
      if (day.isBefore(first) || day.isAfter(last)) return false;
      if (i.status == 'Cancelled') return false;
      if (i.addedBy == importedBy || (i.notes ?? '').startsWith('Imported from Vyapar')) return false;
      return i.id == null || !matched.contains(i.id);
    }).toList()
      ..sort((a, b) => (a.purchaseDateTime ?? DateTime(2000)).compareTo(b.purchaseDateTime ?? DateTime(2000)));
  }

  // ── 3. WRITE ────────────────────────────────────────────────────────────
  static Future<VyImportResult> importBills(
      List<VyBill> bills, {
        required String branch,
        bool saveCustomers = true,
        void Function(int done, int total)? onProgress,
      }) async {
    final db = FirebaseFirestore.instance;
    final invCol = db.collection('invoices');
    final retCol = db.collection('sale_returns');

    // Link items to New Products (by code, then by name) — for category /
    // profit reports. Stock is NOT touched.
    final products = await NewProductService.getNewProducts(forceRefresh: true);
    final byCode = <String, NewProduct>{};
    final byName = <String, NewProduct>{};
    for (final p in products) {
      if (p.productCode.trim().isNotEmpty) byCode[_k(p.productCode)] = p;
      byName.putIfAbsent(_k(p.productName), () => p);
    }

    var sales = 0, cancelled = 0, credits = 0;
    var batch = db.batch();
    var inBatch = 0;
    var done = 0;
    final customers = <String, CustomerDetails>{};

    for (final b in bills) {
      final customer = b.party.trim().isEmpty
          ? null
          : CustomerDetails(
        name: b.party.trim(),
        phone: b.phone.trim().isEmpty ? null : b.phone.trim(),
        gstin: b.gstin.trim().isEmpty ? null : b.gstin.trim(),
      );
      if (customer != null) {
        customers[customer.phoneKey.isNotEmpty ? customer.phoneKey : customer.nameKey] = customer;
      }

      if (b.type == VyBillType.creditNote) {
        final qty = b.lines.fold<double>(0, (s, l) => s + l.qty).round();
        final data = SaleReturn(
          productName: b.lines.isEmpty ? 'Credit Note ${b.invoiceNo}' : b.lines.map((l) => l.name).join(', '),
          customerName: b.party,
          quantity: qty == 0 ? 1 : qty,
          amount: b.total,
          reason: [
            'Credit Note (imported from Vyapar)',
            if (b.description.isNotEmpty) b.description,
            if (b.balance > 0.01) 'Balance to pay: ${b.balance.toStringAsFixed(2)}',
          ].join(' · '),
          referenceInvoice: _creditRef(b),
          branch: branch,
          returnDate: _dmy(b.date),
        ).toFirestore()
          ..['created_at'] = Timestamp.fromDate(b.date)
          ..['import_source'] = 'Vyapar';
        batch.set(retCol.doc(), data);
        credits++;
      } else {
        final inv = _toInvoice(b, branch, customer, byCode, byName);
        final data = inv.toFirestore()
          ..['created_at'] = Timestamp.fromDate(b.date)
          ..['import_source'] = 'Vyapar';
        batch.set(invCol.doc(), data);
        if (b.type == VyBillType.cancelled) {
          cancelled++;
        } else {
          sales++;
        }
      }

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

    InvoiceService.clearCache();
    SaleReturnService.clearCache();

    var savedCustomers = 0;
    if (saveCustomers) {
      for (final c in customers.values) {
        try {
          await CustomerService.upsertFromTransaction(c);
          savedCustomers++;
        } catch (_) {}
      }
    }
    return VyImportResult(sales, cancelled, credits, savedCustomers);
  }

  static Invoice _toInvoice(
      VyBill b,
      String branch,
      CustomerDetails? customer,
      Map<String, NewProduct> byCode,
      Map<String, NewProduct> byName,
      ) {
    final (mode, payNote) = mapPayment(b.rawPayment);
    final items = <InvoiceLineItem>[];
    var n = 0;
    for (final l in b.lines) {
      n++;
      final qty = l.qty.round() == 0 ? 1 : l.qty.round();
      // Quantity is whole units in this app; keep the line amount right
      // when Vyapar had a fraction (e.g. 0.5).
      final price = (l.qty - qty).abs() > 0.0001 ? l.unitPrice * l.qty / qty : l.unitPrice;
      final gross = qty * price;
      final discPct = gross > 0 ? (l.discount / gross * 100) : 0.0;
      final np = (l.code.isNotEmpty ? byCode[_k(l.code)] : null) ?? byName[_k(l.name)];
      items.add(InvoiceLineItem(
        id: 'vy${b.invoiceNo}_$n',
        description: l.description.isEmpty ? l.name : '${l.name} - ${l.description}',
        skuCode: l.code.isEmpty ? null : l.code,
        quantity: qty,
        unit: l.unit.isEmpty ? 'NONE' : l.unit.toUpperCase(),
        unitPrice: price,
        discountPercent: discPct,
        taxPercent: l.taxPercent,
        newProductId: np?.productId,
      ));
    }

    final cancelled = b.type == VyBillType.cancelled;
    final total = cancelled ? 0.0 : b.total;
    final itemsTotal = items.fold<double>(0, (s, li) => s + li.lineTotal);
    var shipping = 0.0;
    if (items.isNotEmpty) {
      // Vyapar total can include shipping / other charges / round off that
      // are not on the item rows. Keep the bill total exactly the same.
      final diff = total - itemsTotal;
      if (diff > 0.009) {
        shipping = double.parse(diff.toStringAsFixed(2));
      } else if (diff < -0.009) {
        items.add(InvoiceLineItem(
          id: 'vy${b.invoiceNo}_adj',
          description: 'Discount / Round off',
          quantity: 1,
          unitPrice: double.parse(diff.toStringAsFixed(2)),
        ));
      }
    }

    final payments = <PaymentRecord>[
      if (!cancelled && b.received > 0.009)
        PaymentRecord(
          id: 'vy${b.invoiceNo}_pay',
          amount: b.received,
          date: b.date,
          method: mode,
          notes: 'Imported from Vyapar',
        ),
    ];

    final notes = [
      'Imported from Vyapar (invoice ${b.invoiceNo})',
      if (payNote.isNotEmpty) payNote,
      if (shipping > 0) 'Other charges / shipping: ${shipping.toStringAsFixed(2)}',
      if (b.description.isNotEmpty) b.description,
    ].join('\n');

    final balance = total - b.received;
    return Invoice(
      invoiceNo: b.invoiceNo,
      productName: items.isEmpty ? (cancelled ? 'Cancelled sale' : 'Sale') : '',
      vendorName: b.party,
      quantity: items.isEmpty ? 1 : 0,
      amount: items.isEmpty ? total : 0,
      purchaseDate: _dmy(b.date),
      status: cancelled ? 'Cancelled' : (balance <= 0.01 ? 'Paid' : 'Pending'),
      notes: notes,
      lineItems: items,
      customer: customer,
      payments: payments,
      addedBy: importedBy,
      addedAt: b.date,
      branch: branch,
      paymentMode: mode,
      shipping: shipping,
      termsTitle: 'Sale Invoice',
    );
  }

  // ── Shared with the Purchase import (VyaparPurchaseImportService) ─────
  static Map<String, List<List<String>>> readSheets(Uint8List bytes) => _readXlsx(bytes);
  static (int, List<String>)? headerRow(List<List<String>> rows) {
    final h = _header(rows);
    return h == null ? null : (h.$1, h.$2.names);
  }
  static DateTime? parseDate(String s) => _date(s);
  static double parseNum(String s) => _num(s);
  static String normName(String s) => _norm(s);
  static bool samePerson(String a, String b) => _samePerson(a, b);
  static String dmy(DateTime d) => _dmy(d);
  static (String, String) payment(String raw) => mapPayment(raw);

  // ═════════════════════════════════════════════════════════════════════
  //  Helpers
  // ═════════════════════════════════════════════════════════════════════
  static String _k(String s) => s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  static String _norm(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
  static String _normNo(String s) {
    final t = s.trim();
    final n = int.tryParse(t);
    return n != null ? '$n' : t.toLowerCase();
  }

  static String _partyOf(Invoice i) {
    final c = i.customer?.name.trim() ?? '';
    return c.isNotEmpty ? c : i.vendorName.trim();
  }

  static String _dayAmount(DateTime d, double amount) =>
      '${d.year}-${d.month}-${d.day}|${amount.round()}';

  /// Letters only, lower case, double letters made single —
  /// "MOHAMMED ARIEF" ≈ "Mohammed Arieff", "Akaash" ≈ "Akash".
  static String _loose(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z ]'), '')
      .replaceAllMapped(RegExp(r'([a-z])\1+'), (m) => m.group(1)!)
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  /// Same party when the names match loosely, or the first names match
  /// (same day + same amount is already required by the caller).
  static bool _samePerson(String a, String b) {
    final x = _loose(a), y = _loose(b);
    if (x.isEmpty || y.isEmpty) return x == y;
    if (x == y || x.replaceAll(' ', '') == y.replaceAll(' ', '')) return true;
    return x.split(' ').first == y.split(' ').first;
  }

  static String _creditRef(VyBill b) => 'CN-${b.invoiceNo}';

  static String _dmy(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';

  static VyBillType? _billType(String raw) {
    final t = raw.toLowerCase().replaceAll(' ', '');
    if (t.contains('creditnote')) return VyBillType.creditNote;
    if (t.startsWith('sale') && t.contains('cancel')) return VyBillType.cancelled;
    if (t.startsWith('sale')) return VyBillType.sale;
    return null; // other transaction types are ignored
  }

  static double _num(String s) {
    final t = s.replaceAll(RegExp(r'[^0-9.\-]'), '');
    return double.tryParse(t) ?? 0;
  }

  /// dd/MM/yyyy, dd-MM-yyyy, yyyy-MM-dd, or an Excel serial day number.
  static DateTime? _date(String s) {
    final t = s.trim();
    final serial = double.tryParse(t);
    if (serial != null && serial > 20000 && serial < 80000) {
      return DateTime(1899, 12, 30).add(Duration(days: serial.floor()));
    }
    final p = t.split(RegExp(r'[-/. T]'));
    if (p.length < 3) return null;
    final a = int.tryParse(p[0]), b = int.tryParse(p[1]), c = int.tryParse(p[2]);
    if (a == null || b == null || c == null) return null;
    if (p[0].length == 4) return DateTime(a, b, c);
    if (b < 1 || b > 12) return null;
    return DateTime(c < 100 ? 2000 + c : c, b, a);
  }

  static String _cell(List<String> row, int i) => (i >= 0 && i < row.length) ? row[i].trim() : '';

  /// Finds the header row (first cell "Date") within the first 15 rows.
  static (int, _Cols)? _header(List<List<String>> rows) {
    for (var r = 0; r < rows.length && r < 15; r++) {
      final row = rows[r];
      if (row.isNotEmpty && _norm(row.first) == 'date' && row.length > 3) {
        return (r, _Cols(row.map(_norm).toList()));
      }
    }
    return null;
  }

  // ── Minimal .xlsx reader: every sheet, by name ─────────────────────────
  static Map<String, List<List<String>>> _readXlsx(Uint8List bytes) {
    final zip = ZipDecoder().decodeBytes(bytes);
    String? read(String path) {
      for (final f in zip.files) {
        if (f.isFile && f.name.toLowerCase() == path.toLowerCase()) {
          return utf8.decode(f.content as List<int>, allowMalformed: true);
        }
      }
      return null;
    }

    final wb = read('xl/workbook.xml');
    if (wb == null) throw const FormatException('Not a valid .xlsx file.');
    final rels = read('xl/_rels/workbook.xml.rels') ?? '';
    final relTarget = <String, String>{};
    for (final m in RegExp(r'<Relationship\b[^>]*>').allMatches(rels)) {
      final tag = m.group(0)!;
      final id = _attr(tag, 'Id');
      final target = _attr(tag, 'Target');
      if (id != null && target != null) relTarget[id] = target;
    }

    final shared = <String>[];
    final ss = read('xl/sharedStrings.xml');
    if (ss != null) {
      for (final m in RegExp(r'<si\b[^>]*>(.*?)</si>', dotAll: true).allMatches(ss)) {
        shared.add(_textOf(m.group(1)!));
      }
    }

    final out = <String, List<List<String>>>{};
    var idx = 0;
    for (final m in RegExp(r'<sheet\b[^>]*>').allMatches(wb)) {
      idx++;
      final tag = m.group(0)!;
      final name = _attr(tag, 'name') ?? 'Sheet$idx';
      final rid = _attr(tag, 'r:id');
      var target = (rid != null ? relTarget[rid] : null) ?? 'worksheets/sheet$idx.xml';
      target = target.startsWith('/') ? target.substring(1) : 'xl/$target';
      final xml = read(target);
      if (xml == null) continue;
      out[name] = _sheetRows(xml, shared);
    }
    return out;
  }

  static List<List<String>> _sheetRows(String xml, List<String> shared) {
    final table = <List<String>>[];
    final rowRe = RegExp(r'<row\b([^>]*?)(?:/>|>(.*?)</row>)', dotAll: true);
    final cellRe = RegExp(r'<c\b([^>]*?)(?:/>|>(.*?)</c>)', dotAll: true);
    var lastRow = 0;
    for (final rm in rowRe.allMatches(xml)) {
      final rowNum = int.tryParse(_attr(rm.group(1)!, 'r') ?? '') ?? (lastRow + 1);
      while (table.length < rowNum - 1) {
        table.add(<String>[]);
      }
      lastRow = rowNum;
      final cells = <String>[];
      var nextCol = 0;
      for (final cm in cellRe.allMatches(rm.group(2) ?? '')) {
        final attrs = cm.group(1)!;
        final inner = cm.group(2) ?? '';
        final ref = _attr(attrs, 'r');
        final col = ref != null ? _colIndex(ref) : nextCol;
        nextCol = col + 1;
        final type = _attr(attrs, 't');
        String val;
        if (type == 'inlineStr') {
          val = _textOf(inner);
        } else {
          // <v> can carry attributes, e.g. <v xml:space="preserve">Sale </v>
          final v = RegExp(r'<v\b[^>]*>(.*?)</v>', dotAll: true).firstMatch(inner)?.group(1);
          if (v == null) {
            val = '';
          } else if (type == 's') {
            final i = int.tryParse(v) ?? -1;
            val = (i >= 0 && i < shared.length) ? shared[i] : '';
          } else {
            val = _unescape(v);
          }
        }
        while (cells.length < col) {
          cells.add('');
        }
        if (cells.length == col) {
          cells.add(val);
        } else {
          cells[col] = val;
        }
      }
      table.add(cells);
    }
    return table;
  }

  static String _unescape(String v) => v
      .replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'),
          (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)))
      .replaceAllMapped(RegExp(r'&#(\d+);'), (m) => String.fromCharCode(int.parse(m.group(1)!)))
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&');

  static String? _attr(String tag, String name) {
    final m = RegExp('(?:^|[\\s<])$name\\s*=\\s*"([^"]*)"').firstMatch(tag);
    return m == null ? null : _unescape(m.group(1)!);
  }

  static String _textOf(String xml) => RegExp(r'<t\b[^>]*>(.*?)</t>', dotAll: true)
      .allMatches(xml)
      .map((m) => _unescape(m.group(1)!))
      .join();

  static int _colIndex(String ref) {
    var n = 0;
    for (final ch in ref.codeUnits) {
      if (ch >= 65 && ch <= 90) {
        n = n * 26 + (ch - 64);
      } else if (ch >= 97 && ch <= 122) {
        n = n * 26 + (ch - 96);
      } else {
        break;
      }
    }
    return n - 1;
  }
}

/// Header lookup by normalised name ("Invoice No./Txn No." → "invoice no txn no").
class _Cols {
  final List<String> names;
  const _Cols(this.names);

  /// First column whose name equals one of [wanted] (in order), else -1.
  int idx(List<String> wanted) {
    for (final w in wanted) {
      final i = names.indexOf(w);
      if (i >= 0) return i;
    }
    return -1;
  }
}
