// lib/services/transaction_report_service.dart
//
// Date-range reports for All Transactions: Sales, Purchase, Estimate.
// Each report has three parts, the same in PDF and Excel:
//   1. Summary   - count, qty, taxable, tax, total (+ received / balance
//                  for sales)
//   2. Bill-wise - one row per invoice / bill / estimate
//   3. Item-wise - one row per item line, with serial numbers
//
// One TxnReport is built first; the PDF and the Excel are both drawn from
// it, so the two files always show the same numbers.

import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart' show PdfColor, PdfColors, PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;

import 'package:cda_inventory/models/estimate.dart';
import 'package:cda_inventory/models/invoice.dart';
import 'package:cda_inventory/models/invoice_line_item.dart';
import 'package:cda_inventory/models/purchase.dart';

enum TxnReportType { sales, purchase, estimate }

extension TxnReportTypeX on TxnReportType {
  String get label {
    switch (this) {
      case TxnReportType.sales:
        return 'Sales';
      case TxnReportType.purchase:
        return 'Purchase';
      case TxnReportType.estimate:
        return 'Estimate';
    }
  }
}

/// One column of a table. [money] = right-aligned amount.
class _Col {
  final String title;
  final bool money;
  final bool number;
  final double flex;
  const _Col(this.title, {this.money = false, this.number = false, this.flex = 1});
}

/// Cell value: String, int or double.
typedef _Row = List<Object>;

class TxnReport {
  final TxnReportType type;
  final DateTime from;
  final DateTime to;
  final List<MapEntry<String, String>> summary; // label -> value text
  final List<_Col> billCols;
  final List<_Row> billRows;
  final _Row billTotals;
  final List<_Col> itemCols;
  final List<_Row> itemRows;

  TxnReport._({
    required this.type,
    required this.from,
    required this.to,
    required this.summary,
    required this.billCols,
    required this.billRows,
    required this.billTotals,
    required this.itemCols,
    required this.itemRows,
  });

  String get title => '${type.label} Report';
  int get count => billRows.length;
}

class TransactionReportService {
  TransactionReportService._();

  static final DateFormat _d = DateFormat('dd-MM-yyyy');
  static final DateFormat _dLong = DateFormat('dd MMM yyyy');
  static final DateFormat _stamp = DateFormat('dd MMM yyyy, hh:mm a');
  static final NumberFormat _money =
  NumberFormat.currency(locale: 'en_IN', symbol: 'Rs. ', decimalDigits: 2);
  static final NumberFormat _plain =
  NumberFormat.currency(locale: 'en_IN', symbol: '', decimalDigits: 2);

  static String fileName(TxnReportType type, DateTime from, DateTime to, String ext) {
    final f = DateFormat('dd-MM-yyyy');
    return '${type.label}_Report_${f.format(from)}_to_${f.format(to)}.$ext';
  }

  static String _fmtD(DateTime? d) => d == null ? '-' : _d.format(d);
  static String _txt(String? s) => (s ?? '').trim().isEmpty ? '-' : s!.trim();

  static DateTime? _parse(String? v) {
    if (v == null || v.trim().isEmpty) return null;
    final p = v.trim().split(RegExp(r'[-/]'));
    if (p.length != 3) return null;
    final a = int.tryParse(p[0]), b = int.tryParse(p[1]), c = int.tryParse(p[2]);
    if (a == null || b == null || c == null) return null;
    if (p[0].length == 4) return DateTime(a, b, c);
    return DateTime(c, b, a);
  }

  static String _itemsText(List<InvoiceLineItem> items, String fallback) {
    if (items.isEmpty) return _txt(fallback);
    if (items.length == 1) return _txt(items.first.description);
    return '${items.length} items';
  }

  static int _qty(List<InvoiceLineItem> items, int fallback) =>
      items.isEmpty ? fallback : items.fold(0, (s, li) => s + li.quantity);

  static _Row _itemRow(DateTime? date, String no, String party, InvoiceLineItem li) => [
    _fmtD(date),
    _txt(no),
    _txt(party),
    _txt(li.description),
    li.serialNumbers.isEmpty ? '-' : li.serialNumbers.join(', '),
    li.quantity,
    li.unit == 'NONE' ? '-' : li.unit,
    li.unitPrice,
    li.discountPercent,
    li.taxPercent,
    li.taxAmount,
    li.lineTotal,
  ];

  static const List<_Col> _itemCols = [
    _Col('Date', flex: 1.1),
    _Col('No.', flex: 1),
    _Col('Party', flex: 1.5),
    _Col('Item', flex: 2),
    _Col('Serial Nos', flex: 1.8),
    _Col('Qty', number: true, flex: 0.6),
    _Col('Unit', flex: 0.7),
    _Col('Price', money: true, flex: 1.1),
    _Col('Disc %', number: true, flex: 0.7),
    _Col('Tax %', number: true, flex: 0.7),
    _Col('Tax', money: true, flex: 1),
    _Col('Amount', money: true, flex: 1.2),
  ];

  // ── BUILD: SALES ──────────────────────────────────────────────────────
  static TxnReport buildSales(List<Invoice> list, DateTime from, DateTime to) {
    final sorted = [...list]..sort((a, b) => _cmp(
        a.purchaseDateTime ?? a.addedAt, b.purchaseDateTime ?? b.addedAt));
    final bills = <_Row>[];
    final items = <_Row>[];
    var qty = 0;
    double sub = 0, tax = 0, total = 0, recv = 0, bal = 0;

    for (final i in sorted) {
      final date = i.purchaseDateTime ?? i.addedAt;
      final cust = i.customer?.name.trim() ?? '';
      final party = cust.isNotEmpty ? cust : i.vendorName;
      final q = i.displayQuantity;
      final s = i.usesLineItems ? i.subtotal : i.amount;
      final t = i.usesLineItems ? i.totalTax : 0.0;
      final g = i.displayAmount;
      qty += q;
      sub += s;
      tax += t;
      total += g;
      recv += i.amountPaid;
      bal += i.balanceDue;
      bills.add([
        _fmtD(date),
        _txt(i.invoiceNo),
        _txt(party),
        _txt(i.customer?.phone),
        _itemsText(i.lineItems, i.productName),
        q,
        s,
        t,
        g,
        i.amountPaid,
        i.balanceDue,
        _txt(i.paymentMode),
        i.effectiveStatus,
      ]);
      for (final li in i.lineItems) {
        items.add(_itemRow(date, i.invoiceNo, party, li));
      }
    }

    return TxnReport._(
      type: TxnReportType.sales,
      from: from,
      to: to,
      summary: [
        MapEntry('Invoices', '${bills.length}'),
        MapEntry('Total Qty', '$qty'),
        MapEntry('Taxable Amount', _money.format(sub)),
        MapEntry('Total Tax', _money.format(tax)),
        MapEntry('Total Sales', _money.format(total)),
        MapEntry('Received', _money.format(recv)),
        MapEntry('Balance Due', _money.format(bal)),
      ],
      billCols: const [
        _Col('Date', flex: 1.1),
        _Col('Invoice No', flex: 1),
        _Col('Party', flex: 1.6),
        _Col('Phone', flex: 1.1),
        _Col('Items', flex: 1.6),
        _Col('Qty', number: true, flex: 0.6),
        _Col('Taxable', money: true, flex: 1.1),
        _Col('Tax', money: true, flex: 1),
        _Col('Total', money: true, flex: 1.2),
        _Col('Received', money: true, flex: 1.1),
        _Col('Balance', money: true, flex: 1.1),
        _Col('Mode', flex: 0.8),
        _Col('Status', flex: 0.9),
      ],
      billRows: bills,
      billTotals: ['TOTAL', '', '', '', '', qty, sub, tax, total, recv, bal, '', ''],
      itemCols: _itemCols,
      itemRows: items,
    );
  }

  // ── BUILD: PURCHASE ───────────────────────────────────────────────────
  static TxnReport buildPurchase(List<Purchase> list, DateTime from, DateTime to) {
    DateTime? dateOf(Purchase p) => _parse(p.purchaseDate) ?? p.createdAt;
    final sorted = [...list]..sort((a, b) => _cmp(dateOf(a), dateOf(b)));
    final bills = <_Row>[];
    final items = <_Row>[];
    var qty = 0;
    double sub = 0, tax = 0, total = 0;

    for (final p in sorted) {
      final date = dateOf(p);
      final party = p.displayVendorName;
      final q = _qty(p.lineItems, p.quantity);
      final s = p.usesLineItems ? p.subtotal : p.cost * p.quantity;
      final t = p.usesLineItems ? p.totalTax : 0.0;
      final g = p.displayAmount;
      qty += q;
      sub += s;
      tax += t;
      total += g;
      bills.add([
        _fmtD(date),
        _txt(p.invoiceNumber),
        _txt(party),
        _txt(p.party?.phone ?? p.partyPhone),
        _itemsText(p.lineItems, p.productName),
        q,
        s,
        t,
        g,
        _txt(p.paymentType),
      ]);
      for (final li in p.lineItems) {
        items.add(_itemRow(date, p.invoiceNumber, party, li));
      }
    }

    return TxnReport._(
      type: TxnReportType.purchase,
      from: from,
      to: to,
      summary: [
        MapEntry('Bills', '${bills.length}'),
        MapEntry('Total Qty', '$qty'),
        MapEntry('Taxable Amount', _money.format(sub)),
        MapEntry('Total Tax', _money.format(tax)),
        MapEntry('Total Purchases', _money.format(total)),
      ],
      billCols: const [
        _Col('Date', flex: 1.1),
        _Col('Bill No', flex: 1),
        _Col('Party', flex: 1.8),
        _Col('Phone', flex: 1.1),
        _Col('Items', flex: 1.8),
        _Col('Qty', number: true, flex: 0.6),
        _Col('Taxable', money: true, flex: 1.2),
        _Col('Tax', money: true, flex: 1),
        _Col('Total', money: true, flex: 1.2),
        _Col('Mode', flex: 0.9),
      ],
      billRows: bills,
      billTotals: ['TOTAL', '', '', '', '', qty, sub, tax, total, ''],
      itemCols: _itemCols,
      itemRows: items,
    );
  }

  // ── BUILD: ESTIMATE ───────────────────────────────────────────────────
  static TxnReport buildEstimate(List<Estimate> list, DateTime from, DateTime to) {
    DateTime? dateOf(Estimate e) => _parse(e.estimateDate) ?? e.addedAt;
    final sorted = [...list]..sort((a, b) => _cmp(dateOf(a), dateOf(b)));
    final bills = <_Row>[];
    final items = <_Row>[];
    var qty = 0, open = 0, converted = 0, expired = 0;
    double sub = 0, tax = 0, total = 0;

    for (final e in sorted) {
      final date = dateOf(e);
      final cust = e.customer?.name.trim() ?? '';
      final party = cust.isNotEmpty ? cust : e.partyName;
      final q = _qty(e.lineItems, 0);
      qty += q;
      sub += e.subtotal;
      tax += e.totalTax;
      total += e.displayAmount;
      switch (e.effectiveStatus) {
        case 'Converted':
          converted++;
          break;
        case 'Expired':
          expired++;
          break;
        default:
          open++;
      }
      bills.add([
        _fmtD(date),
        _txt(e.referenceNo),
        _txt(party),
        _txt(e.customer?.phone ?? e.partyPhone),
        _itemsText(e.lineItems, ''),
        q,
        e.subtotal,
        e.totalTax,
        e.displayAmount,
        _txt(e.validTill),
        e.effectiveStatus,
      ]);
      for (final li in e.lineItems) {
        items.add(_itemRow(date, e.referenceNo, party, li));
      }
    }

    return TxnReport._(
      type: TxnReportType.estimate,
      from: from,
      to: to,
      summary: [
        MapEntry('Estimates', '${bills.length}'),
        MapEntry('Open / Converted / Expired', '$open / $converted / $expired'),
        MapEntry('Total Qty', '$qty'),
        MapEntry('Taxable Amount', _money.format(sub)),
        MapEntry('Total Tax', _money.format(tax)),
        MapEntry('Total Estimates', _money.format(total)),
      ],
      billCols: const [
        _Col('Date', flex: 1.1),
        _Col('Ref No', flex: 1),
        _Col('Party', flex: 1.7),
        _Col('Phone', flex: 1.1),
        _Col('Items', flex: 1.7),
        _Col('Qty', number: true, flex: 0.6),
        _Col('Taxable', money: true, flex: 1.2),
        _Col('Tax', money: true, flex: 1),
        _Col('Total', money: true, flex: 1.2),
        _Col('Valid Till', flex: 1),
        _Col('Status', flex: 0.9),
      ],
      billRows: bills,
      billTotals: ['TOTAL', '', '', '', '', qty, sub, tax, total, '', ''],
      itemCols: _itemCols,
      itemRows: items,
    );
  }

  static int _cmp(DateTime? a, DateTime? b) {
    if (a == null && b == null) return 0;
    if (a == null) return 1;
    if (b == null) return -1;
    return a.compareTo(b); // oldest first, like a ledger
  }

  // ═════════════════════════════════════════════════════════════════════
  //  EXCEL
  // ═════════════════════════════════════════════════════════════════════

  static List<int> toExcel(TxnReport r) {
    final excel = Excel.createExcel();

    final head = CellStyle(
      bold: true,
      fontColorHex: ExcelColor.white,
      backgroundColorHex: ExcelColor.fromHexString('#0D3A80'),
      horizontalAlign: HorizontalAlign.Center,
    );
    final title = CellStyle(
      bold: true,
      fontSize: 14,
      fontColorHex: ExcelColor.fromHexString('#0D3A80'),
    );
    final bold = CellStyle(bold: true);
    final totalStyle = CellStyle(
      bold: true,
      backgroundColorHex: ExcelColor.fromHexString('#E8EEF8'),
    );

    void put(Sheet s, int c, int row, Object v, [CellStyle? st]) {
      final cell = s.cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: row));
      if (v is int) {
        cell.value = IntCellValue(v);
      } else if (v is double) {
        cell.value = DoubleCellValue(double.parse(v.toStringAsFixed(2)));
      } else {
        cell.value = TextCellValue(v.toString());
      }
      if (st != null) cell.cellStyle = st;
    }

    final period = '${_dLong.format(r.from)} to ${_dLong.format(r.to)}';

    // Summary
    final sum = excel['Summary'];
    put(sum, 0, 0, '${r.title} - CDA Inventory', title);
    put(sum, 0, 1, 'Period: $period');
    put(sum, 0, 2, 'Generated: ${_stamp.format(DateTime.now())}');
    for (var i = 0; i < r.summary.length; i++) {
      put(sum, 0, 4 + i, r.summary[i].key, bold);
      put(sum, 1, 4 + i, r.summary[i].value);
    }
    sum.setColumnWidth(0, 30);
    sum.setColumnWidth(1, 26);

    void table(String name, List<_Col> cols, List<_Row> rows, _Row? totals) {
      final sh = excel[name];
      put(sh, 0, 0, '${r.title} - $name', title);
      put(sh, 0, 1, 'Period: $period');
      for (var c = 0; c < cols.length; c++) {
        put(sh, c, 3, cols[c].title, head);
        sh.setColumnWidth(c, (cols[c].flex * 13).clamp(8, 40).toDouble());
      }
      var row = 4;
      if (rows.isEmpty) {
        put(sh, 0, row, 'No records in this period');
        return;
      }
      for (final data in rows) {
        for (var c = 0; c < data.length; c++) {
          put(sh, c, row, data[c]);
        }
        row++;
      }
      if (totals != null) {
        for (var c = 0; c < totals.length; c++) {
          put(sh, c, row, totals[c], totalStyle);
        }
      }
    }

    table('Bill-wise', r.billCols, r.billRows, r.billTotals);
    table('Item-wise', r.itemCols, r.itemRows, null);

    if (excel.sheets.containsKey('Sheet1')) excel.delete('Sheet1');
    return excel.encode() ?? <int>[];
  }

  // ═════════════════════════════════════════════════════════════════════
  //  PDF
  // ═════════════════════════════════════════════════════════════════════

  static const _navy = PdfColor.fromInt(0xFF0D3A80);
  static const _muted = PdfColor.fromInt(0xFF60728C);
  static const _border = PdfColor.fromInt(0xFFD8E0EC);
  static const _zebra = PdfColor.fromInt(0xFFF4F7FB);
  static const _totalBg = PdfColor.fromInt(0xFFE8EEF8);

  static Future<pw.MemoryImage?> _logo() async {
    try {
      final data = await rootBundle.load('assets/images/logo.png');
      return pw.MemoryImage(data.buffer.asUint8List());
    } catch (_) {
      return null;
    }
  }

  static String _cellText(Object v, _Col col) {
    if (v is double) return col.money ? _plain.format(v) : v.toStringAsFixed(v % 1 == 0 ? 0 : 2);
    return v.toString();
  }

  static pw.Widget _pdfTable(List<_Col> cols, List<_Row> rows, _Row? totals) {
    if (rows.isEmpty) {
      return pw.Padding(
        padding: const pw.EdgeInsets.all(10),
        child: pw.Text('No records in this period.',
            style: const pw.TextStyle(fontSize: 9, color: _muted)),
      );
    }
    pw.Alignment align(_Col c) =>
        c.money || c.number ? pw.Alignment.centerRight : pw.Alignment.centerLeft;

    pw.Widget cell(String t, _Col c, {bool head = false, bool bold = false}) =>
        pw.Container(
          alignment: head ? pw.Alignment.center : align(c),
          padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 3),
          child: pw.Text(t,
              style: pw.TextStyle(
                  fontSize: head ? 7.5 : 7,
                  color: head ? PdfColors.white : PdfColors.black,
                  fontWeight: head || bold ? pw.FontWeight.bold : pw.FontWeight.normal)),
        );

    return pw.Table(
      border: pw.TableBorder.all(color: _border, width: 0.5),
      columnWidths: {
        for (var i = 0; i < cols.length; i++) i: pw.FlexColumnWidth(cols[i].flex),
      },
      children: [
        pw.TableRow(
          repeat: true,
          decoration: const pw.BoxDecoration(color: _navy),
          children: [for (final c in cols) cell(c.title, c, head: true)],
        ),
        for (var r = 0; r < rows.length; r++)
          pw.TableRow(
            decoration: r.isOdd ? const pw.BoxDecoration(color: _zebra) : null,
            children: [
              for (var c = 0; c < cols.length; c++)
                cell(_cellText(rows[r][c], cols[c]), cols[c]),
            ],
          ),
        if (totals != null)
          pw.TableRow(
            decoration: const pw.BoxDecoration(color: _totalBg),
            children: [
              for (var c = 0; c < cols.length; c++)
                cell(_cellText(totals[c], cols[c]), cols[c], bold: true),
            ],
          ),
      ],
    );
  }

  static Future<Uint8List> toPdf(TxnReport r) async {
    final logo = await _logo();
    final doc = pw.Document();
    final period = '${_dLong.format(r.from)}  to  ${_dLong.format(r.to)}';

    pw.Widget sectionTitle(String t) => pw.Padding(
      padding: const pw.EdgeInsets.only(top: 12, bottom: 6),
      child: pw.Text(t,
          style: pw.TextStyle(
              fontSize: 11, fontWeight: pw.FontWeight.bold, color: _navy)),
    );

    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.fromLTRB(22, 22, 22, 26),
      header: (ctx) => pw.Container(
        padding: const pw.EdgeInsets.only(bottom: 8),
        margin: const pw.EdgeInsets.only(bottom: 6),
        decoration: const pw.BoxDecoration(
            border: pw.Border(bottom: pw.BorderSide(color: _navy, width: 1.2))),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            if (logo != null) ...[
              pw.Image(logo, width: 34, height: 34),
              pw.SizedBox(width: 10),
            ],
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text('Chennai Drone Academy',
                      style: pw.TextStyle(
                          fontSize: 13, fontWeight: pw.FontWeight.bold, color: _navy)),
                  pw.Text(r.title,
                      style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
                ],
              ),
            ),
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Text('Period: $period', style: const pw.TextStyle(fontSize: 9)),
                pw.Text('Generated: ${_stamp.format(DateTime.now())}',
                    style: const pw.TextStyle(fontSize: 8, color: _muted)),
              ],
            ),
          ],
        ),
      ),
      footer: (ctx) => pw.Container(
        alignment: pw.Alignment.centerRight,
        margin: const pw.EdgeInsets.only(top: 6),
        child: pw.Text('Page ${ctx.pageNumber} of ${ctx.pagesCount}',
            style: const pw.TextStyle(fontSize: 8, color: _muted)),
      ),
      build: (ctx) => [
        sectionTitle('Summary'),
        pw.Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final e in r.summary)
              pw.Container(
                width: 150,
                padding: const pw.EdgeInsets.all(8),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: _border),
                  borderRadius: pw.BorderRadius.circular(4),
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(e.key, style: const pw.TextStyle(fontSize: 8, color: _muted)),
                    pw.SizedBox(height: 3),
                    pw.Text(e.value,
                        style: pw.TextStyle(
                            fontSize: 11, fontWeight: pw.FontWeight.bold, color: _navy)),
                  ],
                ),
              ),
          ],
        ),
        sectionTitle('Bill-wise details (${r.billRows.length})'),
        _pdfTable(r.billCols, r.billRows, r.billTotals),
        sectionTitle('Item-wise details (${r.itemRows.length})'),
        _pdfTable(r.itemCols, r.itemRows, null),
      ],
    ));

    return doc.save();
  }
}
