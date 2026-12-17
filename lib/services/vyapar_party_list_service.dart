// lib/services/vyapar_party_list_service.dart
//
// Import Vyapar's "All parties" Excel (Reports → All parties → Excel
// Report — file "PartyReport.xlsx"):
//   Name | Email | Phone No. | Address | GSTIN | Receivable Balance |
//   Payable Balance | Credit Limit   … "Total" row
//
// • kept as a snapshot (Firestore `vyapar_reports/party_list`) so
//   Reports → All parties can show Vyapar's own balances
// • optionally adds / updates every party in Customers (phone, email,
//   address, GSTIN) — nothing is deleted.

import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:cda_inventory/models/customer_details.dart';
import 'package:cda_inventory/services/customer_service.dart';
import 'package:cda_inventory/services/vyapar_sale_import_service.dart';

class VyParty {
  final String name, email, phone, address, gstin;
  final double receivable, payable;
  final double? creditLimit;
  const VyParty({
    required this.name,
    this.email = '',
    this.phone = '',
    this.address = '',
    this.gstin = '',
    this.receivable = 0,
    this.payable = 0,
    this.creditLimit,
  });
}

class VyPartyListSnapshot {
  final List<VyParty> parties;
  final double totalReceivable, totalPayable;
  final String fileName;
  final DateTime? importedAt;
  const VyPartyListSnapshot({
    required this.parties,
    required this.totalReceivable,
    required this.totalPayable,
    this.fileName = '',
    this.importedAt,
  });
}

class VyaparPartyListService {
  static DocumentReference<Map<String, dynamic>> get _doc =>
      FirebaseFirestore.instance.collection('vyapar_reports').doc('party_list');

  static VyPartyListSnapshot parse(Uint8List bytes, {String fileName = ''}) {
    final book = VyaparSaleImportService.readSheets(bytes);
    if (book.isEmpty) throw const FormatException('Empty file.');
    final rows = book.values.first;
    final norm = VyaparSaleImportService.normName;
    final num = VyaparSaleImportService.parseNum;
    var head = -1;
    for (var i = 0; i < rows.length && i < 10; i++) {
      final h = rows[i].map(norm).toList();
      if (h.isNotEmpty && h.first == 'name' && h.contains('receivable balance')) {
        head = i;
        break;
      }
    }
    if (head < 0) throw const FormatException('Header "Name … Receivable Balance" not found — choose the Vyapar PartyReport Excel.');
    final h = rows[head].map(norm).toList();
    int c(String n) => h.indexOf(n);
    String cell(List<String> r, int i) => (i >= 0 && i < r.length) ? r[i].trim() : '';
    final out = <VyParty>[];
    double tr = 0, tp = 0;
    var total = false;
    for (final r in rows.skip(head + 1)) {
      final name = cell(r, c('name'));
      if (name.isEmpty) {
        if (cell(r, c('gstin')).toLowerCase() == 'total' || r.any((x) => x.trim().toLowerCase() == 'total')) {
          tr = num(cell(r, c('receivable balance')));
          tp = num(cell(r, c('payable balance')));
          total = true;
        }
        continue;
      }
      final cl = cell(r, c('credit limit'));
      out.add(VyParty(
        name: name,
        email: cell(r, c('email')),
        phone: cell(r, c('phone no')),
        address: cell(r, c('address')),
        gstin: cell(r, c('gstin')),
        receivable: num(cell(r, c('receivable balance'))),
        payable: num(cell(r, c('payable balance'))),
        creditLimit: cl.isEmpty ? null : num(cl),
      ));
    }
    if (out.isEmpty) throw const FormatException('No parties found in this file.');
    if (!total) {
      tr = out.fold(0.0, (s, p) => s + p.receivable);
      tp = out.fold(0.0, (s, p) => s + p.payable);
    }
    return VyPartyListSnapshot(parties: out, totalReceivable: tr, totalPayable: tp, fileName: fileName);
  }

  static Future<void> save(VyPartyListSnapshot s) => _doc.set({
    'file_name': s.fileName,
    'parties': [
      for (final p in s.parties)
        {
          'name': p.name,
          'email': p.email,
          'phone': p.phone,
          'address': p.address,
          'gstin': p.gstin,
          'receivable': p.receivable,
          'payable': p.payable,
          'credit_limit': p.creditLimit,
        },
    ],
    'total_receivable': s.totalReceivable,
    'total_payable': s.totalPayable,
    'imported_at': FieldValue.serverTimestamp(),
  });

  static Future<VyPartyListSnapshot?> load() async {
    final m = (await _doc.get()).data();
    if (m == null) return null;
    String t(Object? v) => v?.toString() ?? '';
    double d(Object? v) => (v as num?)?.toDouble() ?? 0;
    final at = m['imported_at'];
    return VyPartyListSnapshot(
      parties: [
        for (final x in (m['parties'] as List? ?? const []))
          if (x is Map)
            VyParty(
              name: t(x['name']),
              email: t(x['email']),
              phone: t(x['phone']),
              address: t(x['address']),
              gstin: t(x['gstin']),
              receivable: d(x['receivable']),
              payable: d(x['payable']),
              creditLimit: (x['credit_limit'] as num?)?.toDouble(),
            ),
      ],
      totalReceivable: d(m['total_receivable']),
      totalPayable: d(m['total_payable']),
      fileName: t(m['file_name']),
      importedAt: at is Timestamp ? at.toDate() : null,
    );
  }

  /// Adds / updates every party in Customers. Returns how many were sent.
  static Future<int> saveToCustomers(List<VyParty> parties, {void Function(int done, int total)? onProgress}) async {
    var n = 0;
    for (final p in parties) {
      await CustomerService.upsertFromTransaction(CustomerDetails(
        name: p.name,
        phone: p.phone.isEmpty ? null : p.phone,
        email: p.email.isEmpty ? null : p.email,
        gstin: p.gstin.isEmpty ? null : p.gstin,
        billingAddress: p.address.isEmpty ? null : p.address,
      ));
      onProgress?.call(++n, parties.length);
    }
    return n;
  }
}
