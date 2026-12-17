// lib/services/bank_statement_service.dart
//
// Bank-wise statements for Reports → Details → Bank Statement.
// Nothing is built into the code — everything is uploaded from the page.
//
// Firestore:
//   bank_statements/{bankKey}/entries/{id}
//       date (dd/MM/yyyy), date_ts, details, withdrawal, deposit,
//       description, file_id (Excel it came from, or null = added by hand)
//   bank_statements/{bankKey}/files/{id}
//       name, type ('excel' | 'pdf'), size, data_b64, rows,
//       uploaded_by, uploaded_at
//
// Export builds Excel / PDF in the same layout as the Vyapar bank statement
// (so an exported Excel can be uploaded again).

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart' show ZipDecoder;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:excel/excel.dart' as xl;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'package:cda_inventory/services/current_user_service.dart';

class BankEntry {
  final String? id;
  final DateTime date;
  final String details;
  final double withdrawal;
  final double deposit;
  final String description;
  final String? fileId;

  const BankEntry({
    this.id,
    required this.date,
    required this.details,
    this.withdrawal = 0,
    this.deposit = 0,
    this.description = '',
    this.fileId,
  });

  Map<String, dynamic> toMap() => {
    'date': DateFormat('dd/MM/yyyy').format(date),
    'date_ts': Timestamp.fromDate(date),
    'details': details,
    'withdrawal': withdrawal,
    'deposit': deposit,
    'description': description,
    'file_id': fileId,
  };

  static BankEntry? fromDoc(DocumentSnapshot<Map<String, dynamic>> d) {
    final m = d.data() ?? {};
    final date = (m['date_ts'] as Timestamp?)?.toDate() ?? BankStatementService.parseDate('${m['date'] ?? ''}');
    if (date == null) return null;
    double n(dynamic v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;
    return BankEntry(
      id: d.id,
      date: DateTime(date.year, date.month, date.day),
      details: '${m['details'] ?? ''}',
      withdrawal: n(m['withdrawal']),
      deposit: n(m['deposit']),
      description: '${m['description'] ?? ''}',
      fileId: m['file_id']?.toString(),
    );
  }
}

class BankFile {
  final String id;
  final String name;
  final String type; // excel | pdf
  final int size;
  final int rows;
  final String? uploadedBy;
  final DateTime? uploadedAt;

  const BankFile({
    required this.id,
    required this.name,
    required this.type,
    this.size = 0,
    this.rows = 0,
    this.uploadedBy,
    this.uploadedAt,
  });

  bool get isExcel => type == 'excel';

  static BankFile fromDoc(DocumentSnapshot<Map<String, dynamic>> d) {
    final m = d.data() ?? {};
    return BankFile(
      id: d.id,
      name: '${m['name'] ?? 'file'}',
      type: '${m['type'] ?? 'pdf'}',
      size: (m['size'] as num?)?.toInt() ?? 0,
      rows: (m['rows'] as num?)?.toInt() ?? 0,
      uploadedBy: m['uploaded_by']?.toString(),
      uploadedAt: (m['uploaded_at'] as Timestamp?)?.toDate(),
    );
  }
}

class BankStatementService {
  BankStatementService._();

  /// Same names and order as the Vyapar bank list.
  static const banks = [
    'Axis Bank',
    'axis bank card machine',
    'INDIAN BANK',
    'Indian bank - Razorpay',
    'JP HDFC',
    'JP indian',
    'Razorpay Account (INDIAN BANK)',
  ];

  /// Firestore keeps one file per document, so files must stay under ~700 KB.
  static const int maxFileBytes = 700 * 1024;

  static String keyOf(String bank) =>
      bank.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');

  static DocumentReference<Map<String, dynamic>> _bankDoc(String bank) =>
      FirebaseFirestore.instance.collection('bank_statements').doc(keyOf(bank));
  static CollectionReference<Map<String, dynamic>> _entries(String bank) => _bankDoc(bank).collection('entries');
  static CollectionReference<Map<String, dynamic>> _files(String bank) => _bankDoc(bank).collection('files');

  static DateTime? parseDate(String s) {
    final t = s.trim();
    if (t.isEmpty) return null;
    // Excel date serial (e.g. 46051)
    final serial = double.tryParse(t);
    if (serial != null) {
      if (serial < 20000 || serial > 80000) return null;
      final d = DateTime(1899, 12, 30).add(Duration(days: serial.floor()));
      return DateTime(d.year, d.month, d.day);
    }
    for (final f in ['dd/MM/yyyy', 'd/M/yyyy', 'dd-MM-yyyy', 'd-M-yyyy']) {
      try {
        return DateFormat(f).parseStrict(t);
      } catch (_) {}
    }
    final iso = DateTime.tryParse(t);
    return iso == null ? null : DateTime(iso.year, iso.month, iso.day);
  }

  // ── Read ─────────────────────────────────────────────────────────────────
  static Future<List<BankEntry>> entries(String bank) async {
    final snap = await _entries(bank).get();
    final list = snap.docs.map(BankEntry.fromDoc).whereType<BankEntry>().toList();
    // Oldest first; same day keeps upload order (doc ids are time-ordered by "seq").
    final seq = {for (final d in snap.docs) d.id: (d.data()['seq'] as num?)?.toInt() ?? 0};
    list.sort((a, b) {
      final c = a.date.compareTo(b.date);
      return c != 0 ? c : (seq[a.id] ?? 0).compareTo(seq[b.id] ?? 0);
    });
    return list;
  }

  static Future<List<BankFile>> files(String bank) async {
    final snap = await _files(bank).get();
    final list = snap.docs.map(BankFile.fromDoc).toList()
      ..sort((a, b) => (b.uploadedAt ?? DateTime(2000)).compareTo(a.uploadedAt ?? DateTime(2000)));
    return list;
  }

  static Future<Uint8List> fileBytes(String bank, String fileId) async {
    final d = await _files(bank).doc(fileId).get();
    final b64 = d.data()?['data_b64'];
    if (b64 is! String || b64.isEmpty) throw Exception('File not found');
    return base64Decode(b64);
  }

  // ── Excel parsing (Vyapar "Bank Statement" export) ───────────────────────
  /// Reads the first sheet as text rows. Vyapar's xlsx files have a style
  /// the `excel` package cannot open ("custom numFmtId starts at 164…"),
  /// so the sheet XML is read directly; the `excel` package is the fallback.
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

  static List<BankEntry> parseExcel(Uint8List bytes) {
    final grid = _grid(bytes);
    if (grid.isEmpty) throw Exception('The Excel file is empty');

    String cell(List<String> row, int i) => (i < 0 || i >= row.length) ? '' : row[i];
    double money(String s) => double.tryParse(s.replaceAll(RegExp(r'[^0-9.\-]'), '')) ?? 0;

    var headerAt = -1;
    var cDate = -1, cDet = -1, cW = -1, cD = -1, cDesc = -1;
    for (var r = 0; r < grid.length && r < 15; r++) {
      final row = grid[r];
      final h = [for (var i = 0; i < row.length; i++) cell(row, i).toLowerCase()];
      final di = h.indexWhere((x) => x == 'date');
      if (di < 0) continue;
      headerAt = r;
      cDate = di;
      cDet = h.indexWhere((x) => x.contains('transaction') || x.contains('details') || x.contains('particular'));
      cW = h.indexWhere((x) => x.startsWith('withdraw') || x.contains('debit'));
      cD = h.indexWhere((x) => x.startsWith('deposit') || x.contains('credit'));
      cDesc = h.indexWhere((x) => x.startsWith('description') || x.contains('narration') || x.contains('remark'));
      break;
    }
    if (headerAt < 0 || cDet < 0 || (cW < 0 && cD < 0)) {
      throw Exception('Could not find the columns Date, Transaction Details, Withdrawal and Deposit');
    }

    final out = <BankEntry>[];
    for (var r = headerAt + 1; r < grid.length; r++) {
      final row = grid[r];
      final det = cell(row, cDet);
      if (det.isEmpty || det.toLowerCase() == 'total') continue;
      final d = parseDate(cell(row, cDate));
      if (d == null) continue;
      out.add(BankEntry(
        date: d,
        details: det,
        withdrawal: money(cell(row, cW)),
        deposit: money(cell(row, cD)),
        description: cell(row, cDesc),
      ));
    }
    if (out.isEmpty) throw Exception('No transactions found in the Excel file');
    return out;
  }

  // ── Upload ───────────────────────────────────────────────────────────────
  static Future<String> _saveFile(String bank, Uint8List bytes, String name, String type, int rows) async {
    if (bytes.length > maxFileBytes) throw Exception('File is too big (max 700 KB)');
    await _bankDoc(bank).set({'bank': bank, 'updated_at': FieldValue.serverTimestamp()}, SetOptions(merge: true));
    final ref = await _files(bank).add({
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

  /// Uploads an Excel: keeps the file and loads its rows into the statement.
  /// [replace] = true removes all existing rows of the bank first.
  static Future<int> uploadExcel(String bank, Uint8List bytes, String name, {required bool replace}) async {
    final rows = parseExcel(bytes); // fail early if the format is wrong
    if (replace) await deleteAllEntries(bank);
    final fileId = await _saveFile(bank, bytes, name, 'excel', rows.length);
    await _writeEntries(bank, [
      for (final e in rows)
        BankEntry(
          date: e.date,
          details: e.details,
          withdrawal: e.withdrawal,
          deposit: e.deposit,
          description: e.description,
          fileId: fileId,
        ),
    ]);
    return rows.length;
  }

  static Future<void> uploadPdf(String bank, Uint8List bytes, String name) =>
      _saveFile(bank, bytes, name, 'pdf', 0);

  static Future<void> _writeEntries(String bank, List<BankEntry> list) async {
    final base = DateTime.now().millisecondsSinceEpoch * 1000;
    for (var i = 0; i < list.length; i += 400) {
      final batch = FirebaseFirestore.instance.batch();
      for (var j = i; j < list.length && j < i + 400; j++) {
        batch.set(_entries(bank).doc(), {...list[j].toMap(), 'seq': base + j});
      }
      await batch.commit();
    }
  }

  // ── Files: rename / delete ───────────────────────────────────────────────
  static Future<void> renameFile(String bank, String fileId, String newName) =>
      _files(bank).doc(fileId).update({'name': newName});

  /// Deletes a file. For an Excel, [withRows] also removes the rows it added.
  static Future<void> deleteFile(String bank, BankFile f, {bool withRows = false}) async {
    if (f.isExcel && withRows) {
      final snap = await _entries(bank).where('file_id', isEqualTo: f.id).get();
      await _deleteDocs(snap.docs.map((d) => d.reference).toList());
    }
    await _files(bank).doc(f.id).delete();
  }

  // ── Rows: add / edit / delete ────────────────────────────────────────────
  static Future<void> addEntry(String bank, BankEntry e) async {
    await _bankDoc(bank).set({'bank': bank, 'updated_at': FieldValue.serverTimestamp()}, SetOptions(merge: true));
    await _entries(bank).add({...e.toMap(), 'seq': DateTime.now().millisecondsSinceEpoch * 1000});
  }

  static Future<void> updateEntry(String bank, BankEntry e) =>
      _entries(bank).doc(e.id).update({...e.toMap(), 'edited_by': CurrentUserService.nameSync});

  static Future<void> deleteEntry(String bank, String id) => _entries(bank).doc(id).delete();

  static Future<void> deleteAllEntries(String bank) async {
    final snap = await _entries(bank).get();
    await _deleteDocs(snap.docs.map((d) => d.reference).toList());
  }

  static Future<void> _deleteDocs(List<DocumentReference> refs) async {
    for (var i = 0; i < refs.length; i += 400) {
      final batch = FirebaseFirestore.instance.batch();
      for (final r in refs.skip(i).take(400)) {
        batch.delete(r);
      }
      await batch.commit();
    }
  }

  // ── Statement rows for a date range ──────────────────────────────────────
  /// First row = "Bank balance forward" (balance before [from]).
  static List<StatementRow> statement(List<BankEntry> all, DateTime from, DateTime to) {
    double run = 0;
    for (final e in all) {
      if (e.date.isBefore(from)) run += e.deposit - e.withdrawal;
    }
    final rows = <StatementRow>[StatementRow(null, from, 'Bank balance forward', '', 0, 0, run, forward: true)];
    for (final e in all) {
      if (e.date.isBefore(from) || e.date.isAfter(to)) continue;
      run += e.deposit - e.withdrawal;
      rows.add(StatementRow(e, e.date, e.details, e.description, e.withdrawal, e.deposit, run));
    }
    return rows;
  }

  // ── Export: same layout as the Vyapar files ──────────────────────────────
  static List<int> buildExcel(List<StatementRow> rows) {
    final book = xl.Excel.createExcel();
    const name = 'Bank Statement';
    book.rename(book.getDefaultSheet() ?? 'Sheet1', name);
    final s = book[name];
    s.appendRow([
      xl.TextCellValue('Date'),
      xl.TextCellValue('Transaction Details'),
      xl.TextCellValue('Withdrawl Amount'),
      xl.TextCellValue('Deposit Amount'),
      xl.TextCellValue('Balance Amount'),
      xl.TextCellValue('Description'),
    ]);
    final bold = xl.CellStyle(bold: true);
    for (var c = 0; c < 6; c++) {
      s.cell(xl.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 0)).cellStyle = bold;
    }
    s.appendRow(<xl.CellValue?>[]);
    final df = DateFormat('dd/MM/yyyy');
    double tw = 0, td = 0, last = 0;
    for (final r in rows) {
      last = r.balance;
      if (r.forward) continue; // the forward row is not a transaction
      tw += r.withdrawal;
      td += r.deposit;
      s.appendRow([
        xl.TextCellValue(df.format(r.date)),
        xl.TextCellValue(r.details),
        xl.DoubleCellValue(r.withdrawal),
        xl.DoubleCellValue(r.deposit),
        xl.DoubleCellValue(double.parse(r.balance.toStringAsFixed(2))),
        r.description.isEmpty ? null : xl.TextCellValue(r.description),
      ]);
    }
    s.appendRow(<xl.CellValue?>[]);
    s.appendRow([
      null,
      xl.TextCellValue('Total'),
      xl.DoubleCellValue(tw),
      xl.DoubleCellValue(td),
      xl.DoubleCellValue(double.parse(last.toStringAsFixed(2))),
      null,
    ]);
    const widths = [12.0, 40.0, 18.0, 18.0, 18.0, 60.0];
    for (var c = 0; c < widths.length; c++) {
      s.setColumnWidth(c, widths[c]);
    }
    return book.encode() ?? <int>[];
  }

  static String _rs(double v) => 'Rs. ${NumberFormat('#,##,##0.00', 'en_IN').format(v)}';

  /// Latin-1 only (the built-in PDF font cannot draw other characters).
  static String _c(String s) {
    final b = StringBuffer();
    for (final r in s.runes) {
      if (r == 0x2013 || r == 0x2014) {
        b.write('-');
      } else if (r == 0x2018 || r == 0x2019) {
        b.write("'");
      } else if (r == 0x201C || r == 0x201D) {
        b.write('"');
      } else if (r == 0x20B9) {
        b.write('Rs.');
      } else if (r == 10 || (r >= 0x20 && r <= 0x7E) || (r >= 0xA0 && r <= 0xFF)) {
        b.writeCharCode(r);
      } else if (r != 13) {
        b.write('?');
      }
    }
    return b.toString();
  }

  static Future<Uint8List> buildPdf(String bank, List<StatementRow> rows, DateTime from, DateTime to) async {
    final df = DateFormat('dd/MM/yyyy');
    const border = PdfColor.fromInt(0xFFBDBDBD);
    const headBg = PdfColor.fromInt(0xFFEEEEEE);
    const sub = PdfColor.fromInt(0xFF555555);

    pw.Widget cell(String t, {bool right = false, bool bold = false, double size = 9}) => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: pw.Text(t,
          textAlign: right ? pw.TextAlign.right : pw.TextAlign.left,
          style: pw.TextStyle(fontSize: size, fontWeight: bold ? pw.FontWeight.bold : null)),
    );

    final doc = pw.Document(title: 'Bank statement - $bank');
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(28, 28, 28, 28),
      build: (ctx) => [
        pw.Text('Bank statement', style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 6),
        pw.Text('Bank: ${_c(bank)}', style: const pw.TextStyle(fontSize: 10.5)),
        pw.Text('Duration: From ${df.format(from)} to ${df.format(to)}', style: const pw.TextStyle(fontSize: 10.5)),
        pw.SizedBox(height: 10),
        pw.Table(
          border: pw.TableBorder.all(color: border, width: 0.5),
          columnWidths: const {
            0: pw.FixedColumnWidth(62),
            1: pw.FlexColumnWidth(3.4),
            2: pw.FlexColumnWidth(1.4),
            3: pw.FlexColumnWidth(1.4),
            4: pw.FlexColumnWidth(1.5),
          },
          children: [
            pw.TableRow(
              decoration: const pw.BoxDecoration(color: headBg),
              repeat: true,
              children: [
                cell('Date', bold: true),
                cell('Transaction Details', bold: true),
                cell('Withdrawal Amount', bold: true, right: true),
                cell('Deposit Amount', bold: true, right: true),
                cell('Balance Amount', bold: true, right: true),
              ],
            ),
            for (final r in rows)
              pw.TableRow(children: [
                cell(df.format(r.date)),
                pw.Padding(
                  padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                  child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                    pw.Text(_c(r.details), style: const pw.TextStyle(fontSize: 9)),
                    if (r.description.trim().isNotEmpty)
                      pw.Text('Description: ${_c(r.description.trim())}',
                          style: const pw.TextStyle(fontSize: 8, color: sub)),
                  ]),
                ),
                cell(r.forward || r.withdrawal == 0 ? '' : _rs(r.withdrawal), right: true),
                cell(r.forward || r.deposit == 0 ? '' : _rs(r.deposit), right: true),
                cell(_rs(r.balance), right: true),
              ]),
          ],
        ),
        pw.SizedBox(height: 10),
        pw.Row(mainAxisAlignment: pw.MainAxisAlignment.end, children: [
          pw.Text('Balance', style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(width: 40),
          pw.Text(_rs(rows.isEmpty ? 0 : rows.last.balance),
              style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
        ]),
      ],
      footer: (ctx) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text('Page ${ctx.pageNumber} of ${ctx.pagesCount}', style: const pw.TextStyle(fontSize: 8, color: sub)),
      ),
    ));
    return doc.save();
  }
}

class StatementRow {
  final BankEntry? entry; // null for the "Bank balance forward" row
  final DateTime date;
  final String details;
  final String description;
  final double withdrawal;
  final double deposit;
  final double balance;
  final bool forward;
  const StatementRow(this.entry, this.date, this.details, this.description, this.withdrawal, this.deposit, this.balance,
      {this.forward = false});
}