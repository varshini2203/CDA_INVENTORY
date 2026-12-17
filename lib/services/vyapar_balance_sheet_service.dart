// lib/services/vyapar_balance_sheet_service.dart
//
// Import Vyapar's Balance Sheet Excel (Reports → Balance Sheet → xls) and
// keep it as a snapshot, so Reports → Balance Sheet can show Vyapar's own
// figures (every party, every bank account, CGST / SGST / IGST …).
//
// The Excel has two sides — Equities & Liabilities (columns A-B) and
// Assets (columns C-D). The tree comes from the indentation (4 spaces per
// level); a section's amount is in brackets: "Capital Account (1963025.14)".
//
// Saved in Firestore `vyapar_balance_sheets/latest` (a new import replaces it).

import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:cda_inventory/services/vyapar_sale_import_service.dart';

class VyBsNode {
  final String label;
  final double amount;
  final List<VyBsNode> children;
  VyBsNode(this.label, this.amount, [List<VyBsNode>? children]) : children = children ?? [];

  Map<String, dynamic> toJson() => {
    'label': label,
    'amount': amount,
    if (children.isNotEmpty) 'children': [for (final c in children) c.toJson()],
  };

  static VyBsNode fromJson(Map<String, dynamic> m) => VyBsNode(
    m['label']?.toString() ?? '',
    (m['amount'] as num?)?.toDouble() ?? 0,
    [
      for (final c in (m['children'] as List? ?? const []))
        if (c is Map) fromJson(Map<String, dynamic>.from(c)),
    ],
  );
}

class VyBsSnapshot {
  final String title; // "Balance Sheet as on Dec 31, 2026"
  final List<VyBsNode> left; // Equities & Liabilities
  final List<VyBsNode> right; // Assets
  final double totalLeft, totalRight;
  final String fileName;
  final DateTime? importedAt;

  const VyBsSnapshot({
    required this.title,
    required this.left,
    required this.right,
    required this.totalLeft,
    required this.totalRight,
    this.fileName = '',
    this.importedAt,
  });
}

class VyaparBalanceSheetService {
  static DocumentReference<Map<String, dynamic>> get _doc =>
      FirebaseFirestore.instance.collection('vyapar_balance_sheets').doc('latest');

  static final _bracket = RegExp(r'^(.*?)\s*\((-?[0-9][0-9,]*(?:\.[0-9]+)?)\)\s*$');

  static VyBsSnapshot parse(Uint8List bytes, {String fileName = ''}) {
    final book = VyaparSaleImportService.readSheets(bytes);
    if (book.isEmpty) throw const FormatException('Empty file.');
    final rows = book.values.first;

    var title = 'Balance Sheet';
    var start = -1;
    for (var r = 0; r < rows.length && r < 10; r++) {
      final a = rows[r].isNotEmpty ? rows[r][0].trim() : '';
      if (a.toLowerCase().startsWith('balance sheet')) title = a;
      if (a.toLowerCase().startsWith('equities')) {
        start = r + 1;
        break;
      }
    }
    if (start < 0) {
      throw const FormatException('"Equities & Liabilities" header not found — choose the Vyapar Balance Sheet Excel.');
    }

    double num(String s) => VyaparSaleImportService.parseNum(s);
    String raw(List<String> row, int c) => c < row.length ? row[c] : '';

    List<VyBsNode> side(int labelCol, int amountCol) {
      final roots = <VyBsNode>[];
      final stack = <(int, VyBsNode)>[];
      for (final row in rows.skip(start)) {
        final text = raw(row, labelCol);
        if (text.trim().isEmpty) continue;
        final indent = (text.length - text.trimLeft().length) ~/ 4;
        var label = text.trim();
        double amount;
        final m = _bracket.firstMatch(label);
        if (m != null && raw(row, amountCol).trim().isEmpty) {
          label = m.group(1)!.trim();
          amount = num(m.group(2)!);
        } else {
          amount = num(raw(row, amountCol));
        }
        final node = VyBsNode(label, amount);
        while (stack.isNotEmpty && stack.last.$1 >= indent) {
          stack.removeLast();
        }
        if (stack.isEmpty) {
          roots.add(node);
        } else {
          stack.last.$2.children.add(node);
        }
        stack.add((indent, node));
      }
      return roots;
    }

    // Totals row: empty labels, both amounts filled.
    double tl = 0, tr = 0;
    for (final row in rows.skip(start)) {
      if (raw(row, 0).trim().isEmpty && raw(row, 2).trim().isEmpty && raw(row, 1).trim().isNotEmpty) {
        tl = num(raw(row, 1));
        tr = num(raw(row, 3));
      }
    }
    final left = side(0, 1), right = side(2, 3);
    if (left.isEmpty && right.isEmpty) throw const FormatException('No accounts found in this file.');
    double sum(List<VyBsNode> l) => l.fold(0.0, (s, n) => s + n.amount);
    return VyBsSnapshot(
      title: title,
      left: left,
      right: right,
      totalLeft: tl == 0 ? sum(left) : tl,
      totalRight: tr == 0 ? sum(right) : tr,
      fileName: fileName,
    );
  }

  static Future<void> save(VyBsSnapshot s) => _doc.set({
    'title': s.title,
    'file_name': s.fileName,
    'left': [for (final n in s.left) n.toJson()],
    'right': [for (final n in s.right) n.toJson()],
    'total_left': s.totalLeft,
    'total_right': s.totalRight,
    'imported_at': FieldValue.serverTimestamp(),
  });

  /// The last imported Vyapar balance sheet, or null.
  static Future<VyBsSnapshot?> load() async {
    final d = await _doc.get();
    final m = d.data();
    if (m == null) return null;
    List<VyBsNode> list(Object? v) => [
      for (final x in (v as List? ?? const []))
        if (x is Map) VyBsNode.fromJson(Map<String, dynamic>.from(x)),
    ];
    final at = m['imported_at'];
    return VyBsSnapshot(
      title: m['title']?.toString() ?? 'Balance Sheet',
      left: list(m['left']),
      right: list(m['right']),
      totalLeft: (m['total_left'] as num?)?.toDouble() ?? 0,
      totalRight: (m['total_right'] as num?)?.toDouble() ?? 0,
      fileName: m['file_name']?.toString() ?? '',
      importedAt: at is Timestamp ? at.toDate() : null,
    );
  }
}
