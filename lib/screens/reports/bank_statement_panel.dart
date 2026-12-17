// lib/screens/reports/bank_statement_panel.dart
//
// Reports → Details → Bank Statement (Vyapar style)
//
//   Bank name [ INDIAN BANK ▾ ]   From [..] To [..]
//      [+ Add] [Upload ▾] [Files (n)]  (xls) (pdf)
//   TRANSACTIONS
//   Date | Description | Withdrawal | Deposit | Balance | ⋮ (Edit / Delete)
//   ─────────────────────────────────────────────────────────────
//                                               Balance  ₹ …
//
// • Upload ▾  → Upload Excel (rows go into the selected bank) / Upload PDF
// • Files     → every uploaded file of the bank: View, Download, Rename, Delete
// • + Add     → add a transaction by hand; ⋮ on a row → Edit / Delete
// • xls / pdf → export the dates shown, in the same layout as the Vyapar files

import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import 'package:cda_inventory/services/bank_statement_service.dart';
import 'package:cda_inventory/services/excel_export_service.dart';
import 'package:cda_inventory/services/pdf_export_service.dart';
import 'package:cda_inventory/widgets/reports/pdf_preview_page.dart';

class BankStatementPanel extends StatefulWidget {
  final DateTime initialFrom;
  final DateTime initialTo;
  const BankStatementPanel({super.key, required this.initialFrom, required this.initialTo});

  @override
  State<BankStatementPanel> createState() => _BankStatementPanelState();
}

class _BankStatementPanelState extends State<BankStatementPanel> {
  static const Color kBlue = Color(0xFF2F6FE4);
  static const Color kLink = Color(0xFF1E88E5);
  static const Color kRed = Color(0xFFE5483D);
  static const Color kGreen = Color(0xFF1E9E48);
  static const Color kBorder = Color(0xFFE3E7EE);
  static const Color kHead = Color(0xFFF1F3F6);
  static const Color kZebra = Color(0xFFF7F8FA);
  static const Color kText = Color(0xFF111827);
  static const Color kSub = Color(0xFF4B5563);
  static const Color kMute = Color(0xFF9CA3AF);

  String _bank = 'INDIAN BANK';
  late DateTime _from;
  late DateTime _to;
  List<BankEntry> _entries = [];
  List<BankFile> _files = [];
  bool _loading = true;
  bool _busy = false;
  String? _error;

  final _df = DateFormat('dd/MM/yyyy');
  final _money = NumberFormat('#,##,##0.00', 'en_IN');

  @override
  void initState() {
    super.initState();
    _from = DateTime(widget.initialFrom.year, widget.initialFrom.month, widget.initialFrom.day);
    _to = DateTime(widget.initialTo.year, widget.initialTo.month, widget.initialTo.day);
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await Future.wait([
        BankStatementService.entries(_bank),
        BankStatementService.files(_bank),
      ]);
      if (!mounted) return;
      setState(() {
        _entries = r[0] as List<BankEntry>;
        _files = r[1] as List<BankFile>;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _snack(String m, {bool error = false}) => ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(m), backgroundColor: error ? kRed : kGreen, behavior: SnackBarBehavior.floating));

  List<StatementRow> get _rows => BankStatementService.statement(_entries, _from, _to);

  String get _stem =>
      'Bank_Statement_${_bank.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')}_${DateFormat('ddMMyyyy').format(_from)}_to_${DateFormat('ddMMyyyy').format(_to)}';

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

  // ── Dates ────────────────────────────────────────────────────────────────
  Future<DateTime?> _pick(DateTime initial) => showDatePicker(
    context: context,
    initialDate: initial,
    firstDate: DateTime(2015),
    lastDate: DateTime(2100),
    builder: (ctx, child) => Theme(
      data: Theme.of(ctx).copyWith(colorScheme: const ColorScheme.light(primary: kBlue, onSurface: kText, surface: Colors.white)),
      child: child!,
    ),
  );

  Future<void> _pickDate(bool isFrom) async {
    final d = await _pick(isFrom ? _from : _to);
    if (d == null) return;
    setState(() {
      if (isFrom) {
        _from = d;
        if (_to.isBefore(_from)) _to = _from;
      } else {
        _to = d;
        if (_from.isAfter(_to)) _from = _to;
      }
    });
  }

  // ── Export (Vyapar layout) ───────────────────────────────────────────────
  Future<void> _exportExcel() => _run(() async {
    final bytes = BankStatementService.buildExcel(_rows);
    await ExcelExportService.download(bytes, '$_stem.xlsx');
  }, 'Excel export failed');

  Future<void> _exportPdf() => _run(() async {
    final bytes = await BankStatementService.buildPdf(_bank, _rows, _from, _to);
    if (!mounted) return;
    setState(() => _busy = false);
    await Navigator.push(context, MaterialPageRoute(builder: (_) => PdfPreviewPage(bytes: bytes, title: _stem)));
  }, 'PDF export failed');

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
    if (bytes.length > BankStatementService.maxFileBytes) {
      _snack('${f.name} is too big (max 700 KB)', error: true);
      return;
    }
    if (!mounted) return;

    if (!isExcel) {
      if (!await _confirm('Upload PDF to "$_bank"?', f.name, ok: 'Upload')) return;
      await _run(() async {
        await BankStatementService.uploadPdf(_bank, bytes, f.name);
        _snack('PDF uploaded to $_bank');
        await _load();
      }, 'Upload failed');
      return;
    }

    // Excel: check it first, then ask Replace / Add.
    List<BankEntry> parsed;
    try {
      parsed = BankStatementService.parseExcel(bytes);
    } catch (e) {
      _snack('This Excel cannot be read: $e', error: true);
      return;
    }
    if (!mounted) return;
    final mode = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        title: Text('Upload Excel to "$_bank"?', style: const TextStyle(color: kText, fontWeight: FontWeight.w700, fontSize: 17)),
        content: Text(
          '${f.name}\n${parsed.length} transactions found '
              '(${_df.format(parsed.first.date)} – ${_df.format(parsed.last.date)}).'
              '${_entries.isEmpty ? '' : '\n\n$_bank already has ${_entries.length} transactions.'}',
          style: const TextStyle(color: kText),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          if (_entries.isNotEmpty)
            OutlinedButton(onPressed: () => Navigator.pop(ctx, 'add'), child: const Text('Add to existing')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: kBlue, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, 'replace'),
            child: Text(_entries.isEmpty ? 'Upload' : 'Replace all'),
          ),
        ],
      ),
    );
    if (mode == null) return;
    await _run(() async {
      final n = await BankStatementService.uploadExcel(_bank, bytes, f.name, replace: mode == 'replace');
      _snack('$n transactions uploaded to $_bank');
      await _load();
    }, 'Upload failed');
  }

  // ── Files dialog: view / download / rename / delete ──────────────────────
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
              child: Text('Files – $_bank', style: const TextStyle(color: kText, fontWeight: FontWeight.w700, fontSize: 17)),
            ),
            IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close_rounded, color: kSub)),
          ]),
          content: SizedBox(
            width: 620,
            child: _files.isEmpty
                ? const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Text('No files uploaded for this bank yet.', style: TextStyle(color: kSub)),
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
      final bytes = await BankStatementService.fileBytes(_bank, f.id);
      if (!mounted) return;
      await Navigator.push(
          context, MaterialPageRoute(builder: (_) => PdfPreviewPage(bytes: bytes, title: f.name.replaceAll('.pdf', ''))));
    } catch (e) {
      _snack('Could not open: $e', error: true);
    }
  }

  Future<void> _downloadFile(BankFile f) async {
    try {
      final Uint8List bytes = await BankStatementService.fileBytes(_bank, f.id);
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
      await BankStatementService.renameFile(_bank, f.id, '$name$ext');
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
          content: Text('${f.name}\n\nAlso remove the ${f.rows} transactions that came from this file?',
              style: const TextStyle(color: kText)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            OutlinedButton(onPressed: () => Navigator.pop(ctx, 'file'), child: const Text('Only the file')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: kRed, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, 'rows'),
              child: const Text('File + transactions'),
            ),
          ],
        ),
      );
      if (mode == null) return false;
    } else {
      if (!await _confirm('Delete PDF file?', f.name, ok: 'Delete', color: kRed)) return false;
    }
    try {
      await BankStatementService.deleteFile(_bank, f, withRows: mode == 'rows');
      _snack('Deleted ${f.name}');
      return true;
    } catch (e) {
      _snack('Delete failed: $e', error: true);
      return false;
    }
  }

  // ── Add / edit / delete a transaction ────────────────────────────────────
  Future<void> _editEntry([BankEntry? e]) async {
    final details = TextEditingController(text: e?.details ?? '');
    final wd = TextEditingController(text: (e?.withdrawal ?? 0) == 0 ? '' : '${e!.withdrawal}');
    final dep = TextEditingController(text: (e?.deposit ?? 0) == 0 ? '' : '${e!.deposit}');
    final desc = TextEditingController(text: e?.description ?? '');
    var date = e?.date ?? DateTime.now();
    final fmt = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))];
    InputDecoration dec(String l) => InputDecoration(labelText: l, isDense: true, border: const OutlineInputBorder());

    final saved = await showDialog<BankEntry>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          backgroundColor: Colors.white,
          title: Text(e == null ? 'Add transaction – $_bank' : 'Edit transaction',
              style: const TextStyle(color: kText, fontWeight: FontWeight.w700, fontSize: 17)),
          content: SizedBox(
            width: 460,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              InkWell(
                onTap: () async {
                  final d = await _pick(date);
                  if (d != null) setD(() => date = d);
                },
                child: InputDecorator(
                  decoration: dec('Date').copyWith(suffixIcon: const Icon(Icons.calendar_today_rounded, size: 18)),
                  child: Text(_df.format(date)),
                ),
              ),
              const SizedBox(height: 12),
              TextField(controller: details, decoration: dec('Transaction Details *  (e.g. [Sale] Party name)')),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                  child: TextField(
                      controller: wd,
                      inputFormatters: fmt,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: dec('Withdrawal ₹')),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                      controller: dep,
                      inputFormatters: fmt,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: dec('Deposit ₹')),
                ),
              ]),
              const SizedBox(height: 12),
              TextField(controller: desc, maxLines: 3, decoration: dec('Description')),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: kBlue, foregroundColor: Colors.white),
              onPressed: () {
                final w = double.tryParse(wd.text.trim()) ?? 0;
                final d = double.tryParse(dep.text.trim()) ?? 0;
                if (details.text.trim().isEmpty) {
                  ScaffoldMessenger.of(context)
                      .showSnackBar(const SnackBar(content: Text('Enter the transaction details'), backgroundColor: kRed));
                  return;
                }
                if (w > 0 && d > 0) {
                  ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Enter either Withdrawal or Deposit, not both'), backgroundColor: kRed));
                  return;
                }
                Navigator.pop(
                  ctx,
                  BankEntry(
                    id: e?.id,
                    date: DateTime(date.year, date.month, date.day),
                    details: details.text.trim(),
                    withdrawal: w,
                    deposit: d,
                    description: desc.text.trim(),
                    fileId: e?.fileId,
                  ),
                );
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    for (final c in [details, wd, dep, desc]) {
      c.dispose();
    }
    if (saved == null) return;
    await _run(() async {
      if (saved.id == null) {
        await BankStatementService.addEntry(_bank, saved);
        _snack('Transaction added');
      } else {
        await BankStatementService.updateEntry(_bank, saved);
        _snack('Transaction updated');
      }
      await _load();
    }, 'Save failed');
  }

  Future<void> _deleteEntry(BankEntry e) async {
    if (!await _confirm('Delete transaction?', '${_df.format(e.date)}  ${e.details}', ok: 'Delete', color: kRed)) return;
    await _run(() async {
      await BankStatementService.deleteEntry(_bank, e.id!);
      _snack('Transaction deleted');
      await _load();
    }, 'Delete failed');
  }

  Future<void> _deleteAll() async {
    if (!await _confirm('Delete ALL transactions of $_bank?',
        '${_entries.length} transactions will be removed. Uploaded files stay in Files.',
        ok: 'Delete all', color: kRed)) {
      return;
    }
    await _run(() async {
      await BankStatementService.deleteAllEntries(_bank);
      _snack('All transactions of $_bank deleted');
      await _load();
    }, 'Delete failed');
  }

  // ── UI ───────────────────────────────────────────────────────────────────
  Widget _roundIcon(IconData icon, Color color, String tip, VoidCallback? onTap) => Tooltip(
    message: tip,
    child: InkWell(
      customBorder: const CircleBorder(),
      onTap: _busy ? null : onTap,
      child: Container(
        width: 40,
        height: 40,
        margin: const EdgeInsets.only(left: 10),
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

  Widget _pill(String text, IconData icon, VoidCallback? onTap) => InkWell(
    borderRadius: BorderRadius.circular(22),
    onTap: _busy ? null : onTap,
    child: Container(
      margin: const EdgeInsets.only(left: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(color: const Color(0xFFE3F0FD), borderRadius: BorderRadius.circular(22)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 18, color: const Color(0xFF1565C0)),
        const SizedBox(width: 6),
        Text(text, style: const TextStyle(color: Color(0xFF1565C0), fontWeight: FontWeight.w700, fontSize: 13)),
      ]),
    ),
  );

  Widget _dateBox(String label, DateTime d, bool isFrom) => InkWell(
    onTap: () => _pickDate(isFrom),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Text(label, style: const TextStyle(fontSize: 13, color: kSub)),
      const SizedBox(width: 6),
      Container(
        padding: const EdgeInsets.only(bottom: 2),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: kMute))),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(_df.format(d), style: const TextStyle(fontSize: 13.5, color: kText)),
          const SizedBox(width: 6),
          const Icon(Icons.calendar_month_outlined, size: 18, color: kSub),
        ]),
      ),
    ]),
  );

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final closing = rows.isEmpty ? 0.0 : rows.last.balance;

    return Container(
      color: Colors.white,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            runSpacing: 10,
            children: [
              Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                const Text('Bank name', style: TextStyle(fontSize: 12.5, color: kSub)),
                const SizedBox(height: 2),
                Container(
                  width: 260,
                  height: 40,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    border: Border.all(color: const Color(0xFFF0A93B), width: 1.4),
                    borderRadius: BorderRadius.circular(3),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _bank,
                      isExpanded: true,
                      itemHeight: null,
                      dropdownColor: Colors.white,
                      icon: const Icon(Icons.arrow_drop_down_rounded, color: kSub),
                      selectedItemBuilder: (_) => [
                        for (final b in BankStatementService.banks)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Text(b.toUpperCase(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13, height: 1.2, color: kLink, fontWeight: FontWeight.w700)),
                          ),
                      ],
                      items: [
                        for (final b in BankStatementService.banks)
                          DropdownMenuItem(value: b, child: Text(b, style: const TextStyle(fontSize: 13.5, color: kText))),
                      ],
                      onChanged: (v) {
                        if (v == null || v == _bank) return;
                        setState(() => _bank = v);
                        _load();
                      },
                    ),
                  ),
                ),
              ]),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                color: const Color(0xFFF4F5F7),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  _dateBox('From', _from, true),
                  const SizedBox(width: 18),
                  _dateBox('To', _to, false),
                ]),
              ),
              Row(mainAxisSize: MainAxisSize.min, children: [
                _pill('Add', Icons.add_rounded, () => _editEntry()),
                PopupMenuButton<String>(
                  tooltip: 'Upload Excel / PDF to this bank',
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
                _roundIcon(Icons.grid_on_rounded, kGreen, 'Export Excel (dates shown)', _exportExcel),
                _roundIcon(Icons.picture_as_pdf_outlined, kRed, 'Export PDF / Print (dates shown)', _exportPdf),
                PopupMenuButton<String>(
                  tooltip: 'More',
                  color: Colors.white,
                  enabled: !_busy && _entries.isNotEmpty,
                  icon: const Icon(Icons.more_vert_rounded, color: kSub),
                  onSelected: (_) => _deleteAll(),
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: 'all',
                      child: Row(children: [
                        Icon(Icons.delete_sweep_outlined, size: 18, color: kRed),
                        SizedBox(width: 10),
                        Text('Delete all transactions', style: TextStyle(color: kRed, fontWeight: FontWeight.w600)),
                      ]),
                    ),
                  ],
                ),
              ]),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 4),
          child: Text(
            _loading
                ? ''
                : _entries.isEmpty
                ? 'No transactions for $_bank yet. Use Upload ▾ → Upload Excel, or + Add.'
                : '${_entries.length} transactions  •  ${_files.length} files',
            style: const TextStyle(fontSize: 11.5, color: kSub),
          ),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(18, 8, 18, 8),
          child: Text('TRANSACTIONS', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: kText, letterSpacing: 0.3)),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
              ? Center(child: Text('Could not load: $_error', style: const TextStyle(color: kRed)))
              : Padding(padding: const EdgeInsets.symmetric(horizontal: 18), child: _table(rows)),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: kBorder))),
          child: Row(children: [
            if (_busy) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            const Spacer(),
            const Text('Balance', style: TextStyle(fontSize: 14, color: kText)),
            const SizedBox(width: 60),
            Text('₹ ${_money.format(closing)}', style: const TextStyle(fontSize: 14.5, color: kText, fontWeight: FontWeight.w600)),
          ]),
        ),
      ]),
    );
  }

  Widget _table(List<StatementRow> rows) {
    const head = TextStyle(fontSize: 12.5, color: kSub, fontWeight: FontWeight.w600);
    const cellStyle = TextStyle(fontSize: 12.5, color: kText);
    Widget vline() => Container(width: 1, color: kBorder);
    Widget c(Widget child, int flex, {Alignment align = Alignment.centerLeft}) => Expanded(
      flex: flex,
      child: Container(alignment: align, padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7), child: child),
    );
    String m(double v) => v == 0 ? '' : '₹ ${_money.format(v)}';

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        color: kHead,
        child: Row(children: [
          c(const Text('Date', style: head), 2),
          c(const Text('Description', style: head), 4),
          c(const Text('Withdrawal Amount', style: head), 3, align: Alignment.centerRight),
          c(const Text('Deposit Amount', style: head), 3, align: Alignment.centerRight),
          c(const Text('Balance Amount', style: head), 3, align: Alignment.centerRight),
          const SizedBox(width: 40),
        ]),
      ),
      Expanded(
        child: ListView.builder(
          itemCount: rows.length,
          itemBuilder: (_, i) {
            final r = rows[i];
            return Container(
              color: i.isEven ? kZebra : Colors.white,
              child: IntrinsicHeight(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  c(Text(_df.format(r.date), style: cellStyle), 2, align: Alignment.topLeft),
                  vline(),
                  c(
                    Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Text(r.details, style: cellStyle),
                      if (r.description.trim().isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text('Description: ${r.description.trim()}', style: const TextStyle(fontSize: 11.5, color: kSub)),
                      ],
                    ]),
                    4,
                    align: Alignment.topLeft,
                  ),
                  vline(),
                  c(Text(r.forward ? '' : m(r.withdrawal), style: const TextStyle(fontSize: 12.5, color: kRed)), 3,
                      align: Alignment.topRight),
                  vline(),
                  c(Text(r.forward ? '' : m(r.deposit), style: cellStyle), 3, align: Alignment.topRight),
                  vline(),
                  c(Text('₹ ${_money.format(r.balance)}', style: cellStyle), 3, align: Alignment.topRight),
                  SizedBox(
                    width: 40,
                    child: r.entry == null
                        ? null
                        : PopupMenuButton<String>(
                      tooltip: 'Edit / Delete',
                      color: Colors.white,
                      icon: const Icon(Icons.more_vert_rounded, size: 18, color: kSub),
                      onSelected: (v) => v == 'edit' ? _editEntry(r.entry) : _deleteEntry(r.entry!),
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
              ),
            );
          },
        ),
      ),
    ]);
  }
}