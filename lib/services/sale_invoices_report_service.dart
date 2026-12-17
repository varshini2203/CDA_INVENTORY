// lib/services/sale_invoices_report_service.dart
//
// "Sale Invoices" list -> themed PDF report (print / download) and a real
// Excel (.xlsx) file. Both use exactly the list the screen is showing
// (search, filters and sort already applied).

import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart' show PdfColor, PdfColors, PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;

import 'package:cda_inventory/models/invoice.dart';

class SaleInvoicesReportService {
  SaleInvoicesReportService._();

  static final DateFormat _stamp = DateFormat('dd MMM yyyy, hh:mm a');
  static final DateFormat _d = DateFormat('dd-MM-yyyy');
  static final DateFormat _file = DateFormat('dd-MM-yyyy');
  static final NumberFormat _plain =
  NumberFormat.currency(locale: 'en_IN', symbol: '', decimalDigits: 2);
  static final NumberFormat _money =
  NumberFormat.currency(locale: 'en_IN', symbol: 'Rs. ', decimalDigits: 2);

  static String fileName(String ext) =>
      'Sale_Invoices_Report_${_file.format(DateTime.now())}.$ext';

  // ── Row helpers (shared by PDF and Excel) ────────────────────────────────
  static String partyOf(Invoice i) {
    final c = i.customer?.name.trim() ?? '';
    return c.isNotEmpty ? c : (i.vendorName.trim().isEmpty ? '-' : i.vendorName.trim());
  }

  /// Payment mode of the invoice (last payment's method if any).
  static String paymentOf(Invoice i) {
    if (i.payments.isNotEmpty && i.payments.last.method.trim().isNotEmpty) {
      return i.payments.last.method.trim();
    }
    return i.paymentMode.trim().isEmpty ? '-' : i.paymentMode.trim();
  }

  static String dateOf(Invoice i) {
    final d = i.purchaseDateTime;
    if (d != null) return _d.format(d);
    return i.purchaseDate.trim().isEmpty ? '-' : i.purchaseDate.trim();
  }

  static String itemsOf(Invoice i) {
    if (i.lineItems.isEmpty) return i.productName.trim().isEmpty ? '-' : i.productName.trim();
    if (i.lineItems.length == 1) return i.lineItems.first.description;
    return '${i.lineItems.length} items';
  }

  // Cancelled invoices are listed but not counted in any total (same as the
  // Total Sales card on the screen).
  static bool _isCancelled(Invoice i) => i.status == 'Cancelled';
  static List<Invoice> _counted(List<Invoice> list) =>
      list.where((i) => !_isCancelled(i)).toList();

  /// Credit Notes (sale returns) shown as rows of the Sale report, the
  /// same as Vyapar: they are SUBTRACTED from Total / Received / Balance.
  /// The report screen passes them in as Invoice rows with this status.
  static const String creditNoteStatus = 'Credit Note';
  static bool isCreditNote(Invoice i) => i.status == creditNoteStatus;
  static double sign(Invoice i) => isCreditNote(i) ? -1 : 1;

  static String _statusOf(Invoice i) => _isCancelled(i)
      ? 'Cancelled'
      : isCreditNote(i)
      ? 'Credit Note'
      : i.effectiveStatus;

  static const List<String> _cols = [
    '#', 'Date', 'Invoice No', 'Party Name', 'Phone', 'Items',
    'Payment Mode', 'Amount', 'Received', 'Balance', 'Status',
  ];
  static const List<double> _flex = [
    0.4, 0.95, 0.85, 1.9, 1.1, 1.6, 1.15, 1.1, 1.1, 1.0, 0.85,
  ];
  static const Set<int> _moneyCols = {7, 8, 9};
  static const int _cStatus = 10;

  static List<Object> _row(int idx, Invoice i) => [
    idx + 1,
    dateOf(i),
    i.invoiceNo,
    partyOf(i),
    (i.customer?.phone ?? '').trim().isEmpty ? '-' : i.customer!.phone!.trim(),
    itemsOf(i),
    paymentOf(i),
    i.displayAmount,
    i.amountPaid,
    i.balanceDue,
    _statusOf(i),
  ];

  /// Summary numbers shown on top of both files.
  static Map<String, String> summary(List<Invoice> list) {
    double total = 0, recv = 0, bal = 0;
    var paid = 0, pending = 0, overdue = 0;
    final counted = _counted(list);
    final cancelled = list.length - counted.length;
    double credit = 0;
    var credits = 0;
    for (final i in counted) {
      total += sign(i) * i.displayAmount;
      recv += sign(i) * i.amountPaid;
      bal += sign(i) * i.balanceDue;
      if (isCreditNote(i)) {
        credit += i.displayAmount;
        credits++;
        continue;
      }
      switch (i.effectiveStatus) {
        case 'Paid':
          paid++;
          break;
        case 'Overdue':
          overdue++;
          break;
        default:
          pending++;
      }
    }
    return {
      'Invoices': '${counted.length - credits}',
      if (cancelled > 0) 'Cancelled (not counted)': '$cancelled',
      if (credits > 0) 'Credit Notes ($credits, minus)': _money.format(credit),
      'Total Sales': _money.format(total),
      'Received': _money.format(recv),
      'Balance Due': _money.format(bal),
      'Paid / Pending / Overdue': '$paid / $pending / $overdue',
    };
  }

  /// Total amount per payment mode, biggest first.
  static List<MapEntry<String, double>> byPaymentMode(List<Invoice> list) {
    final m = <String, double>{};
    for (final i in _counted(list)) {
      if (isCreditNote(i)) continue;
      final k = paymentOf(i);
      m[k] = (m[k] ?? 0) + i.displayAmount;
    }
    final e = m.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return e;
  }

  // ═════════════════════════════════════════════════════════════════════
  //  EXCEL
  // ═════════════════════════════════════════════════════════════════════
  static List<int> toExcel(List<Invoice> list, {required String filters}) {
    final excel = Excel.createExcel();
    final head = CellStyle(
      bold: true,
      fontColorHex: ExcelColor.white,
      backgroundColorHex: ExcelColor.fromHexString('#0D3A80'),
      horizontalAlign: HorizontalAlign.Center,
    );
    final title = CellStyle(
        bold: true, fontSize: 14, fontColorHex: ExcelColor.fromHexString('#0D3A80'));
    final bold = CellStyle(bold: true);
    final totalStyle = CellStyle(
        bold: true, backgroundColorHex: ExcelColor.fromHexString('#E8EEF8'));

    void put(Sheet s, int c, int r, Object v, [CellStyle? st]) {
      final cell = s.cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r));
      if (v is int) {
        cell.value = IntCellValue(v);
      } else if (v is double) {
        cell.value = DoubleCellValue(double.parse(v.toStringAsFixed(2)));
      } else {
        cell.value = TextCellValue(v.toString());
      }
      if (st != null) cell.cellStyle = st;
    }

    // Summary sheet
    final sum = excel['Summary'];
    put(sum, 0, 0, 'Sale Invoices Report - Skylynk', title);
    put(sum, 0, 1, 'Generated: ${_stamp.format(DateTime.now())}');
    put(sum, 0, 2, 'Filters: $filters');
    var r = 4;
    summary(list).forEach((k, v) {
      put(sum, 0, r, k, bold);
      put(sum, 1, r, v);
      r++;
    });
    r++;
    put(sum, 0, r, 'By Payment Mode', bold);
    r++;
    for (final e in byPaymentMode(list)) {
      put(sum, 0, r, e.key);
      put(sum, 1, r, e.value);
      r++;
    }
    sum.setColumnWidth(0, 28);
    sum.setColumnWidth(1, 24);

    // Invoices sheet
    final sh = excel['Invoices'];
    put(sh, 0, 0, 'Sale Invoices', title);
    put(sh, 0, 1, 'Filters: $filters');
    for (var c = 0; c < _cols.length; c++) {
      put(sh, c, 3, _cols[c], head);
      sh.setColumnWidth(c, (_flex[c] * 13).clamp(6, 40).toDouble());
    }
    var row = 4;
    double total = 0, recv = 0, bal = 0;
    for (var i = 0; i < list.length; i++) {
      final data = _row(i, list[i]);
      for (var c = 0; c < data.length; c++) {
        put(sh, c, row, data[c]);
      }
      if (!_isCancelled(list[i])) {
        total += sign(list[i]) * list[i].displayAmount;
        recv += sign(list[i]) * list[i].amountPaid;
        bal += sign(list[i]) * list[i].balanceDue;
      }
      row++;
    }
    final totals = <int, Object>{3: 'TOTAL', 7: total, 8: recv, 9: bal};
    for (var c = 0; c < _cols.length; c++) {
      put(sh, c, row, totals[c] ?? '', totalStyle);
    }

    if (excel.sheets.containsKey('Sheet1')) excel.delete('Sheet1');
    return excel.encode() ?? <int>[];
  }

  // ═════════════════════════════════════════════════════════════════════
  //  PDF — light-blue Skylynk theme, landscape
  // ═════════════════════════════════════════════════════════════════════
  static const _navy = PdfColor.fromInt(0xFF0F2A4A);
  static const _blue = PdfColor.fromInt(0xFF1F6FB2);
  static const _sky = PdfColor.fromInt(0xFFEAF4FD);
  static const _skyMid = PdfColor.fromInt(0xFFD2E7F9);
  static const _muted = PdfColor.fromInt(0xFF5B6B80);
  static const _border = PdfColor.fromInt(0xFFBBD8F2);
  static const _green = PdfColor.fromInt(0xFF0E9F6E);
  static const _amber = PdfColor.fromInt(0xFFB26A00);
  static const _red = PdfColor.fromInt(0xFFD62839);

  static Future<pw.MemoryImage?> _logo() async {
    for (final path in ['assets/images/skylynk.jpg', 'assets/images/logo.png']) {
      try {
        final data = await rootBundle.load(path);
        return pw.MemoryImage(data.buffer.asUint8List());
      } catch (_) {}
    }
    return null;
  }

  static String _txt(int c, Object v) {
    if (v is double) return _moneyCols.contains(c) ? _plain.format(v) : v.toStringAsFixed(2);
    return v.toString();
  }

  static PdfColor _statusColor(String s) =>
      s == 'Paid'
          ? _green
          : s == 'Overdue'
          ? _red
          : s == 'Cancelled'
          ? _muted
          : _amber;

  static Future<Uint8List> toPdf(List<Invoice> list, {required String filters}) async {
    final logo = await _logo();
    final doc = pw.Document();
    final sums = summary(list);
    final modes = byPaymentMode(list);

    double total = 0, recv = 0, bal = 0;
    for (final i in _counted(list)) {
      total += sign(i) * i.displayAmount;
      recv += sign(i) * i.amountPaid;
      bal += sign(i) * i.balanceDue;
    }

    pw.Widget cell(int c, String t,
        {bool head = false, bool bold = false, PdfColor? color}) =>
        pw.Container(
          alignment: head
              ? pw.Alignment.center
              : (_moneyCols.contains(c) || c == 0
              ? pw.Alignment.centerRight
              : pw.Alignment.centerLeft),
          padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: pw.Text(t,
              style: pw.TextStyle(
                  fontSize: head ? 7.8 : 7.6,
                  color: head ? PdfColors.white : (color ?? PdfColors.black),
                  fontWeight: head || bold ? pw.FontWeight.bold : pw.FontWeight.normal)),
        );

    final table = pw.Table(
      border: pw.TableBorder(
        horizontalInside: const pw.BorderSide(color: _border, width: 0.4),
        bottom: const pw.BorderSide(color: _border, width: 0.6),
      ),
      columnWidths: {for (var i = 0; i < _cols.length; i++) i: pw.FlexColumnWidth(_flex[i])},
      children: [
        pw.TableRow(
          repeat: true,
          decoration: const pw.BoxDecoration(color: _navy),
          children: [for (var c = 0; c < _cols.length; c++) cell(c, _cols[c], head: true)],
        ),
        for (var i = 0; i < list.length; i++)
              () {
            final data = _row(i, list[i]);
            final st = _statusOf(list[i]);
            return pw.TableRow(
              decoration: i.isOdd ? const pw.BoxDecoration(color: _sky) : null,
              children: [
                for (var c = 0; c < data.length; c++)
                  cell(c, _txt(c, data[c]),
                      bold: c == 2 || c == _cStatus || c == 7,
                      color: c == _cStatus ? _statusColor(st) : null),
              ],
            );
          }(),
        pw.TableRow(
          decoration: const pw.BoxDecoration(color: _skyMid),
          children: [
            for (var c = 0; c < _cols.length; c++)
              cell(
                  c,
                  c == 3
                      ? 'TOTAL'
                      : c == 7
                      ? _plain.format(total)
                      : c == 8
                      ? _plain.format(recv)
                      : c == 9
                      ? _plain.format(bal)
                      : '',
                  bold: true,
                  color: _navy),
          ],
        ),
      ],
    );

    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.fromLTRB(24, 20, 24, 24),
      header: (ctx) => pw.Container(
        margin: const pw.EdgeInsets.only(bottom: 10),
        padding: const pw.EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: pw.BoxDecoration(
          color: _navy,
          borderRadius: pw.BorderRadius.circular(6),
        ),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            if (logo != null) ...[
              pw.Container(
                width: 38,
                height: 38,
                padding: const pw.EdgeInsets.all(3),
                decoration: pw.BoxDecoration(
                    color: PdfColors.white, borderRadius: pw.BorderRadius.circular(6)),
                child: pw.Image(logo, fit: pw.BoxFit.contain),
              ),
              pw.SizedBox(width: 10),
            ],
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text('SKYLYNK',
                      style: pw.TextStyle(
                          color: PdfColors.white,
                          fontSize: 14,
                          fontWeight: pw.FontWeight.bold,
                          letterSpacing: 1.5)),
                  pw.Text('Sale Invoices Report',
                      style: const pw.TextStyle(
                          color: PdfColor.fromInt(0xFFC9D6E8), fontSize: 10)),
                ],
              ),
            ),
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Text('Generated: ${_stamp.format(DateTime.now())}',
                    style: const pw.TextStyle(
                        color: PdfColor.fromInt(0xFFC9D6E8), fontSize: 8.5)),
                pw.SizedBox(
                  width: 320,
                  child: pw.Text(filters,
                      textAlign: pw.TextAlign.right,
                      style: const pw.TextStyle(
                          color: PdfColor.fromInt(0xFFC9D6E8), fontSize: 8)),
                ),
              ],
            ),
          ],
        ),
      ),
      footer: (ctx) => pw.Container(
        margin: const pw.EdgeInsets.only(top: 8),
        padding: const pw.EdgeInsets.only(top: 4),
        decoration: const pw.BoxDecoration(
            border: pw.Border(top: pw.BorderSide(color: _border, width: 0.6))),
        child: pw.Row(
          children: [
            pw.Text('Skylynk  |  Chennai Drone Academy',
                style: const pw.TextStyle(fontSize: 8, color: _muted)),
            pw.Spacer(),
            pw.Text('Page ${ctx.pageNumber} of ${ctx.pagesCount}',
                style: const pw.TextStyle(fontSize: 8, color: _muted)),
          ],
        ),
      ),
      build: (ctx) => [
        // Summary cards
        pw.Row(
          children: [
            for (final e in sums.entries) ...[
              pw.Expanded(
                child: pw.Container(
                  padding: const pw.EdgeInsets.all(8),
                  decoration: const pw.BoxDecoration(
                    color: _sky,
                    // No borderRadius: the pdf package rejects it on a
                    // one-sided border.
                    border: pw.Border(left: pw.BorderSide(color: _blue, width: 3)),
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(e.key, style: const pw.TextStyle(fontSize: 7.5, color: _muted)),
                      pw.SizedBox(height: 3),
                      pw.Text(e.value,
                          style: pw.TextStyle(
                              fontSize: 10.5, fontWeight: pw.FontWeight.bold, color: _navy)),
                    ],
                  ),
                ),
              ),
              pw.SizedBox(width: 6),
            ],
          ],
        ),
        if (modes.isNotEmpty) ...[
          pw.SizedBox(height: 8),
          pw.Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              pw.Text('By payment mode:',
                  style: pw.TextStyle(
                      fontSize: 8, fontWeight: pw.FontWeight.bold, color: _navy)),
              for (final m in modes)
                pw.Container(
                  padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: pw.BoxDecoration(
                    border: pw.Border.all(color: _border),
                    borderRadius: pw.BorderRadius.circular(8),
                  ),
                  child: pw.Text('${m.key}: ${_money.format(m.value)}',
                      style: const pw.TextStyle(fontSize: 7.5, color: _navy)),
                ),
            ],
          ),
        ],
        pw.SizedBox(height: 10),
        if (list.isEmpty)
          pw.Text('No invoices for these filters.',
              style: const pw.TextStyle(fontSize: 9, color: _muted))
        else
          table,
      ],
    ));

    return doc.save();
  }
}