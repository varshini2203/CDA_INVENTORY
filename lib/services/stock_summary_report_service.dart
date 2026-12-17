// lib/services/stock_summary_report_service.dart
//
// Overall Stock Summary (New Products) -> PDF and Excel.
// The screen passes the list it is showing (already filtered and sorted),
// plus a short line describing the filters, so the file matches the screen.

import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart' show PdfColor, PdfColors, PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;

import 'package:cda_inventory/models/new_product.dart';
import 'package:cda_inventory/services/new_product_service.dart';
import 'package:cda_inventory/widgets/reports/branch_filter_bar.dart';

class StockSummaryReportService {
  StockSummaryReportService._();

  static final DateFormat _stamp = DateFormat('dd MMM yyyy, hh:mm a');
  static final DateFormat _file = DateFormat('dd-MM-yyyy');
  static final NumberFormat _money =
  NumberFormat.currency(locale: 'en_IN', symbol: 'Rs. ', decimalDigits: 2);
  static final NumberFormat _plain =
  NumberFormat.currency(locale: 'en_IN', symbol: '', decimalDigits: 2);

  static String fileName(String ext) =>
      'Overall_Stock_Summary_${_file.format(DateTime.now())}.$ext';

  static String categoryOf(NewProduct p) =>
      p.category.trim().isEmpty ? 'No Category' : p.category.trim();

  static double saleValueOf(NewProduct p) => p.quantity * p.salePrice;

  /// Low stock = 1 or 2 units left (or up to the product's own minimum
  /// level when that is set higher). 0 = Out of Stock.
  static const int lowStockAt = 2;

  static String statusOf(NewProduct p) {
    if (p.quantity <= 0) return NewProductService.stockOutOfStock;
    final limit =
    p.minimumStockLevel > lowStockAt ? p.minimumStockLevel : lowStockAt;
    if (p.quantity <= limit) return NewProductService.stockLow;
    return NewProductService.stockIn;
  }

  /// Totals shown on screen and in both files.
  static Map<String, String> summary(List<NewProduct> list) {
    var qty = 0, low = 0, out = 0;
    double value = 0, saleValue = 0;
    for (final p in list) {
      qty += p.quantity;
      value += NewProductService.stockValueOf(p);
      saleValue += saleValueOf(p);
      final st = statusOf(p);
      if (st == NewProductService.stockLow) low++;
      if (st == NewProductService.stockOutOfStock) out++;
    }
    return {
      'Products': '${list.length}',
      'Total Quantity': '$qty',
      'Stock Value (Purchase)': _money.format(value),
      'Stock Value (Sale)': _money.format(saleValue),
      'Low Stock': '$low',
      'Out of Stock': '$out',
    };
  }

  // Column titles + values, shared by PDF and Excel.
  static const List<String> _cols = [
    '#',
    'Product',
    'Category',
    'Serial Nos',
    'Qty',
    'Unit',
    'Purchase Price',
    'Sale Price',
    'GST %',
    'Stock Value',
    'Sale Value',
    'Status',
    'Branch',
  ];
  static const List<double> _flex = [
    0.4, 2.6, 1.4, 2.4, 0.6, 0.6, 1.2, 1.2, 0.7, 1.3, 1.3, 1.0, 1.1,
  ];
  static const Set<int> _numCols = {0, 4, 8};
  static const Set<int> _moneyCols = {6, 7, 9, 10};

  // Column positions used for colours and totals.
  static const int _cQty = 4;
  static const int _cValue = 9;
  static const int _cSaleValue = 10;
  static const int _cStatus = 11;

  static String _dash(String v) => v.trim().isEmpty ? '-' : v.trim();

  static List<Object> _row(int i, NewProduct p) => [
    i + 1,
    p.productName,
    categoryOf(p),
    p.serialNumbers.isEmpty ? '-' : p.serialNumbers.join(', '),
    p.quantity,
    _dash(p.unit),
    p.purchaseCost,
    p.salePrice,
    p.gstRate,
    NewProductService.stockValueOf(p),
    saleValueOf(p),
    statusOf(p),
    p.branch.isEmpty ? '-' : branchDisplayName(p.branch),
  ];

  // ═════════════════════════════════════════════════════════════════════
  //  EXCEL
  // ═════════════════════════════════════════════════════════════════════
  static List<int> toExcel(List<NewProduct> list, {required String filters}) {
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
    final lowStyle = CellStyle(
      fontColorHex: ExcelColor.fromHexString('#B26A00'),
      bold: true,
    );
    final outStyle = CellStyle(
      fontColorHex: ExcelColor.fromHexString('#D62839'),
      bold: true,
    );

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
    put(sum, 0, 0, 'Overall Stock Summary - CDA Inventory', title);
    put(sum, 0, 1, 'Generated: ${_stamp.format(DateTime.now())}');
    put(sum, 0, 2, 'Filters: $filters');
    var r = 4;
    summary(list).forEach((k, v) {
      put(sum, 0, r, k, bold);
      put(sum, 1, r, v);
      r++;
    });
    sum.setColumnWidth(0, 28);
    sum.setColumnWidth(1, 26);

    // Stock sheet
    final sh = excel['Stock'];
    put(sh, 0, 0, 'Overall Stock Summary', title);
    put(sh, 0, 1, 'Filters: $filters');
    for (var c = 0; c < _cols.length; c++) {
      put(sh, c, 3, _cols[c], head);
      sh.setColumnWidth(c, (_flex[c] * 13).clamp(6, 40).toDouble());
    }
    var row = 4;
    var qty = 0;
    double value = 0, saleValue = 0;
    for (var i = 0; i < list.length; i++) {
      final p = list[i];
      final data = _row(i, p);
      final st = statusOf(p);
      for (var c = 0; c < data.length; c++) {
        CellStyle? style;
        if (c == _cStatus && st == NewProductService.stockLow) style = lowStyle;
        if (c == _cStatus && st == NewProductService.stockOutOfStock) style = outStyle;
        put(sh, c, row, data[c], style);
      }
      qty += p.quantity;
      value += NewProductService.stockValueOf(p);
      saleValue += saleValueOf(p);
      row++;
    }
    if (list.isEmpty) {
      put(sh, 0, row, 'No products for these filters');
    } else {
      final totals = <int, Object>{
        1: 'TOTAL',
        _cQty: qty,
        _cValue: value,
        _cSaleValue: saleValue,
      };
      for (var c = 0; c < _cols.length; c++) {
        put(sh, c, row, totals[c] ?? '', totalStyle);
      }
    }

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
  static const _amber = PdfColor.fromInt(0xFFB26A00);
  static const _red = PdfColor.fromInt(0xFFD62839);
  static const _green = PdfColor.fromInt(0xFF00A96E);

  static Future<pw.MemoryImage?> _logo() async {
    try {
      final data = await rootBundle.load('assets/images/logo.png');
      return pw.MemoryImage(data.buffer.asUint8List());
    } catch (_) {
      return null;
    }
  }

  static String _txt(int c, Object v) {
    if (v is double) {
      if (_moneyCols.contains(c)) return _plain.format(v);
      return v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(2);
    }
    return v.toString();
  }

  static Future<Uint8List> toPdf(List<NewProduct> list, {required String filters}) async {
    final logo = await _logo();
    final doc = pw.Document();
    final sums = summary(list);

    pw.Widget cell(int c, String t,
        {bool head = false, bool bold = false, PdfColor? color}) =>
        pw.Container(
          alignment: head
              ? pw.Alignment.center
              : (_numCols.contains(c) || _moneyCols.contains(c)
              ? pw.Alignment.centerRight
              : pw.Alignment.centerLeft),
          padding: const pw.EdgeInsets.symmetric(horizontal: 2.5, vertical: 3),
          child: pw.Text(t,
              style: pw.TextStyle(
                  fontSize: head ? 6.8 : 6.5,
                  color: head ? PdfColors.white : (color ?? PdfColors.black),
                  fontWeight:
                  head || bold ? pw.FontWeight.bold : pw.FontWeight.normal)),
        );

    var qty = 0;
    double value = 0, saleValue = 0;
    for (final p in list) {
      qty += p.quantity;
      value += NewProductService.stockValueOf(p);
      saleValue += saleValueOf(p);
    }

    final table = list.isEmpty
        ? pw.Padding(
      padding: const pw.EdgeInsets.all(10),
      child: pw.Text('No products for these filters.',
          style: const pw.TextStyle(fontSize: 9, color: _muted)),
    )
        : pw.Table(
      border: pw.TableBorder.all(color: _border, width: 0.5),
      columnWidths: {
        for (var i = 0; i < _cols.length; i++) i: pw.FlexColumnWidth(_flex[i]),
      },
      children: [
        pw.TableRow(
          repeat: true,
          decoration: const pw.BoxDecoration(color: _navy),
          children: [
            for (var c = 0; c < _cols.length; c++) cell(c, _cols[c], head: true)
          ],
        ),
        for (var i = 0; i < list.length; i++)
              () {
            final p = list[i];
            final data = _row(i, p);
            final st = statusOf(p);
            final stColor = st == NewProductService.stockOutOfStock
                ? _red
                : (st == NewProductService.stockLow ? _amber : _green);
            return pw.TableRow(
              decoration: i.isOdd ? const pw.BoxDecoration(color: _zebra) : null,
              children: [
                for (var c = 0; c < data.length; c++)
                  cell(c, _txt(c, data[c]),
                      bold: c == _cStatus, color: c == _cStatus ? stColor : null),
              ],
            );
          }(),
        pw.TableRow(
          decoration: const pw.BoxDecoration(color: _totalBg),
          children: [
            for (var c = 0; c < _cols.length; c++)
              cell(
                  c,
                  c == 1
                      ? 'TOTAL'
                      : c == _cQty
                      ? '$qty'
                      : c == _cValue
                      ? _plain.format(value)
                      : c == _cSaleValue
                      ? _plain.format(saleValue)
                      : '',
                  bold: true),
          ],
        ),
      ],
    );

    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.fromLTRB(18, 20, 18, 24),
      header: (ctx) => pw.Container(
        padding: const pw.EdgeInsets.only(bottom: 8),
        margin: const pw.EdgeInsets.only(bottom: 6),
        decoration: const pw.BoxDecoration(
            border: pw.Border(bottom: pw.BorderSide(color: _navy, width: 1.2))),
        child: pw.Row(
          children: [
            if (logo != null) ...[
              pw.Image(logo, width: 32, height: 32),
              pw.SizedBox(width: 10),
            ],
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text('Chennai Drone Academy',
                      style: pw.TextStyle(
                          fontSize: 13, fontWeight: pw.FontWeight.bold, color: _navy)),
                  pw.Text('Overall Stock Summary',
                      style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
                ],
              ),
            ),
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Text('Generated: ${_stamp.format(DateTime.now())}',
                    style: const pw.TextStyle(fontSize: 8.5)),
                pw.SizedBox(
                  width: 300,
                  child: pw.Text('Filters: $filters',
                      textAlign: pw.TextAlign.right,
                      style: const pw.TextStyle(fontSize: 8, color: _muted)),
                ),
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
        pw.Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final e in sums.entries)
              pw.Container(
                width: 125,
                padding: const pw.EdgeInsets.all(7),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: _border),
                  borderRadius: pw.BorderRadius.circular(4),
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
          ],
        ),
        pw.SizedBox(height: 12),
        table,
      ],
    ));

    return doc.save();
  }
}