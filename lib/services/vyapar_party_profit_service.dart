// lib/services/vyapar_party_profit_service.dart
//
// Import Vyapar's "Party wise Profit & Loss" Excel (Reports → Party wise
// Profit & Loss → Excel Report) and keep it as a snapshot, so the app's
// Party wise Profit & Loss can show Vyapar's own figures.
//
// Excel: "From 01/01/2026 to 31/12/2026" / header "Sno. | Party Name |
// Phone Number | Total Sale Amount | Profit(+)/Loss(-)" / … / "Total".
// Saved in Firestore `vyapar_reports/party_profit` (a new import replaces it).

import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:cda_inventory/services/vyapar_sale_import_service.dart';

class VyPartyProfit {
  final String party, phone;
  final double sale, profit;
  const VyPartyProfit(this.party, this.phone, this.sale, this.profit);
}

class VyPartyProfitSnapshot {
  final String period; // "From 01/01/2026 to 31/12/2026"
  final List<VyPartyProfit> rows;
  final double totalSale, totalProfit;
  final String fileName;
  final DateTime? importedAt;
  const VyPartyProfitSnapshot({
    required this.period,
    required this.rows,
    required this.totalSale,
    required this.totalProfit,
    this.fileName = '',
    this.importedAt,
  });
}

class VyaparPartyProfitService {
  static DocumentReference<Map<String, dynamic>> get _doc =>
      FirebaseFirestore.instance.collection('vyapar_reports').doc('party_profit');

  static VyPartyProfitSnapshot parse(Uint8List bytes, {String fileName = ''}) {
    final book = VyaparSaleImportService.readSheets(bytes);
    if (book.isEmpty) throw const FormatException('Empty file.');
    final rows = book.values.first;
    final norm = VyaparSaleImportService.normName;
    final num = VyaparSaleImportService.parseNum;
    String cell(List<String> r, int c) => (c >= 0 && c < r.length) ? r[c].trim() : '';

    var period = '';
    var head = -1;
    for (var i = 0; i < rows.length && i < 15; i++) {
      final a = cell(rows[i], 0);
      if (a.toLowerCase().startsWith('from ')) period = a;
      if (rows[i].map(norm).contains('party name')) {
        head = i;
        break;
      }
    }
    if (head < 0) {
      throw const FormatException('"Party Name" header not found — choose the Vyapar Party wise Profit & Loss Excel.');
    }
    final h = rows[head].map(norm).toList();
    int col(List<String> names) {
      for (final n in names) {
        final i = h.indexOf(n);
        if (i >= 0) return i;
      }
      return -1;
    }

    final cParty = col(['party name']);
    final cPhone = col(['phone number', 'phone no', 'phone']);
    final cSale = col(['total sale amount', 'sale amount']);
    final cProfit = col(['profit loss', 'profit']);
    final out = <VyPartyProfit>[];
    double ts = 0, tp = 0;
    var totalRow = false;
    for (final r in rows.skip(head + 1)) {
      if (cell(r, 0).toLowerCase() == 'total') {
        ts = num(cell(r, cSale));
        tp = num(cell(r, cProfit));
        totalRow = true;
        continue;
      }
      final p = cell(r, cParty);
      if (p.isEmpty) continue;
      out.add(VyPartyProfit(p, cell(r, cPhone), num(cell(r, cSale)), num(cell(r, cProfit))));
    }
    if (out.isEmpty) throw const FormatException('No parties found in this file.');
    if (!totalRow) {
      ts = out.fold(0.0, (s, x) => s + x.sale);
      tp = out.fold(0.0, (s, x) => s + x.profit);
    }
    return VyPartyProfitSnapshot(period: period, rows: out, totalSale: ts, totalProfit: tp, fileName: fileName);
  }

  static Future<void> save(VyPartyProfitSnapshot s) => _doc.set({
    'period': s.period,
    'file_name': s.fileName,
    'rows': [
      for (final r in s.rows) {'party': r.party, 'phone': r.phone, 'sale': r.sale, 'profit': r.profit},
    ],
    'total_sale': s.totalSale,
    'total_profit': s.totalProfit,
    'imported_at': FieldValue.serverTimestamp(),
  });

  static Future<VyPartyProfitSnapshot?> load() async {
    final m = (await _doc.get()).data();
    if (m == null) return null;
    final at = m['imported_at'];
    return VyPartyProfitSnapshot(
      period: m['period']?.toString() ?? '',
      rows: [
        for (final x in (m['rows'] as List? ?? const []))
          if (x is Map)
            VyPartyProfit(
              x['party']?.toString() ?? '',
              x['phone']?.toString() ?? '',
              (x['sale'] as num?)?.toDouble() ?? 0,
              (x['profit'] as num?)?.toDouble() ?? 0,
            ),
      ],
      totalSale: (m['total_sale'] as num?)?.toDouble() ?? 0,
      totalProfit: (m['total_profit'] as num?)?.toDouble() ?? 0,
      fileName: m['file_name']?.toString() ?? '',
      importedAt: at is Timestamp ? at.toDate() : null,
    );
  }
}
