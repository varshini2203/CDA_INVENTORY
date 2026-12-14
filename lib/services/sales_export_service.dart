// lib/services/sales_export_service.dart
//
// One export helper for every Sales module list
// (Sale Invoices · Estimate/Quotation · Proforma · Payment-In · Sale Order ·
//  Delivery Challan · Sale Return/Credit Note):
//
//   SalesExportService.excel(...)  → real .xlsx file (numbers stay numbers,
//                                    bold header, total row) — downloaded
//   SalesExportService.pdf(...)    → company-header report PDF with the same
//                                    columns + totals — print / save dialog
//
// Rows are List<Object?>: a num is written as a number in Excel and as
// "Rs. 1,234.00" (or a plain count) in the PDF.

import 'package:excel/excel.dart' as xl;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'excel_export_service.dart' show ExcelExportService;

class SalesExportService {
  SalesExportService._();

  static const _companyName = 'SKYLYNK';
  static const _companyLine = 'No 63 West Karikalan Street, Adambakkam , Chennai · Ph: 9566145003';
  static const _companyGstin = 'GSTIN: 33FISPK9632P1Z9';

  static const _accent = PdfColor.fromInt(0xFF1BA1E2);
  static const _ink = PdfColor.fromInt(0xFF111827);
  static const _muted = PdfColor.fromInt(0xFF4B5563);
  static const _rowAlt = PdfColor.fromInt(0xFFF3F8FC);

  static String _today() {
    final d = DateTime.now();
    return '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';
  }

  static String _money(num v) {
    final neg = v < 0;
    final parts = v.abs().toStringAsFixed(2).split('.');
    var whole = parts[0];
    if (whole.length > 3) {
      final last3 = whole.substring(whole.length - 3);
      var rest = whole.substring(0, whole.length - 3);
      final groups = <String>[];
      while (rest.length > 2) {
        groups.insert(0, rest.substring(rest.length - 2));
        rest = rest.substring(0, rest.length - 2);
      }
      if (rest.isNotEmpty) groups.insert(0, rest);
      whole = '${groups.join(',')},$last3';
    }
    return '${neg ? '-' : ''}Rs. $whole.${parts[1]}';
  }

  static String _fileSafe(String s) => s.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_').replaceAll(RegExp(r'_+$'), '');

  /// Columns in [moneyCols] are shown as money in the PDF; other numbers as
  /// plain counts. Columns in [sumCols] get a total in the last row.
  static List<Object?> _totalRow(List<String> headers, List<List<Object?>> rows, Set<int> sumCols) {
    final out = List<Object?>.filled(headers.length, null);
    out[0] = 'TOTAL';
    for (final c in sumCols) {
      num t = 0;
      for (final r in rows) {
        final v = c < r.length ? r[c] : null;
        if (v is num) t += v;
      }
      out[c] = t;
    }
    return out;
  }

  // ── Excel ───────────────────────────────────────────────────────────────
  static Future<void> excel({
    required String title,
    required List<String> headers,
    required List<List<Object?>> rows,
    Set<int> sumCols = const {},
    List<MapEntry<String, String>> summary = const [],
  }) async {
    final book = xl.Excel.createExcel();
    final sheetName = title.length > 28 ? title.substring(0, 28) : title;
    final safeName = sheetName.replaceAll(RegExp(r'[\\/*?:\[\]]'), ' ');
    final sheet = book[safeName];

    final bold = xl.CellStyle(bold: true);
    final head = xl.CellStyle(
      bold: true,
      fontColorHex: xl.ExcelColor.white,
      backgroundColorHex: xl.ExcelColor.fromHexString('#1BA1E2'),
    );

    var r = 0;
    void put(int c, Object? v, {xl.CellStyle? style}) {
      final cell = sheet.cell(xl.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r));
      if (v is int) {
        cell.value = xl.IntCellValue(v);
      } else if (v is num) {
        cell.value = xl.DoubleCellValue(double.parse(v.toStringAsFixed(2)));
      } else {
        cell.value = xl.TextCellValue(v?.toString() ?? '');
      }
      if (style != null) cell.cellStyle = style;
    }

    put(0, '$_companyName — $title', style: bold);
    r++;
    put(0, 'Exported on ${_today()} · ${rows.length} record(s)');
    r++;
    for (final s in summary) {
      put(0, s.key);
      put(1, s.value, style: bold);
      r++;
    }
    r++;
    for (var c = 0; c < headers.length; c++) {
      put(c, headers[c], style: head);
    }
    r++;
    for (final row in rows) {
      for (var c = 0; c < headers.length; c++) {
        put(c, c < row.length ? row[c] : null);
      }
      r++;
    }
    if (sumCols.isNotEmpty && rows.isNotEmpty) {
      final t = _totalRow(headers, rows, sumCols);
      for (var c = 0; c < headers.length; c++) {
        put(c, t[c], style: bold);
      }
    }
    for (var c = 0; c < headers.length; c++) {
      sheet.setColumnWidth(c, c == 0 ? 16 : 20);
    }
    if (safeName != 'Sheet1' && book.sheets.containsKey('Sheet1')) book.delete('Sheet1');

    final bytes = book.encode() ?? <int>[];
    await ExcelExportService.download(bytes, '${_fileSafe(title)}_${_today()}.xlsx');
  }

  // ── PDF ─────────────────────────────────────────────────────────────────
  static Future<void> pdf({
    required String title,
    required List<String> headers,
    required List<List<Object?>> rows,
    Set<int> moneyCols = const {},
    Set<int> sumCols = const {},
    List<MapEntry<String, String>> summary = const [],
  }) async {
    String fmt(int c, Object? v) {
      if (v == null) return '';
      if (v is num) return moneyCols.contains(c) ? _money(v) : (v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(2));
      return v.toString();
    }

    final data = [
      for (final r in rows) [for (var c = 0; c < headers.length; c++) fmt(c, c < r.length ? r[c] : null)],
    ];
    final total = sumCols.isNotEmpty && rows.isNotEmpty ? _totalRow(headers, rows, sumCols) : null;
    final numeric = <int>{
      for (var c = 0; c < headers.length; c++)
        if (rows.isNotEmpty && rows.any((r) => c < r.length && r[c] is num)) c,
    };

    final doc = pw.Document(title: title);
    doc.addPage(pw.MultiPage(
      pageFormat: headers.length > 6 ? PdfPageFormat.a4.landscape : PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(24),
      header: (ctx) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Expanded(
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Text(title, style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold, color: _ink)),
              pw.SizedBox(height: 2),
              pw.Text('Exported on ${_today()} · ${rows.length} record(s)',
                  style: const pw.TextStyle(fontSize: 8.5, color: _muted)),
            ]),
          ),
          pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
            pw.Text(_companyName, style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold, color: _accent)),
            pw.Text(_companyLine, style: const pw.TextStyle(fontSize: 7.5, color: _muted)),
            pw.Text(_companyGstin, style: const pw.TextStyle(fontSize: 7.5, color: _muted)),
          ]),
        ]),
        pw.Container(height: 1.2, color: _accent, margin: const pw.EdgeInsets.only(top: 6, bottom: 8)),
      ]),
      footer: (ctx) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text('Page ${ctx.pageNumber} of ${ctx.pagesCount}', style: const pw.TextStyle(fontSize: 7.5, color: _muted)),
      ),
      build: (_) => [
        if (summary.isNotEmpty)
          pw.Container(
            margin: const pw.EdgeInsets.only(bottom: 10),
            child: pw.Wrap(spacing: 10, runSpacing: 6, children: [
              for (final s in summary)
                pw.Container(
                  padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                  decoration: pw.BoxDecoration(
                    color: _rowAlt,
                    border: pw.Border.all(color: PdfColor.fromInt(0xFFD5E6F3), width: 0.6),
                    borderRadius: pw.BorderRadius.circular(4),
                  ),
                  child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                    pw.Text(s.key, style: const pw.TextStyle(fontSize: 7.5, color: _muted)),
                    pw.Text(s.value.replaceAll('₹', 'Rs. '),
                        style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: _ink)),
                  ]),
                ),
            ]),
          ),
        pw.TableHelper.fromTextArray(
          headers: headers,
          data: [
            ...data,
            if (total != null) [for (var c = 0; c < headers.length; c++) fmt(c, total[c])],
          ],
          headerStyle: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
          headerDecoration: const pw.BoxDecoration(color: _accent),
          cellStyle: const pw.TextStyle(fontSize: 8, color: _ink),
          cellAlignments: {for (final c in numeric) c: pw.Alignment.centerRight},
          headerAlignments: {for (final c in numeric) c: pw.Alignment.centerRight},
          oddRowDecoration: const pw.BoxDecoration(color: _rowAlt),
          cellPadding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
          border: pw.TableBorder.all(color: PdfColor.fromInt(0xFFD5DBE3), width: 0.4),
        ),
      ],
    ));
    final bytes = await doc.save();
    await Printing.layoutPdf(name: '${_fileSafe(title)}_${_today()}.pdf', onLayout: (_) async => bytes);
  }
}