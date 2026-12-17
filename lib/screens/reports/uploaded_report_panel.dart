// lib/screens/reports/uploaded_report_panel.dart
//
// "Uploaded" tab of a report page (same features as Bank Statement):
//   [+ Add row] [Upload ▾] [Files (n)]  (xls) (pdf)  ⋮ (Delete all rows)
//   search box
//   table with the Excel's own columns, ⋮ on each row → Edit / Delete
//   footer: row count + totals of number columns
//
// Upload ▾  → Upload Excel (rows shown here; Replace all / Add to existing)
//           → Upload PDF
// Files     → View (PDF), Download, Rename, Delete (Excel: file only / file + its rows)
// xls / pdf → export what is shown (after search)

import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'package:cda_inventory/services/bank_statement_service.dart' show BankFile;
import 'package:cda_inventory/services/excel_export_service.dart';
import 'package:cda_inventory/services/pdf_export_service.dart';
import 'package:cda_inventory/services/uploaded_report_service.dart';
import 'package:cda_inventory/widgets/reports/pdf_preview_page.dart';

/// What a custom body gets: the uploaded rows plus Edit / Delete actions.
class UrBody {
  final List<String> headers;
  final List<UrRow> rows;
  final void Function(UrRow row) edit;
  final void Function(UrRow row) delete;
  const UrBody(this.headers, this.rows, this.edit, this.delete);
}

class UploadedReportPanel extends StatefulWidget {
  final String reportId;
  final String title;

  /// Shown at the start of the toolbar while the app's report is shown
  /// (e.g. the page's own Firm / Search filters).
  final Widget? leading;

  /// The app's own report, shown until something is uploaded.
  final Widget? fallback;

  /// Excel / PDF of the app's report (used while nothing is uploaded).
  final VoidCallback? onAppExcel;
  final VoidCallback? onAppPdf;

  /// Custom page body (e.g. Vyapar-style Item Wise Discount / Serial Report)
  /// that shows app rows and uploaded rows together.
  final Widget Function(BuildContext context, UrBody body)? bodyBuilder;

  /// For a custom body: the rows the Excel / PDF buttons should export.
  final ({List<String> headers, List<List<String>> rows}) Function(UrBody body)? exportRows;

  /// Columns used by "+ Add" when nothing has been uploaded yet.
  final List<String>? defaultHeaders;

  /// Date range from the page: uploaded rows are filtered by their Date
  /// column (or, when empty, by the day they were uploaded / added).
  final DateTime? from;
  final DateTime? to;

  /// Columns every row must have (added when missing), e.g. Quantity, Date.
  final List<String> ensureColumns;

  const UploadedReportPanel({
  super.key,
  required this.reportId,
  required this.title,
  this.leading,
  this.fallback,
  this.onAppExcel,
  this.onAppPdf,
  this.bodyBuilder,
  this.exportRows,
  this.defaultHeaders,
  this.from,
  this.to,
  this.ensureColumns = const ['Date'],
  });

  @override
  State<UploadedReportPanel> createState() => _UploadedReportPanelState();
}

class _UploadedReportPanelState extends State<UploadedReportPanel> {
  static const Color kBlue = Color(0xFF2F6FE4);
  static const Color kRed = Color(0xFFE5483D);
  static const Color kGreen = Color(0xFF1E9E48);
  static const Color kBorder = Color(0xFFE3E7EE);
  static const Color kHead = Color(0xFFF1F3F6);
  static const Color kZebra = Color(0xFFF7F8FA);
  static const Color kText = Color(0xFF111827);
  static const Color kSub = Color(0xFF4B5563);
  static const Color kMute = Color(0xFF9CA3AF);

  List<String> _headers = [];
  List<UrRow> _rows = [];
  List<BankFile> _files = [];
  bool _loading = true;
  bool _busy = false;
  String? _error;
  final _search = TextEditingController();
  final _hScroll = ScrollController();

  final _num = NumberFormat('#,##,##0.##', 'en_IN');

  String get _id => widget.reportId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant UploadedReportPanel old) {
    super.didUpdateWidget(old);
    if (old.reportId != widget.reportId) {
      _search.clear();
      _load();
    }
  }

  @override
  void dispose() {
    _search.dispose();
    _hScroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await UploadedReportService.load(_id);
      if (!mounted) return;
      setState(() {
        _headers = d.headers;
        _rows = d.rows;
        _files = d.files;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  int get _dateCol => _headers.indexWhere((h) => h.toLowerCase().contains('date'));

  static DateTime? _parseDate(String s) {
    final t = s.trim();
    if (t.isEmpty) return null;
    for (final f in ['dd/MM/yyyy', 'dd-MM-yyyy', 'd/M/yyyy', 'yyyy-MM-dd']) {
      try {
        return DateFormat(f).parseStrict(t);
      } catch (_) {}
    }
    return DateTime.tryParse(t);
  }

  /// Uploaded rows inside the page's From – To dates (rows without a date stay).
  /// The row's date: its Date column, else the day it was uploaded / added.
  DateTime? rowDate(UrRow r) {
    final c = _dateCol;
    final d = c < 0 ? null : _parseDate(c < r.cells.length ? r.cells[c] : '');
    return d ?? r.created;
  }

  List<UrRow> get _dated {
    final f = widget.from, t = widget.to;
    if (f == null || t == null) return _rows;
    return _rows.where((r) {
      final d = rowDate(r);
      if (d == null) return true;
      final x = DateTime(d.year, d.month, d.day);
      return !x.isBefore(f) && !x.isAfter(t);
    }).toList();
  }

  static bool _hasCol(List<String> headers, String name) {
    final n = name.toLowerCase();
    if (n.startsWith('quant') || n == 'qty') {
      return headers.any((h) => h.toLowerCase().contains('quant') || h.toLowerCase().contains('qty'));
    }
    return headers.any((h) => h.toLowerCase().contains(n));
  }

  Future<DateTime?> _pickDay(DateTime initial) => showDatePicker(
    context: context,
    initialDate: initial,
    firstDate: DateTime(2015),
    lastDate: DateTime(2100),
    builder: (ctx, child) => Theme(
      data: Theme.of(ctx).copyWith(
        colorScheme: const ColorScheme.light(primary: kBlue, onPrimary: Colors.white, onSurface: kText, surface: Colors.white),
        dialogTheme: const DialogThemeData(backgroundColor: Colors.white),
      ),
      child: child!,
    ),
  );

  List<UrRow> get _shown {
    final q = _search.text.trim().toLowerCase();
    if (q.isEmpty) return _dated;
    return _dated.where((r) => r.cells.join(' ').toLowerCase().contains(q)).toList();
  }

  void _snack(String m, {bool error = false}) => ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(m), backgroundColor: error ? kRed : kGreen, behavior: SnackBarBehavior.floating));

  String get _stem => widget.title.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_');

  Future<bool> _confirm(String title, String body, {String ok = 'OK', Color color = kBlue}) async {
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        title: Text(title, style: const TextStyle(color: kText, fontWeight: FontWeight.w700, fontSize: 17)),
        content: Text(body, style: const TextStyle(color: kText)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: color, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ok),
          ),
        ],
      ),
    );
    return r == true;
  }

  Future<void> _run(Future<void> Function() job, String failText) async {
    setState(() => _busy = true);
    try {
      await job();
    } catch (e) {
      _snack('$failText: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── Export ───────────────────────────────────────────────────────────────
  bool get _appMode => !_loading && _headers.isEmpty && widget.fallback != null;
  bool get _custom => widget.bodyBuilder != null;

  UrBody get _body => UrBody(_headers, _dated, (r) => _editRow(r), (r) => _deleteRow(r));

  List<UrRow> _asRows(List<List<String>> rows) => [for (final r in rows) UrRow(cells: r)];

  Future<void> _exportExcel() async {
    if (_custom && widget.exportRows != null) {
      final x = widget.exportRows!(_body);
      await _run(() async {
        final bytes = UploadedReportService.buildExcel(widget.title, x.headers, _asRows(x.rows));
        await ExcelExportService.download(bytes, '$_stem.xlsx');
      }, 'Excel export failed');
      return;
    }
    if (_headers.isEmpty && widget.onAppExcel != null) {
      widget.onAppExcel!();
      return;
    }
    if (_headers.isEmpty) {
      _snack('Nothing to export yet', error: true);
      return;
    }
    await _run(() async {
      final bytes = UploadedReportService.buildExcel(widget.title, _headers, _shown);
      await ExcelExportService.download(bytes, '$_stem.xlsx');
    }, 'Excel export failed');
  }

  Future<void> _exportPdf() async {
    if (_custom && widget.exportRows != null) {
      final x = widget.exportRows!(_body);
      await _run(() async {
        final bytes = await UploadedReportService.buildPdf(widget.title, x.headers, _asRows(x.rows));
        if (!mounted) return;
        setState(() => _busy = false);
        await Navigator.push(context, MaterialPageRoute(builder: (_) => PdfPreviewPage(bytes: bytes, title: _stem)));
      }, 'PDF export failed');
      return;
    }
    if (_headers.isEmpty && widget.onAppPdf != null) {
      widget.onAppPdf!();
      return;
    }
    if (_headers.isEmpty) {
      _snack('Nothing to export yet', error: true);
      return;
    }
    await _run(() async {
      final bytes = await UploadedReportService.buildPdf(widget.title, _headers, _shown);
      if (!mounted) return;
      setState(() => _busy = false);
      await Navigator.push(context, MaterialPageRoute(builder: (_) => PdfPreviewPage(bytes: bytes, title: _stem)));
    }, 'PDF export failed');
  }

  // ── Upload ───────────────────────────────────────────────────────────────
  Future<void> _upload(String what) async {
    final isExcel = what == 'excel';
    final res = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: isExcel ? ['xlsx'] : ['pdf'],
      withData: true,
    );
    if (res == null || res.files.isEmpty) return;
    final f = res.files.single;
    final bytes = f.bytes;
    if (bytes == null) {
      _snack('Could not read that file – try again', error: true);
      return;
    }
    if (bytes.length > UploadedReportService.maxFileBytes) {
      _snack('${f.name} is too big (max 700 KB)', error: true);
      return;
    }
    if (!mounted) return;

    if (!isExcel) {
      if (!await _confirm('Upload PDF to "${widget.title}"?', f.name, ok: 'Upload')) return;
      await _run(() async {
        await UploadedReportService.uploadPdf(_id, bytes, f.name);
        _snack('PDF uploaded');
        await _load();
      }, 'Upload failed');
      return;
    }

    ({List<String> headers, List<List<String>> rows}) parsed;
    try {
      parsed = UploadedReportService.parseExcel(bytes);
    } catch (e) {
      _snack('This Excel cannot be read: $e', error: true);
      return;
    }
    if (!mounted) return;
    var day = widget.to != null && widget.to!.isBefore(DateTime.now()) ? widget.to! : DateTime.now();
    final hasDate = UploadedReportService.dateColumn(parsed.headers) >= 0;
    final mode = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(
        backgroundColor: Colors.white,
        title: Text('Upload Excel to "${widget.title}"?',
            style: const TextStyle(color: kText, fontWeight: FontWeight.w700, fontSize: 17)),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            '${f.name}\n${parsed.rows.length} rows, ${parsed.headers.length} columns:\n${parsed.headers.join(', ')}'
                '${_rows.isEmpty ? '' : '\n\nThis page already has ${_rows.length} rows.'}',
            style: const TextStyle(color: kText),
          ),
          const SizedBox(height: 14),
          Text(hasDate ? 'Date for rows that have no date:' : 'Date for these rows:',
              style: const TextStyle(color: kText, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          InkWell(
            onTap: () async {
              final d = await _pickDay(day);
              if (d != null) setD(() => day = d);
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(6)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(DateFormat('dd/MM/yyyy').format(day), style: const TextStyle(color: kText, fontSize: 14)),
                const SizedBox(width: 10),
                const Icon(Icons.calendar_month_outlined, size: 18, color: kBlue),
              ]),
            ),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          if (_rows.isNotEmpty)
            OutlinedButton(onPressed: () => Navigator.pop(ctx, 'add'), child: const Text('Add to existing')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: kBlue, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, 'replace'),
            child: Text(_rows.isEmpty ? 'Upload' : 'Replace all'),
          ),
        ],
      )),
    );
    if (mode == null) return;
    await _run(() async {
      final n = await UploadedReportService.uploadExcel(_id, bytes, f.name,
          replace: mode == 'replace', currentHeaders: _headers, rowDate: DateFormat('dd/MM/yyyy').format(day));
      _snack('$n rows uploaded');
      await _load();
    }, 'Upload failed');
  }

  // ── Files ────────────────────────────────────────────────────────────────
  Future<void> _openFiles() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) {
        Future<void> refresh() async {
          await _load();
          setD(() {});
        }

        return AlertDialog(
          backgroundColor: Colors.white,
          title: Row(children: [
            Expanded(
              child: Text('Files – ${widget.title}',
                  style: const TextStyle(color: kText, fontWeight: FontWeight.w700, fontSize: 17)),
            ),
            IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close_rounded, color: kSub)),
          ]),
          content: SizedBox(
            width: 620,
            child: _files.isEmpty
                ? const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Text('No files uploaded yet.', style: TextStyle(color: kSub)),
            )
                : ListView.separated(
              shrinkWrap: true,
              itemCount: _files.length,
              separatorBuilder: (_, __) => const Divider(height: 1, color: kBorder),
              itemBuilder: (_, i) {
                final f = _files[i];
                return ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  leading: Icon(f.isExcel ? Icons.grid_on_rounded : Icons.picture_as_pdf_outlined,
                      color: f.isExcel ? kGreen : kRed),
                  title: Text(f.name, style: const TextStyle(color: kText, fontWeight: FontWeight.w600, fontSize: 13.5)),
                  subtitle: Text(
                    [
                      '${(f.size / 1024).toStringAsFixed(0)} KB',
                      if (f.isExcel) '${f.rows} rows',
                      if (f.uploadedBy != null) 'by ${f.uploadedBy}',
                      if (f.uploadedAt != null) DateFormat('dd/MM/yyyy hh:mm a').format(f.uploadedAt!),
                    ].join('  •  '),
                    style: const TextStyle(fontSize: 11.5, color: kSub),
                  ),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (!f.isExcel)
                      IconButton(
                        tooltip: 'View',
                        icon: const Icon(Icons.visibility_outlined, size: 20, color: kSub),
                        onPressed: () => _viewFile(f),
                      ),
                    IconButton(
                      tooltip: 'Download',
                      icon: const Icon(Icons.download_rounded, size: 20, color: kBlue),
                      onPressed: () => _downloadFile(f),
                    ),
                    IconButton(
                      tooltip: 'Rename',
                      icon: const Icon(Icons.edit_outlined, size: 20, color: kSub),
                      onPressed: () async {
                        if (await _renameFile(f)) await refresh();
                      },
                    ),
                    IconButton(
                      tooltip: 'Delete',
                      icon: const Icon(Icons.delete_outline_rounded, size: 20, color: kRed),
                      onPressed: () async {
                        if (await _deleteFile(f)) await refresh();
                      },
                    ),
                  ]),
                );
              },
            ),
          ),
        );
      }),
    );
  }

  Future<void> _viewFile(BankFile f) async {
    try {
      final bytes = await UploadedReportService.fileBytes(_id, f.id);
      if (!mounted) return;
      await Navigator.push(
          context, MaterialPageRoute(builder: (_) => PdfPreviewPage(bytes: bytes, title: f.name.replaceAll('.pdf', ''))));
    } catch (e) {
      _snack('Could not open: $e', error: true);
    }
  }

  Future<void> _downloadFile(BankFile f) async {
    try {
      final Uint8List bytes = await UploadedReportService.fileBytes(_id, f.id);
      if (f.isExcel) {
        await ExcelExportService.download(bytes, f.name);
      } else {
        await PdfExportService.download(bytes, f.name);
      }
    } catch (e) {
      _snack('Download failed: $e', error: true);
    }
  }

  Future<bool> _renameFile(BankFile f) async {
    final ext = f.isExcel ? '.xlsx' : '.pdf';
    final ctrl = TextEditingController(text: f.name.endsWith(ext) ? f.name.substring(0, f.name.length - ext.length) : f.name);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        title: const Text('Rename file', style: TextStyle(color: kText, fontWeight: FontWeight.w700, fontSize: 17)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(border: const OutlineInputBorder(), suffixText: ext),
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: kBlue, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (name == null || name.isEmpty) return false;
    try {
      await UploadedReportService.renameFile(_id, f.id, '$name$ext');
      _snack('Renamed');
      return true;
    } catch (e) {
      _snack('Rename failed: $e', error: true);
      return false;
    }
  }

  Future<bool> _deleteFile(BankFile f) async {
    String? mode;
    if (f.isExcel) {
      mode = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: Colors.white,
          title: const Text('Delete Excel file?', style: TextStyle(color: kText, fontWeight: FontWeight.w700, fontSize: 17)),
          content: Text('${f.name}\n\nAlso remove the ${f.rows} rows that came from this file?',
              style: const TextStyle(color: kText)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            OutlinedButton(onPressed: () => Navigator.pop(ctx, 'file'), child: const Text('Only the file')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: kRed, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, 'rows'),
              child: const Text('File + rows'),
            ),
          ],
        ),
      );
      if (mode == null) return false;
    } else {
      if (!await _confirm('Delete PDF file?', f.name, ok: 'Delete', color: kRed)) return false;
    }
    try {
      await UploadedReportService.deleteFile(_id, f, withRows: mode == 'rows');
      _snack('Deleted ${f.name}');
      return true;
    } catch (e) {
      _snack('Delete failed: $e', error: true);
      return false;
    }
  }

  // ── Rows ─────────────────────────────────────────────────────────────────
  Future<void> _editRow([UrRow? row]) async {
    var headers = [..._headers];
    if (headers.isEmpty && widget.defaultHeaders != null) {
      headers = [...widget.defaultHeaders!];
      try {
        await UploadedReportService.setHeaders(_id, headers);
        setState(() => _headers = headers);
      } catch (e) {
        _snack('Could not save columns: $e', error: true);
        return;
      }
    }
    if (headers.isEmpty) {
      // No Excel yet: ask for the columns first.
      final ctrl = TextEditingController(text: 'Item Name, Qty, Amount');
      final cols = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: Colors.white,
          title: const Text('Columns for this page', style: TextStyle(color: kText, fontWeight: FontWeight.w700, fontSize: 17)),
          content: SizedBox(
            width: 420,
            child: TextField(
              controller: ctrl,
              decoration: const InputDecoration(
                  border: OutlineInputBorder(), helperText: 'Column names separated by commas'),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: kBlue, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, ctrl.text),
              child: const Text('Next'),
            ),
          ],
        ),
      );
      ctrl.dispose();
      if (cols == null) return;
      headers = cols.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
      if (headers.isEmpty) return;
      try {
        await UploadedReportService.setHeaders(_id, headers);
        setState(() => _headers = headers);
      } catch (e) {
        _snack('Could not save columns: $e', error: true);
        return;
      }
    }
    if (!mounted) return;
    // Make sure Quantity / Date (etc.) can be edited on every row.
    final missing = [for (final c in widget.ensureColumns) if (!_hasCol(headers, c)) c];
    if (missing.isNotEmpty) {
      headers = [...headers, ...missing];
      try {
        await UploadedReportService.setHeaders(_id, headers);
        setState(() => _headers = headers);
      } catch (e) {
        _snack('Could not add columns: $e', error: true);
        return;
      }
    }
    if (!mounted) return;
    final dateCol = UploadedReportService.dateColumn(headers);
    final ctrls = [
      for (var i = 0; i < headers.length; i++)
        TextEditingController(
          text: row == null || i >= row.cells.length || row.cells[i].trim().isEmpty
              ? (i == dateCol
              ? DateFormat('dd/MM/yyyy').format(row?.created ?? DateTime.now())
              : (_hasCol([headers[i]], 'Quantity') && row == null ? '1' : ''))
              : row.cells[i],
        ),
    ];
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        title: Text(row == null ? 'Add row' : 'Edit row',
            style: const TextStyle(color: kText, fontWeight: FontWeight.w700, fontSize: 17)),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (var i = 0; i < headers.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: i == dateCol
                      ? TextField(
                    controller: ctrls[i],
                    readOnly: true,
                    onTap: () async {
                      final d = await _pickDay(_parseDate(ctrls[i].text) ?? DateTime.now());
                      if (d != null) ctrls[i].text = DateFormat('dd/MM/yyyy').format(d);
                    },
                    decoration: InputDecoration(
                      labelText: headers[i],
                      isDense: true,
                      border: const OutlineInputBorder(),
                      suffixIcon: const Icon(Icons.calendar_month_outlined, size: 18, color: kBlue),
                    ),
                  )
                      : TextField(
                    controller: ctrls[i],
                    keyboardType: _hasCol([headers[i]], 'Quantity')
                        ? const TextInputType.numberWithOptions(decimal: true, signed: true)
                        : null,
                    decoration: InputDecoration(labelText: headers[i], isDense: true, border: const OutlineInputBorder()),
                  ),
                ),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: kBlue, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    final cells = [for (final c in ctrls) c.text.trim()];
    for (final c in ctrls) {
      c.dispose();
    }
    if (ok != true) return;
    if (cells.every((c) => c.isEmpty)) {
      _snack('Row is empty', error: true);
      return;
    }
    await _run(() async {
      if (row?.id == null) {
        await UploadedReportService.addRow(_id, cells);
        _snack('Row added');
      } else {
        await UploadedReportService.updateRow(_id, row!.id!, cells);
        _snack('Row updated');
      }
      await _load();
    }, 'Save failed');
  }

  Future<void> _deleteRow(UrRow r) async {
    if (!await _confirm('Delete row?', r.cells.where((c) => c.isNotEmpty).take(3).join('  •  '),
        ok: 'Delete', color: kRed)) {
      return;
    }
    await _run(() async {
      await UploadedReportService.deleteRow(_id, r.id!);
      _snack('Row deleted');
      await _load();
    }, 'Delete failed');
  }

  PopupMenuItem<String> _menuItem(String v, String text, IconData icon, Color color, {bool enabled = true}) =>
      PopupMenuItem<String>(
        value: v,
        enabled: enabled,
        child: Row(children: [
          Icon(icon, size: 18, color: enabled ? color : kMute),
          const SizedBox(width: 10),
          Text(text, style: TextStyle(color: enabled ? color : kMute, fontWeight: FontWeight.w600)),
        ]),
      );

  Future<void> _deleteAllFiles() async {
    if (!await _confirm('Delete ALL files?', '${_files.length} uploaded files will be removed. Rows stay.',
        ok: 'Delete all', color: kRed)) {
      return;
    }
    await _run(() async {
      await UploadedReportService.deleteAllFiles(_id);
      _snack('All files deleted');
      await _load();
    }, 'Delete failed');
  }

  Future<void> _deleteAll() async {
    if (!await _confirm('Delete ALL rows?', '${_rows.length} rows will be removed. Uploaded files stay in Files.',
        ok: 'Delete all', color: kRed)) {
      return;
    }
    await _run(() async {
      await UploadedReportService.deleteAllRows(_id);
      _snack('All rows deleted');
      await _load();
    }, 'Delete failed');
  }

  // ── UI ───────────────────────────────────────────────────────────────────
  Widget _pill(String text, IconData icon, VoidCallback? onTap) => InkWell(
    borderRadius: BorderRadius.circular(22),
    onTap: _busy ? null : onTap,
    child: Container(
      margin: const EdgeInsets.only(right: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(color: const Color(0xFFE3F0FD), borderRadius: BorderRadius.circular(22)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 18, color: const Color(0xFF1565C0)),
        const SizedBox(width: 6),
        Text(text, style: const TextStyle(color: Color(0xFF1565C0), fontWeight: FontWeight.w700, fontSize: 13)),
      ]),
    ),
  );

  Widget _roundIcon(IconData icon, Color color, String tip, VoidCallback? onTap) => Tooltip(
    message: tip,
    child: InkWell(
      customBorder: const CircleBorder(),
      onTap: _busy ? null : onTap,
      child: Container(
        width: 40,
        height: 40,
        margin: const EdgeInsets.only(right: 10),
        decoration: BoxDecoration(
          color: Colors.white,
          shape: BoxShape.circle,
          boxShadow: const [BoxShadow(color: Color(0x22000000), blurRadius: 4, offset: Offset(0, 1))],
          border: Border.all(color: kBorder),
        ),
        child: Icon(icon, size: 20, color: onTap == null ? kMute : color),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    final nums = UploadedReportService.numericColumns(_headers, _rows);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, runSpacing: 10, children: [
          if (widget.leading != null && (_appMode || _custom))
            Padding(padding: const EdgeInsets.only(right: 14), child: widget.leading!),
          _pill('Add', Icons.add_rounded, () => _editRow()),
          PopupMenuButton<String>(
            tooltip: 'Upload Excel / PDF',
            color: Colors.white,
            enabled: !_busy,
            onSelected: _upload,
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'excel',
                child: Row(children: [
                  Icon(Icons.grid_on_rounded, size: 18, color: kGreen),
                  SizedBox(width: 10),
                  Text('Upload Excel', style: TextStyle(color: kText, fontWeight: FontWeight.w600)),
                ]),
              ),
              PopupMenuItem(
                value: 'pdf',
                child: Row(children: [
                  Icon(Icons.picture_as_pdf_outlined, size: 18, color: kRed),
                  SizedBox(width: 10),
                  Text('Upload PDF', style: TextStyle(color: kText, fontWeight: FontWeight.w600)),
                ]),
              ),
            ],
            child: _pill('Upload ▾', Icons.upload_file_rounded, null),
          ),
          _pill('Files (${_files.length})', Icons.folder_open_rounded, _openFiles),
          _roundIcon(Icons.grid_on_rounded, kGreen, 'Export Excel', _exportExcel),
          _roundIcon(Icons.picture_as_pdf_outlined, kRed, 'Export PDF / Print', _exportPdf),
          PopupMenuButton<String>(
            tooltip: 'More',
            color: Colors.white,
            enabled: !_busy,
            icon: const Icon(Icons.more_vert_rounded, color: kSub),
            onSelected: (v) {
              switch (v) {
                case 'refresh':
                  _load();
                  break;
                case 'files':
                  _openFiles();
                  break;
                case 'rows':
                  _deleteAll();
                  break;
                case 'allfiles':
                  _deleteAllFiles();
                  break;
              }
            },
            itemBuilder: (_) => [
              _menuItem('refresh', 'Refresh', Icons.refresh_rounded, kText),
              _menuItem('files', 'Open Files', Icons.folder_open_rounded, kText),
              _menuItem('rows', 'Delete all uploaded rows (${_rows.length})', Icons.delete_sweep_outlined, kRed,
                  enabled: _rows.isNotEmpty),
              _menuItem('allfiles', 'Delete all files (${_files.length})', Icons.folder_delete_outlined, kRed,
                  enabled: _files.isNotEmpty),
            ],
          ),
          if (!_appMode && !_custom)
            SizedBox(
              width: 260,
              child: TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                style: const TextStyle(fontSize: 13, color: kText),
                decoration: InputDecoration(
                  hintText: 'Search in uploaded data',
                  hintStyle: const TextStyle(color: kMute, fontSize: 13),
                  prefixIcon: const Icon(Icons.search_rounded, size: 18, color: kMute),
                  isDense: true,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: kBorder)),
                  enabledBorder:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: kBorder)),
                ),
              ),
            ),
        ]),
      ),
      if (!_appMode && !_custom) const Divider(height: 1, color: kBorder),
      Expanded(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
            ? Center(child: Text('Could not load: $_error', style: const TextStyle(color: kRed)))
            : _custom
            ? widget.bodyBuilder!(context, _body)
            : _appMode
            ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('Showing data from the app. Upload the Vyapar Excel of this report to show it here.',
                style: TextStyle(fontSize: 11.5, color: kSub)),
          ),
          Expanded(child: widget.fallback!),
        ])
            : _headers.isEmpty
            ? const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'Nothing uploaded yet.\nUse Upload ▾ → Upload Excel (the Vyapar export of this report), or + Add.',
              textAlign: TextAlign.center,
              style: TextStyle(color: kSub, fontSize: 14, height: 1.5),
            ),
          ),
        )
            : _table(shown, nums),
      ),
      if (!_appMode && !_custom)
        Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          decoration: const BoxDecoration(color: kZebra, border: Border(top: BorderSide(color: kBorder))),
          child: Row(children: [
            if (_busy) ...[
              const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: 10),
            ],
            Text('${shown.length} rows  •  ${_files.length} files', style: const TextStyle(fontSize: 12.5, color: kSub)),
            const Spacer(),
            if (nums.isNotEmpty)
              Flexible(
                child: Text(
                  [
                    for (final c in nums)
                      '${_headers[c]}: ${_num.format(shown.fold<double>(0, (a, r) => a + (UploadedReportService.number(r.cells[c]) ?? 0)))}',
                  ].join('   •   '),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5, color: kText, fontWeight: FontWeight.w700),
                ),
              ),
          ]),
        ),
    ]);
  }

  Widget _table(List<UrRow> rows, Set<int> nums) {
    const head = TextStyle(fontSize: 12, color: kSub, fontWeight: FontWeight.w700);
    const cell = TextStyle(fontSize: 13, color: kText);
    return LayoutBuilder(builder: (context, box) {
      const colW = 150.0, firstW = 260.0, menuW = 44.0;
      final need = firstW + (_headers.length - 1) * colW + menuW;
      final scale = need < box.maxWidth ? box.maxWidth / need : 1.0;
      double w(int c) => (c == 0 ? firstW : colW) * scale;
      final total = need * scale;

      return Scrollbar(
        controller: _hScroll,
        thumbVisibility: true,
        child: SingleChildScrollView(
          controller: _hScroll,
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: total,
            child: Column(children: [
              Container(
                color: kHead,
                padding: const EdgeInsets.symmetric(vertical: 11),
                child: Row(children: [
                  for (var c = 0; c < _headers.length; c++)
                    SizedBox(
                      width: w(c),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Text(_headers[c].toUpperCase(),
                            textAlign: nums.contains(c) ? TextAlign.right : TextAlign.left, style: head),
                      ),
                    ),
                  SizedBox(width: menuW * scale),
                ]),
              ),
              Expanded(
                child: rows.isEmpty
                    ? const Center(child: Text('No rows match the search', style: TextStyle(color: kSub)))
                    : ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (_, i) {
                    final r = rows[i];
                    return Container(
                      color: i.isEven ? Colors.white : kZebra,
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(children: [
                        for (var c = 0; c < _headers.length; c++)
                          SizedBox(
                            width: w(c),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              child: Text(
                                c < r.cells.length ? r.cells[c] : '',
                                textAlign: nums.contains(c) ? TextAlign.right : TextAlign.left,
                                style: c == 0 ? cell.copyWith(fontWeight: FontWeight.w600) : cell,
                              ),
                            ),
                          ),
                        SizedBox(
                          width: menuW * scale,
                          child: PopupMenuButton<String>(
                            tooltip: 'Edit / Delete',
                            color: Colors.white,
                            icon: const Icon(Icons.more_vert_rounded, size: 18, color: kSub),
                            onSelected: (v) => v == 'edit' ? _editRow(r) : _deleteRow(r),
                            itemBuilder: (_) => const [
                              PopupMenuItem(
                                value: 'edit',
                                child: Row(children: [
                                  Icon(Icons.edit_outlined, size: 18, color: kText),
                                  SizedBox(width: 10),
                                  Text('Edit', style: TextStyle(color: kText, fontWeight: FontWeight.w600)),
                                ]),
                              ),
                              PopupMenuItem(
                                value: 'delete',
                                child: Row(children: [
                                  Icon(Icons.delete_outline_rounded, size: 18, color: kRed),
                                  SizedBox(width: 10),
                                  Text('Delete', style: TextStyle(color: kRed, fontWeight: FontWeight.w600)),
                                ]),
                              ),
                            ],
                          ),
                        ),
                      ]),
                    );
                  },
                ),
              ),
            ]),
          ),
        ),
      );
    });
  }
}