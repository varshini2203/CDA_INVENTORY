// lib/services/stock_management_export.dart
//
// PDF + Excel for the Stock Management report (Reports → Stock Management).
// Kept simple and fast so 1000+ items still export on web:
//   • no watermark / logo image on every page
//   • text cleaned to plain Latin characters (the built-in PDF font cannot
//     draw characters like "—", "≤", "×" or emoji and would fail)
//   • Excel written row by row with appendRow

import 'dart:typed_data';

import 'package:excel/excel.dart' as xl;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'package:cda_inventory/models/stock.dart';

class StockManagementExport {
  StockManagementExport._();

  static const _navy = PdfColor.fromInt(0xFF0A1628);
  static const _muted = PdfColor.fromInt(0xFF4B5563);
  static const _border = PdfColor.fromInt(0xFFD8DEE8);
  static const _alt = PdfColor.fromInt(0xFFF4F7FB);

  static const headers = [
    'S.No', 'Product', 'Type', 'Branch', 'Qty', 'Min Stock', 'Unit', 'Location', 'Status'
  ];

  static String typeOf(StockItem i) => i.category == 'fixed_asset' ? 'Fixed Asset' : 'Consumable';
  static String statusOf(StockItem i) => i.isLowStock ? 'LOW STOCK' : 'OK';

  /// Makes text safe for the standard PDF font (Latin-1 only).
  static String clean(String? s) {
    if (s == null || s.isEmpty) return '';
    final b = StringBuffer();
    for (final r in s.runes) {
      switch (r) {
        case 0x2013: case 0x2014: case 0x2212: b.write('-'); break;
        case 0x2018: case 0x2019: case 0x2032: b.write("'"); break;
        case 0x201C: case 0x201D: case 0x2033: b.write('"'); break;
        case 0x2264: b.write('<='); break;
        case 0x2265: b.write('>='); break;
        case 0x2022: case 0x00B7: b.write('-'); break;
        case 0x2026: b.write('...'); break;
        case 0x20B9: b.write('Rs.'); break;
        case 0x00A0: b.write(' '); break;
        default:
          if (r == 9 || r == 10 || r == 13) {
            b.write(' ');
          } else if (r >= 0x20 && r <= 0x7E) {
            b.writeCharCode(r);
          } else if (r >= 0xA1 && r <= 0xFF) {
            b.writeCharCode(r);
          } else {
            b.write('?');
          }
      }
    }
    return b.toString();
  }

  // ── PDF ────────────────────────────────────────────────────────────────
  static Future<Uint8List> buildPdf(List<StockItem> rows, {required String filterLabel}) async {
    final now = DateTime.now();
    final lowCount = rows.where((i) => i.isLowStock).length;
    final totalQty = rows.fold<int>(0, (s, i) => s + i.quantity);

    final data = <List<String>>[
      for (var n = 0; n < rows.length; n++)
        [
          '${n + 1}',
          clean(rows[n].productName),
          typeOf(rows[n]),
          clean(rows[n].branch),
          '${rows[n].quantity}',
          '${rows[n].minStock}',
          clean(rows[n].unit),
          clean(rows[n].location ?? '-'),
          statusOf(rows[n]),
        ],
    ];

    final doc = pw.Document(title: 'Stock Management Report', author: 'Chennai Drone Academy');
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.fromLTRB(24, 24, 24, 20),
      maxPages: 9999,
      header: (ctx) => pw.Container(
        margin: const pw.EdgeInsets.only(bottom: 10),
        padding: const pw.EdgeInsets.only(bottom: 8),
        decoration: const pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(color: _border))),
        child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
          pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text('Chennai Drone Academy',
                style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold, color: _navy)),
            pw.Text('SkyLNK Unmanned Pvt. Ltd.', style: const pw.TextStyle(fontSize: 8, color: _muted)),
          ]),
          pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
            pw.Text('Stock Management Report',
                style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold, color: _navy)),
            pw.Text('As of ${DateFormat('dd MMM yyyy, hh:mm a').format(now)}',
                style: const pw.TextStyle(fontSize: 8.5, color: _muted)),
          ]),
        ]),
      ),
      footer: (ctx) => pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
        pw.Text(clean(filterLabel), style: const pw.TextStyle(fontSize: 7.5, color: _muted)),
        pw.Text('Page ${ctx.pageNumber} of ${ctx.pagesCount}',
            style: const pw.TextStyle(fontSize: 7.5, color: _muted)),
      ]),
      build: (ctx) => [
        pw.Text('Filter: ${clean(filterLabel)}', style: const pw.TextStyle(fontSize: 9.5, color: _muted)),
        pw.SizedBox(height: 3),
        pw.Text('${rows.length} items  |  $lowCount low stock  |  Total qty $totalQty',
            style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: _navy)),
        pw.SizedBox(height: 8),
        if (data.isEmpty)
          pw.Text('No stock items match these filters.', style: const pw.TextStyle(fontSize: 10, color: _muted))
        else
          pw.TableHelper.fromTextArray(
            headers: headers,
            data: data,
            headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 8.5, color: PdfColors.white),
            headerDecoration: const pw.BoxDecoration(color: _navy),
            cellStyle: const pw.TextStyle(fontSize: 8),
            cellPadding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
            columnWidths: const {
              0: pw.FixedColumnWidth(30),
              1: pw.FlexColumnWidth(5),
              2: pw.FlexColumnWidth(1.6),
              3: pw.FlexColumnWidth(1.6),
              4: pw.FixedColumnWidth(36),
              5: pw.FixedColumnWidth(48),
              6: pw.FixedColumnWidth(40),
              7: pw.FlexColumnWidth(2),
              8: pw.FixedColumnWidth(58),
            },
            cellAlignments: const {
              0: pw.Alignment.center,
              1: pw.Alignment.centerLeft,
              2: pw.Alignment.centerLeft,
              3: pw.Alignment.centerLeft,
              4: pw.Alignment.center,
              5: pw.Alignment.center,
              6: pw.Alignment.center,
              7: pw.Alignment.centerLeft,
              8: pw.Alignment.center,
            },
            border: pw.TableBorder.all(color: _border, width: 0.5),
            oddRowDecoration: const pw.BoxDecoration(color: _alt),
          ),
      ],
    ));
    return doc.save();
  }

  // ── EXCEL ──────────────────────────────────────────────────────────────
  static List<int> buildExcel(List<StockItem> rows, {required String filterLabel}) {
    final excel = xl.Excel.createExcel();
    const sheetName = 'Stock Management';
    excel.rename(excel.getDefaultSheet() ?? 'Sheet1', sheetName);
    final sheet = excel[sheetName];

    final lowCount = rows.where((i) => i.isLowStock).length;
    sheet.appendRow([xl.TextCellValue('Stock Management Report - Chennai Drone Academy')]);
    sheet.appendRow([xl.TextCellValue('As of ${DateFormat('dd MMM yyyy, hh:mm a').format(DateTime.now())}')]);
    sheet.appendRow([xl.TextCellValue('Filter: $filterLabel')]);
    sheet.appendRow([xl.TextCellValue('${rows.length} items, $lowCount low stock')]);
    sheet.appendRow(<xl.CellValue?>[]);

    final headerRow = 5; // 0-based index of the header row
    sheet.appendRow([for (final h in headers) xl.TextCellValue(h)]);
    final hStyle = xl.CellStyle(
      bold: true,
      fontColorHex: xl.ExcelColor.white,
      backgroundColorHex: xl.ExcelColor.fromHexString('#0A1628'),
      horizontalAlign: xl.HorizontalAlign.Center,
    );
    for (var c = 0; c < headers.length; c++) {
      sheet.cell(xl.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: headerRow)).cellStyle = hStyle;
    }
    sheet.cell(xl.CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0)).cellStyle =
        xl.CellStyle(bold: true, fontSize: 14);

    for (var n = 0; n < rows.length; n++) {
      final i = rows[n];
      sheet.appendRow([
        xl.IntCellValue(n + 1),
        xl.TextCellValue(i.productName),
        xl.TextCellValue(typeOf(i)),
        xl.TextCellValue(i.branch),
        xl.IntCellValue(i.quantity),
        xl.IntCellValue(i.minStock),
        xl.TextCellValue(i.unit),
        xl.TextCellValue(i.location ?? '-'),
        xl.TextCellValue(statusOf(i)),
      ]);
    }

    const widths = [7.0, 45.0, 14.0, 14.0, 8.0, 10.0, 8.0, 18.0, 12.0];
    for (var c = 0; c < widths.length; c++) {
      sheet.setColumnWidth(c, widths[c]);
    }
    return excel.encode() ?? <int>[];
  }
}