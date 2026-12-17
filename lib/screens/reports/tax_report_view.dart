// lib/screens/reports/tax_report_view.dart
//
// Form No. 27EQ / TCS Receivable / TDS Payable / TDS Receivable — Vyapar
// columns, used inside UploadedReportPanel (Add · Upload · Files · Excel ·
// PDF · ⋮ toolbar on top).

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'package:cda_inventory/screens/reports/uploaded_report_panel.dart' show UrBody;
import 'package:cda_inventory/services/uploaded_report_service.dart';

const _kText = Color(0xFF111827);
const _kSub = Color(0xFF4B5563);
const _kBorder = Color(0xFFE3E7EE);
const _kHead = Color(0xFFF7F8FA);
const _kBlue = Color(0xFF2F6FE4);
const _kRed = Color(0xFFE5483D);
const _kGreen = Color(0xFF1E9E48);

final _money = NumberFormat('#,##,##0.00', 'en_IN');

int _col(List<String> headers, List<List<String>> keys, {Set<int> skip = const {}}) {
  for (final k in keys) {
    for (var i = 0; i < headers.length; i++) {
      if (skip.contains(i)) continue;
      final h = headers[i].toLowerCase();
      if (k.every(h.contains)) return i;
    }
  }
  return -1;
}

String _cell(UrRow r, int i) => (i < 0 || i >= r.cells.length) ? '' : r.cells[i].trim();
double _num(String s) => UploadedReportService.number(s) ?? 0;

Widget _rowMenu(UrBody body, UrRow r) => PopupMenuButton<String>(
  tooltip: 'Edit / Delete',
  color: Colors.white,
  padding: EdgeInsets.zero,
  icon: const Icon(Icons.more_vert_rounded, size: 18, color: _kSub),
  onSelected: (v) => v == 'edit' ? body.edit(r) : body.delete(r),
  itemBuilder: (_) => const [
    PopupMenuItem(
      value: 'edit',
      child: Row(children: [
        Icon(Icons.edit_outlined, size: 18, color: _kText),
        SizedBox(width: 10),
        Text('Edit', style: TextStyle(color: _kText, fontWeight: FontWeight.w600)),
      ]),
    ),
    PopupMenuItem(
      value: 'delete',
      child: Row(children: [
        Icon(Icons.delete_outline_rounded, size: 18, color: _kRed),
        SizedBox(width: 10),
        Text('Delete', style: TextStyle(color: _kRed, fontWeight: FontWeight.w600)),
      ]),
    ),
  ],
);

// ═══════════════════════════════════════════════════════════════════════════
// FORM NO. 27EQ / TCS RECEIVABLE / TDS PAYABLE / TDS RECEIVABLE
// ═══════════════════════════════════════════════════════════════════════════
//
//   [🔍 search]
//   # | PARTY NAME ⏷ | INVOICE NO ⏷ | TOTAL VALUE ⏷ | AMOUNT RECEIVED ⏷ |
//     TOTAL TAX AMOUNT ⏷ | DATE OF COLLECTION ⏷ | TAX NAME ⏷ | TAX SECTION ⏷ |
//     COLLECTION CODE ⏷ | TCS RATE ⏷ | TCS AMOUNT ⏷ | ⋮
//   (empty) "No data is available for Form No. 27EQ."
//   Total Sale With TCS: ₹ …                                  Total TCS: ₹ …

class TaxCol {
  final String label;
  final List<List<String>> keys; // header words used to find it in an uploaded Excel
  final bool money;
  const TaxCol(this.label, this.keys, {this.money = false});
}

class TaxReportKind {
  final String title;
  final List<TaxCol> cols;
  final String totalValueLabel;
  final String totalTaxLabel;
  const TaxReportKind(this.title, this.cols, this.totalValueLabel, this.totalTaxLabel);

  List<String> get headers => [for (final c in cols) c.label];

  static TaxReportKind of(String reportId) {
    final tds = reportId == 'tdspay' || reportId == 'tdsrec';
    final purchase = reportId == 'tdspay';
    final t = tds ? 'TDS' : 'TCS';
    return TaxReportKind(
      reportId == 'form27eq'
          ? 'Form No. 27EQ'
          : reportId == 'tcsrec'
          ? 'TCS Receivable'
          : purchase
          ? 'TDS Payable'
          : 'TDS Receivable',
      [
        const TaxCol('Party Name', [['party'], ['name']]),
        TaxCol(purchase ? 'Bill No' : 'Invoice No', const [['invoice'], ['bill'], ['ref']]),
        const TaxCol('Total Value', [['total', 'value'], ['value']], money: true),
        TaxCol(purchase ? 'Amount Paid' : 'Amount Received', const [['amount', 'rec'], ['amount', 'paid'], ['received'], ['paid']],
            money: true),
        const TaxCol('Total Tax Amount', [['total', 'tax'], ['tax', 'amount']], money: true),
        TaxCol(tds ? 'Date of Deduction' : 'Date of Collection', const [['date']]),
        const TaxCol('Tax Name', [['tax', 'name']]),
        const TaxCol('Tax Section', [['section']]),
        TaxCol(tds ? 'Deduction Code' : 'Collection Code', const [['code']]),
        TaxCol('$t Rate', [['rate'], ['%']]),
        TaxCol('$t Amount', [[t.toLowerCase(), 'amount'], [t.toLowerCase()]], money: true),
      ],
      purchase ? 'Total Purchase With $t' : 'Total Sale With $t',
      'Total $t',
    );
  }
}

class TaxFilter {
  String search = '';
  int sortCol = -1;
  bool asc = true;
}

/// Uploaded rows mapped onto the fixed columns of [k].
List<({List<String> cells, UrRow row})> _taxRows(TaxReportKind k, TaxFilter f, UrBody body) {
  final h = body.headers;
  final used = <int>{};
  final map = <int>[];
  for (final c in k.cols) {
    // exact header name first, then keywords
    var i = h.indexWhere((x) => x.trim().toLowerCase() == c.label.toLowerCase());
    if (i < 0 || used.contains(i)) i = _col(h, c.keys, skip: used);
    if (i >= 0) used.add(i);
    map.add(i);
  }
  var rows = [
    for (final u in body.rows) (cells: [for (final i in map) _cell(u, i)], row: u),
  ].where((r) => r.cells.any((c) => c.isNotEmpty)).toList();

  final q = f.search.trim().toLowerCase();
  if (q.isNotEmpty) rows = rows.where((r) => r.cells.join(' ').toLowerCase().contains(q)).toList();
  if (f.sortCol >= 0 && f.sortCol < k.cols.length) {
    final c = f.sortCol;
    final money = k.cols[c].money;
    rows.sort((a, b) {
      final x = a.cells[c], y = b.cells[c];
      final r = money ? _num(x).compareTo(_num(y)) : x.toLowerCase().compareTo(y.toLowerCase());
      return f.asc ? r : -r;
    });
  }
  return rows;
}

class TaxReportView extends StatefulWidget {
  final TaxReportKind kind;
  final TaxFilter filter;
  final UrBody body;
  const TaxReportView({super.key, required this.kind, required this.filter, required this.body});

  static ({List<String> headers, List<List<String>> rows}) export(TaxReportKind k, TaxFilter f, UrBody body) {
    final rows = _taxRows(k, f, body);
    return (
    headers: ['#', ...k.headers],
    rows: [
      for (var i = 0; i < rows.length; i++) ['${i + 1}', ...rows[i].cells]
    ],
    );
  }

  @override
  State<TaxReportView> createState() => _TaxReportViewState();
}

class _TaxReportViewState extends State<TaxReportView> {
  late final _search = TextEditingController(text: widget.filter.search);
  final _h = ScrollController();

  @override
  void dispose() {
    _search.dispose();
    _h.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final k = widget.kind;
    final f = widget.filter;
    final rows = _taxRows(k, f, widget.body);
    final cValue = k.cols.indexWhere((c) => c.label == 'Total Value');
    final cTax = k.cols.length - 1;
    final totalValue = rows.fold<double>(0, (a, r) => a + _num(r.cells[cValue]));
    final totalTax = rows.fold<double>(0, (a, r) => a + _num(r.cells[cTax]));

    const head = TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF374151));
    const cell = TextStyle(fontSize: 12.5, color: _kText);
    const numW = 40.0, colW = 140.0, menuW = 44.0;

    Widget headCell(int i) => InkWell(
      onTap: () => setState(() {
        if (f.sortCol == i) {
          f.asc = !f.asc;
        } else {
          f.sortCol = i;
          f.asc = true;
        }
      }),
      child: Container(
        width: colW,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 11),
        decoration: const BoxDecoration(border: Border(left: BorderSide(color: _kBorder))),
        child: Row(children: [
          Expanded(
            child: Text(k.cols[i].label.toUpperCase(), maxLines: 1, overflow: TextOverflow.ellipsis, style: head),
          ),
          Icon(
            f.sortCol == i ? (f.asc ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded) : Icons.filter_alt_outlined,
            size: 14,
            color: f.sortCol == i ? _kBlue : _kSub,
          ),
        ]),
      ),
    );

    String show(int i, String v) {
      if (v.isEmpty) return '';
      if (k.cols[i].money) {
        final n = UploadedReportService.number(v);
        return n == null ? v : '₹ ${_money.format(n)}';
      }
      return v;
    }

    final tableW = numW + k.cols.length * colW + menuW;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
        child: Align(
          alignment: Alignment.centerLeft,
          child: SizedBox(
            width: 230,
            height: 36,
            child: TextField(
              controller: _search,
              onChanged: (v) => setState(() => f.search = v),
              style: const TextStyle(fontSize: 13, color: _kText),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded, size: 18, color: _kSub),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 8),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: const BorderSide(color: _kBorder)),
                enabledBorder:
                OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: const BorderSide(color: _kBorder)),
              ),
            ),
          ),
        ),
      ),
      Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: LayoutBuilder(builder: (context, box) {
            final w = tableW < box.maxWidth ? box.maxWidth : tableW;
            final scale = w / tableW;
            return Scrollbar(
              controller: _h,
              thumbVisibility: true,
              child: SingleChildScrollView(
                controller: _h,
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: w,
                  child: Column(children: [
                    Container(
                      decoration: const BoxDecoration(color: _kHead, border: Border(bottom: BorderSide(color: _kBorder))),
                      child: Row(children: [
                        SizedBox(
                            width: numW * scale,
                            child: const Padding(padding: EdgeInsets.all(10), child: Text('#', style: head))),
                        for (var i = 0; i < k.cols.length; i++) SizedBox(width: colW * scale, child: headCell(i)),
                        SizedBox(width: menuW * scale),
                      ]),
                    ),
                    Expanded(
                      child: rows.isEmpty
                          ? Center(
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          const Icon(Icons.description_outlined, size: 70, color: Color(0xFFCFD8DC)),
                          const SizedBox(height: 14),
                          Text('No data is available for ${k.title}.',
                              style: const TextStyle(fontSize: 14, color: _kSub)),
                          const Text('Please try again after making relevant changes.',
                              style: TextStyle(fontSize: 14, color: _kSub)),
                        ]),
                      )
                          : ListView.builder(
                        itemCount: rows.length,
                        itemBuilder: (_, r) {
                          final x = rows[r];
                          return Container(
                            decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: _kBorder))),
                            child: Row(children: [
                              SizedBox(
                                  width: numW * scale,
                                  child: Padding(
                                      padding: const EdgeInsets.all(10), child: Text('${r + 1}', style: cell))),
                              for (var i = 0; i < k.cols.length; i++)
                                SizedBox(
                                  width: colW * scale,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                                    child: Text(show(i, x.cells[i]),
                                        textAlign: k.cols[i].money ? TextAlign.right : TextAlign.left,
                                        style: i == 0 ? cell.copyWith(fontWeight: FontWeight.w600) : cell),
                                  ),
                                ),
                              SizedBox(width: menuW * scale, child: _rowMenu(widget.body, x.row)),
                            ]),
                          );
                        },
                      ),
                    ),
                  ]),
                ),
              ),
            );
          }),
        ),
      ),
      Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: _kBorder))),
        child: Row(children: [
          Text('${k.totalValueLabel}: ', style: const TextStyle(fontSize: 13.5, color: _kText)),
          Text('₹ ${_money.format(totalValue)}',
              style: const TextStyle(fontSize: 13.5, color: _kGreen, fontWeight: FontWeight.w700)),
          const Spacer(),
          Text('${k.totalTaxLabel}: ', style: const TextStyle(fontSize: 13.5, color: _kText)),
          Text('₹ ${_money.format(totalTax)}',
              style: const TextStyle(fontSize: 13.5, color: _kText, fontWeight: FontWeight.w700)),
        ]),
      ),
    ]);
  }
}