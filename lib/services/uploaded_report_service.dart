// lib/services/uploaded_report_service.dart
//
// "Uploaded" data for report pages (Stock summary, Stock Summary By Item
// Category, Item Batch, Item Serial, Item Wise Discount …) — same idea as
// the Bank Statement page: upload a Vyapar Excel / PDF, keep the files,
// add / edit / delete rows, export Excel / PDF.
//
// Firestore:
//   uploaded_reports/{reportId}            headers: [..], updated_at
//   uploaded_reports/{reportId}/rows/{id}  cells: [..], seq, file_id
//   uploaded_reports/{reportId}/files/{id} name, type, size, rows, data_b64, uploaded_by, uploaded_at

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart' show ZipDecoder;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:excel/excel.dart' as xl;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'package:cda_inventory/services/bank_statement_service.dart' show BankFile;
import 'package:cda_inventory/services/current_user_service.dart';

class UrRow {
  final String? id;
  final List<String> cells;
  final String? fileId;
  final DateTime? created; // when the row was uploaded / added
  const UrRow({this.id, required this.cells, this.fileId, this.created});
}

class UrData {
  final List<String> headers;
  final List<UrRow> rows;
  final List<BankFile> files;
  const UrData(this.headers, this.rows, this.files);
}

class UploadedReportService {
  UploadedReportService._();

  static const int maxFileBytes = 700 * 1024;

  static DocumentReference<Map<String, dynamic>> _doc(String id) =>
      FirebaseFirestore.instance.collection('uploaded_reports').doc(id);
  static CollectionReference<Map<String, dynamic>> _rows(String id) => _doc(id).collection('rows');
  static CollectionReference<Map<String, dynamic>> _files(String id) => _doc(id).collection('files');

  // ── Read ─────────────────────────────────────────────────────────────────
  static Future<UrData> load(String reportId) async {
    final r = await Future.wait([_doc(reportId).get(), _rows(reportId).get(), _files(reportId).get()]);
    final doc = (r[0] as DocumentSnapshot<Map<String, dynamic>>).data();
    final headers = [for (final h in (doc?['headers'] as List? ?? const [])) '$h'];

    final rowDocs = (r[1] as QuerySnapshot<Map<String, dynamic>>).docs.toList()
      ..sort((a, b) => ((a.data()['seq'] as num?) ?? 0).compareTo((b.data()['seq'] as num?) ?? 0));
    final rows = [
      for (final d in rowDocs)
        UrRow(
          id: d.id,
          cells: _fit([for (final c in (d.data()['cells'] as List? ?? const [])) '$c'], headers.length),
          fileId: d.data()['file_id']?.toString(),
          created: (d.data()['seq'] as num?) == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch((d.data()['seq'] as num).toInt() ~/ 1000),
        ),
    ];
    final files = (r[2] as QuerySnapshot<Map<String, dynamic>>).docs.map(BankFile.fromDoc).toList()
      ..sort((a, b) => (b.uploadedAt ?? DateTime(2000)).compareTo(a.uploadedAt ?? DateTime(2000)));
    return UrData(headers, rows, files);
  }

  static List<String> _fit(List<String> cells, int n) {
    if (cells.length >= n) return cells.sublist(0, n);
    return [...cells, for (var i = cells.length; i < n; i++) ''];
  }

  static Future<Uint8List> fileBytes(String reportId, String fileId) async {
    final d = await _files(reportId).doc(fileId).get();
    final b64 = d.data()?['data_b64'];
    if (b64 is! String || b64.isEmpty) throw Exception('File not found');
    return base64Decode(b64);
  }

  // ── Excel reading (Vyapar xlsx files need a direct XML read) ─────────────
  static List<List<String>> _grid(Uint8List bytes) {
    try {
      return _gridFromXml(bytes);
    } catch (_) {
      final book = xl.Excel.decodeBytes(bytes);
      if (book.tables.isEmpty) throw Exception('The Excel file has no sheets');
      final sheet = book.tables.values.first;
      return [
        for (var r = 0; r < sheet.maxRows; r++)
          [for (final c in sheet.row(r)) (c?.value ?? '').toString().trim()],
      ];
    }
  }

  static String _unescape(String s) => s
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAllMapped(RegExp(r'&#(x?)([0-9a-fA-F]+);'),
          (m) => String.fromCharCode(int.parse(m[2]!, radix: m[1]!.isEmpty ? 10 : 16)))
      .replaceAll('&amp;', '&');

  static String _texts(String xml) =>
      RegExp(r'<t(?:\s[^>]*)?>([\s\S]*?)</t>').allMatches(xml).map((m) => _unescape(m[1]!)).join();

  static int _colIndex(String ref) {
    var n = 0;
    for (final ch in ref.toUpperCase().codeUnits) {
      if (ch < 65 || ch > 90) break;
      n = n * 26 + (ch - 64);
    }
    return n - 1;
  }

  static List<List<String>> _gridFromXml(Uint8List bytes) {
    final zip = ZipDecoder().decodeBytes(bytes);
    String? read(String name) {
      for (final f in zip.files) {
        if (f.isFile && f.name == name) return utf8.decode(f.content as List<int>, allowMalformed: true);
      }
      return null;
    }

    final names = [for (final f in zip.files) if (f.isFile && f.name.startsWith('xl/worksheets/sheet')) f.name]..sort();
    if (names.isEmpty) throw Exception('No sheet in the file');
    final sheetXml = read(names.first)!;

    final shared = <String>[];
    final sst = read('xl/sharedStrings.xml');
    if (sst != null) {
      for (final m in RegExp(r'<si>([\s\S]*?)</si>').allMatches(sst)) {
        shared.add(_texts(m[1]!));
      }
    }

    final grid = <List<String>>[];
    for (final rm in RegExp(r'<row\b([^>]*)>([\s\S]*?)</row>').allMatches(sheetXml)) {
      final rNum = int.tryParse(RegExp(r'\br="(\d+)"').firstMatch(rm[1]!)?.group(1) ?? '') ?? grid.length + 1;
      while (grid.length < rNum - 1) {
        grid.add(<String>[]);
      }
      final row = <String>[];
      for (final cm in RegExp(r'<c\b([^>]*?)(?:/>|>([\s\S]*?)</c>)').allMatches(rm[2]!)) {
        final attrs = cm[1]!;
        final inner = cm[2] ?? '';
        final ref = RegExp(r'\br="([A-Z]+)\d+"').firstMatch(attrs)?.group(1);
        final type = RegExp(r'\bt="(\w+)"').firstMatch(attrs)?.group(1) ?? '';
        final v = RegExp(r'<v>([\s\S]*?)</v>').firstMatch(inner)?.group(1);
        String text;
        if (type == 's') {
          final i = int.tryParse(v ?? '') ?? -1;
          text = (i >= 0 && i < shared.length) ? shared[i] : '';
        } else if (type == 'inlineStr') {
          text = _texts(inner);
        } else {
          text = _unescape(v ?? '');
        }
        final col = ref == null ? row.length : _colIndex(ref);
        while (row.length < col) {
          row.add('');
        }
        if (row.length == col) {
          row.add(text.trim());
        } else {
          row[col] = text.trim();
        }
      }
      grid.add(row);
    }
    return grid;
  }

  // ── Excel parsing (any Vyapar report export) ─────────────────────────────
  /// Header = the row (within the first 25) with the most text cells.
  /// Vyapar puts lines like "Item Category: All" / "Party Name:" above the
  /// real header, so the first filled row is not always the header.
  /// Data = every later row with something in it, except "Total" lines.
  static ({List<String> headers, List<List<String>> rows}) parseExcel(Uint8List bytes) {
    final grid = _grid(bytes);
    var h = -1, best = 1;
    for (var r = 0; r < grid.length && r < 25; r++) {
      final text = grid[r].where((c) => c.trim().isNotEmpty && number(c) == null).length;
      if (text > best) {
        best = text;
        h = r;
      }
    }
    if (h < 0) throw Exception('Could not find the header row');
    var headers = [for (final c in grid[h]) c.trim()];
    while (headers.isNotEmpty && headers.last.isEmpty) {
      headers.removeLast();
    }
    headers = [for (var i = 0; i < headers.length; i++) headers[i].isEmpty ? 'Column ${i + 1}' : headers[i]];

    final rows = <List<String>>[];
    for (var r = h + 1; r < grid.length; r++) {
      final cells = _fit([for (final c in grid[r]) c.trim()], headers.length);
      if (cells.every((c) => c.isEmpty)) continue;
      final first = cells.firstWhere((c) => c.isNotEmpty, orElse: () => '');
      if (first.toLowerCase() == 'total' || first.toLowerCase() == 'grand total') continue;
      // Summary lines under the table ("Summary", "Total Sale Amount: …")
      if (headers.length > 2 && cells.where((c) => c.isNotEmpty).length == 1 && !RegExp(r'^\d').hasMatch(first)) {
        continue;
      }
      rows.add(cells);
    }
    if (rows.isEmpty) throw Exception('No rows found in the Excel file');
    return (headers: headers, rows: rows);
  }

  // ── Upload ───────────────────────────────────────────────────────────────
  static Future<String> _saveFile(String reportId, Uint8List bytes, String name, String type, int rows) async {
    if (bytes.length > maxFileBytes) throw Exception('File is too big (max 700 KB)');
    final ref = await _files(reportId).add({
      'name': name,
      'type': type,
      'size': bytes.length,
      'rows': rows,
      'data_b64': base64Encode(bytes),
      'uploaded_by': CurrentUserService.nameSync,
      'uploaded_at': FieldValue.serverTimestamp(),
    });
    return ref.id;
  }

  /// [replace] = true removes old rows (and uses the new headers).
  /// Add mode maps columns by header name; new columns are added at the end.
  static int dateColumn(List<String> headers) => headers.indexWhere((h) => h.toLowerCase().contains('date'));

  /// [rowDate] (dd/MM/yyyy) is written into the Date column of rows that
  /// have no date (a "Date" column is added when the Excel has none).
  static Future<int> uploadExcel(String reportId, Uint8List bytes, String name,
      {required bool replace, required List<String> currentHeaders, String? rowDate}) async {
    final p = parseExcel(bytes);
    var parsed = p;
    if (rowDate != null && rowDate.isNotEmpty) {
      var hs = [...p.headers];
      var dc = dateColumn(hs);
      if (dc < 0) {
        hs = [...hs, 'Date'];
        dc = hs.length - 1;
      }
      parsed = (
      headers: hs,
      rows: [
        for (final r in p.rows)
          [
            for (var i = 0; i < hs.length; i++)
              i == dc && (i >= r.length || r[i].trim().isEmpty) ? rowDate : (i < r.length ? r[i] : ''),
          ]
      ],
      );
    }
    List<String> headers;
    List<List<String>> rows;
    if (replace || currentHeaders.isEmpty) {
      if (replace) await deleteAllRows(reportId);
      headers = parsed.headers;
      rows = parsed.rows;
    } else {
      headers = [...currentHeaders];
      for (final h in parsed.headers) {
        if (!headers.any((x) => x.toLowerCase() == h.toLowerCase())) headers.add(h);
      }
      final map = [
        for (final h in parsed.headers) headers.indexWhere((x) => x.toLowerCase() == h.toLowerCase()),
      ];
      rows = [
        for (final r in parsed.rows)
          [for (var i = 0; i < headers.length; i++) _pick(r, map, i)],
      ];
    }
    await _doc(reportId).set({'headers': headers, 'updated_at': FieldValue.serverTimestamp()}, SetOptions(merge: true));
    final fileId = await _saveFile(reportId, bytes, name, 'excel', rows.length);
    await _writeRows(reportId, rows, fileId);
    return rows.length;
  }

  static String _pick(List<String> src, List<int> map, int target) {
    final from = map.indexOf(target);
    return (from >= 0 && from < src.length) ? src[from] : '';
  }

  static Future<void> uploadPdf(String reportId, Uint8List bytes, String name) async {
    await _doc(reportId).set({'updated_at': FieldValue.serverTimestamp()}, SetOptions(merge: true));
    await _saveFile(reportId, bytes, name, 'pdf', 0);
  }

  static Future<void> _writeRows(String reportId, List<List<String>> rows, String? fileId) async {
    final base = DateTime.now().millisecondsSinceEpoch * 1000;
    for (var i = 0; i < rows.length; i += 400) {
      final batch = FirebaseFirestore.instance.batch();
      for (var j = i; j < rows.length && j < i + 400; j++) {
        batch.set(_rows(reportId).doc(), {'cells': rows[j], 'seq': base + j, 'file_id': fileId});
      }
      await batch.commit();
    }
  }

  // ── Headers / rows ───────────────────────────────────────────────────────
  static Future<void> setHeaders(String reportId, List<String> headers) =>
      _doc(reportId).set({'headers': headers, 'updated_at': FieldValue.serverTimestamp()}, SetOptions(merge: true));

  static Future<void> addRow(String reportId, List<String> cells) =>
      _rows(reportId).add({'cells': cells, 'seq': DateTime.now().millisecondsSinceEpoch * 1000, 'file_id': null});

  static Future<void> updateRow(String reportId, String id, List<String> cells) =>
      _rows(reportId).doc(id).update({'cells': cells, 'edited_by': CurrentUserService.nameSync});

  static Future<void> deleteRow(String reportId, String id) => _rows(reportId).doc(id).delete();

  static Future<void> deleteAllRows(String reportId) async {
    final snap = await _rows(reportId).get();
    await _deleteRefs(snap.docs.map((d) => d.reference).toList());
  }

  static Future<void> _deleteRefs(List<DocumentReference> refs) async {
    for (var i = 0; i < refs.length; i += 400) {
      final batch = FirebaseFirestore.instance.batch();
      for (final r in refs.skip(i).take(400)) {
        batch.delete(r);
      }
      await batch.commit();
    }
  }

  // ── Files ────────────────────────────────────────────────────────────────
  static Future<void> deleteAllFiles(String reportId) async {
    final snap = await _files(reportId).get();
    await _deleteRefs(snap.docs.map((d) => d.reference).toList());
  }

  static Future<void> renameFile(String reportId, String fileId, String name) =>
      _files(reportId).doc(fileId).update({'name': name});

  static Future<void> deleteFile(String reportId, BankFile f, {bool withRows = false}) async {
    if (f.isExcel && withRows) {
      final snap = await _rows(reportId).where('file_id', isEqualTo: f.id).get();
      await _deleteRefs(snap.docs.map((d) => d.reference).toList());
    }
    await _files(reportId).doc(f.id).delete();
  }

  // ── Number columns (right aligned + totals) ──────────────────────────────
  static double? number(String s) {
    final t = s.replaceAll(RegExp(r'[₹,%\s]|Rs\.?'), '');
    if (t.isEmpty) return null;
    return double.tryParse(t);
  }

  static Set<int> numericColumns(List<String> headers, List<UrRow> rows) {
    final out = <int>{};
    for (var c = 0; c < headers.length; c++) {
      final vals = rows.map((r) => c < r.cells.length ? r.cells[c].trim() : '').where((v) => v.isNotEmpty).toList();
      if (vals.isNotEmpty && vals.every((v) => number(v) != null)) out.add(c);
    }
    return out;
  }

  // ── Export ───────────────────────────────────────────────────────────────
  static List<int> buildExcel(String title, List<String> headers, List<UrRow> rows) {
    final book = xl.Excel.createExcel();
    final sheetName = title.length > 30 ? title.substring(0, 30) : title;
    book.rename(book.getDefaultSheet() ?? 'Sheet1', sheetName);
    final s = book[sheetName];
    final nums = numericColumns(headers, rows);
    s.appendRow([for (final h in headers) xl.TextCellValue(h)]);
    final bold = xl.CellStyle(bold: true);
    for (var c = 0; c < headers.length; c++) {
      s.cell(xl.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 0)).cellStyle = bold;
    }
    for (final r in rows) {
      s.appendRow([
        for (var c = 0; c < headers.length; c++)
          nums.contains(c) && number(r.cells[c]) != null
              ? xl.DoubleCellValue(number(r.cells[c])!)
              : (r.cells[c].isEmpty ? null : xl.TextCellValue(r.cells[c])),
      ]);
    }
    if (nums.isNotEmpty) {
      s.appendRow(<xl.CellValue?>[]);
      s.appendRow([
        for (var c = 0; c < headers.length; c++)
          c == 0
              ? xl.TextCellValue('Total')
              : nums.contains(c)
              ? xl.DoubleCellValue(rows.fold<double>(0, (a, r) => a + (number(r.cells[c]) ?? 0)))
              : null,
      ]);
    }
    for (var c = 0; c < headers.length; c++) {
      s.setColumnWidth(c, c == 0 ? 34 : 18);
    }
    return book.encode() ?? <int>[];
  }

  static String _c(String s) {
    final b = StringBuffer();
    for (final r in s.runes) {
      if (r == 0x20B9) {
        b.write('Rs.');
      } else if (r == 0x2013 || r == 0x2014) {
        b.write('-');
      } else if (r == 10 || (r >= 0x20 && r <= 0x7E) || (r >= 0xA0 && r <= 0xFF)) {
        b.writeCharCode(r);
      } else if (r != 13) {
        b.write('?');
      }
    }
    return b.toString();
  }

  static Future<Uint8List> buildPdf(String title, List<String> headers, List<UrRow> rows) async {
    final nums = numericColumns(headers, rows);
    final fmt = NumberFormat('#,##,##0.##', 'en_IN');
    String show(int c, String v) {
      if (!nums.contains(c)) return _c(v);
      final n = number(v);
      return n == null ? _c(v) : fmt.format(n);
    }

    final landscape = headers.length > 6;
    final doc = pw.Document(title: title);
    doc.addPage(pw.MultiPage(
      pageFormat: landscape ? PdfPageFormat.a4.landscape : PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(26),
      build: (ctx) => [
        pw.Text(_c(title), style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 4),
        pw.Text('Chennai Drone Academy  |  ${DateFormat('dd/MM/yyyy hh:mm a').format(DateTime.now())}',
            style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
        pw.SizedBox(height: 10),
        pw.TableHelper.fromTextArray(
          headers: [for (final h in headers) _c(h)],
          data: [
            for (final r in rows) [for (var c = 0; c < headers.length; c++) show(c, r.cells[c])],
            if (nums.isNotEmpty)
              [
                for (var c = 0; c < headers.length; c++)
                  c == 0
                      ? 'Total'
                      : nums.contains(c)
                      ? fmt.format(rows.fold<double>(0, (a, r) => a + (number(r.cells[c]) ?? 0)))
                      : '',
              ],
          ],
          headerStyle: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold),
          headerDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFFEEEEEE)),
          cellStyle: const pw.TextStyle(fontSize: 8.5),
          cellPadding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
          cellAlignments: {for (final c in nums) c: pw.Alignment.centerRight},
          border: pw.TableBorder.all(color: const PdfColor.fromInt(0xFFBDBDBD), width: 0.5),
        ),
      ],
      footer: (ctx) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text('Page ${ctx.pageNumber} of ${ctx.pagesCount}', style: const pw.TextStyle(fontSize: 8)),
      ),
    ));
    return doc.save();
  }
}