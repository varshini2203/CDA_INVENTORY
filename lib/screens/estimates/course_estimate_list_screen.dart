// lib/screens/estimates/course_estimate_list_screen.dart
//
// Course Estimate list (opened from Estimate / Quotation → "Course Estimate").
// Search, status filter, totals card, table with ⋮ actions
// (Edit, Preview, Share, Mark as Joined / Open, Cancel, Duplicate, Delete),
// Excel and PDF export of the list.

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:printing/printing.dart';

import 'package:cda_inventory/models/course_estimate.dart';
import 'package:cda_inventory/screens/estimates/add_course_estimate_screen.dart';
import 'package:cda_inventory/services/course_estimate_pdf_service.dart';
import 'package:cda_inventory/services/course_estimate_service.dart';
import 'package:cda_inventory/services/sales_export_service.dart';
import 'package:cda_inventory/widgets/reports/branch_filter_bar.dart';
import 'package:cda_inventory/widgets/reports/pdf_preview_page.dart';

class CourseEstimateListScreen extends StatefulWidget {
  const CourseEstimateListScreen({super.key});

  @override
  State<CourseEstimateListScreen> createState() => _CourseEstimateListScreenState();
}

class _CourseEstimateListScreenState extends State<CourseEstimateListScreen> {
  static const Color kBg = Color(0xFFF4F6F9);
  static const Color kBlue = Color(0xFF2F6FE4);
  static const Color kRed = Color(0xFFE94D5F);
  static const Color kGreen = Color(0xFF00A383);
  static const Color kAmber = Color(0xFFF5A300);
  static const Color kBorder = Color(0xFFE3E7EE);
  static const Color kHeaderBg = Color(0xFFF7F9FC);
  static const Color kTextDark = Color(0xFF111827);
  static const Color kTextSub = Color(0xFF4B5563);
  static const Color kTextMute = Color(0xFF9CA3AF);

  final _search = TextEditingController();
  List<CourseEstimate> _all = [];
  bool _loading = true;
  String? _error;
  String _status = 'All Status';

  final _df = DateFormat('dd-MM-yyyy');
  final _money = NumberFormat('#,##,##0', 'en_IN');

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await CourseEstimateService.getAll();
      if (mounted) setState(() => _all = list);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<CourseEstimate> get _rows {
    final q = _search.text.trim().toLowerCase();
    return _all.where((e) {
      if (_status != 'All Status' && e.status != _status) return false;
      if (q.isEmpty) return true;
      return e.studentName.toLowerCase().contains(q) ||
          e.courseName.toLowerCase().contains(q) ||
          e.refNo.toLowerCase().contains(q) ||
          e.phone.contains(q);
    }).toList();
  }

  void _snack(String m, {bool error = false}) => ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(m), backgroundColor: error ? kRed : kGreen, behavior: SnackBarBehavior.floating));

  Future<void> _open({CourseEstimate? existing}) async {
    final r = await Navigator.push(
      context,
      MaterialPageRoute(
        settings: const RouteSettings(name: 'Add Course Estimate'),
        builder: (_) => AddCourseEstimateScreen(existing: existing),
      ),
    );
    if (r == true) _load();
  }

  Future<void> _duplicate(CourseEstimate e) async {
    final next = await CourseEstimateService.nextRefNo();
    final copy = CourseEstimate(
      refNo: next,
      date: DateTime.now(),
      validTill: DateTime.now().add(const Duration(days: 15)),
      studentName: e.studentName,
      phone: e.phone,
      email: e.email,
      address: e.address,
      courseName: e.courseName,
      duration: e.duration,
      durationUnit: e.durationUnit,
      batchStart: e.batchStart,
      mode: e.mode,
      branch: e.branch,
      courseFee: e.courseFee,
      discountPercent: e.discountPercent,
      gstPercent: e.gstPercent,
      paymentPlan: e.paymentPlan,
      includes: e.includes,
      notes: e.notes,
    );
    if (!mounted) return;
    await _open(existing: copy); // no id → saved as a new estimate
  }

  Future<void> _preview(CourseEstimate e) async {
    try {
      final bytes = await CourseEstimatePdfService.generate(e);
      if (!mounted) return;
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => PdfPreviewPage(bytes: bytes, title: 'Course_Quotation_${e.refNo}'),
      ));
    } catch (err) {
      _snack('Preview failed: $err', error: true);
    }
  }

  Future<void> _share(CourseEstimate e) async {
    try {
      final bytes = await CourseEstimatePdfService.generate(e);
      await Printing.sharePdf(bytes: bytes, filename: 'Course_Quotation_${e.refNo}.pdf');
    } catch (err) {
      _snack('Share failed: $err', error: true);
    }
  }

  Future<void> _setStatus(CourseEstimate e, String s) async {
    try {
      await CourseEstimateService.setStatus(e.id!, s);
      _snack('${e.refNo} marked as $s');
      _load();
    } catch (err) {
      _snack('Could not update: $err', error: true);
    }
  }

  Future<void> _delete(CourseEstimate e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        title: const Text('Delete Course Estimate?', style: TextStyle(color: kTextDark, fontWeight: FontWeight.w700)),
        content: Text('${e.refNo} – ${e.studentName} will be deleted permanently.',
            style: const TextStyle(color: kTextDark)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: kRed, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await CourseEstimateService.delete(e.id!);
      _snack('Deleted ${e.refNo}');
      _load();
    } catch (err) {
      _snack('Could not delete: $err', error: true);
    }
  }

  // ── Export list ─────────────────────────────────────────────────────────
  static const _headers = [
    'Date', 'Ref No', 'Student Name', 'Phone', 'Course', 'Duration', 'Mode', 'Branch', 'Total', 'Advance', 'Balance', 'Status'
  ];

  List<List<Object?>> _exportRows() => [
    for (final e in _rows)
      [
        _df.format(e.date), e.refNo, e.studentName, e.phone, e.courseName, e.durationLabel, e.mode,
        branchDisplayName(e.branch), e.total, e.advancePaid, e.balance, e.status,
      ]
  ];

  Future<void> _excel() async {
    if (_rows.isEmpty) {
      _snack('Nothing to export', error: true);
      return;
    }
    try {
      await SalesExportService.excel(
        title: 'Course Estimates',
        headers: _headers,
        rows: _exportRows(),
        sumCols: const {8, 9, 10},
      );
    } catch (e) {
      _snack('Excel failed: $e', error: true);
    }
  }

  Future<void> _pdf() async {
    if (_rows.isEmpty) {
      _snack('Nothing to export', error: true);
      return;
    }
    try {
      await SalesExportService.pdf(
        title: 'Course Estimates',
        headers: _headers,
        rows: _exportRows(),
        moneyCols: const {8, 9, 10},
        sumCols: const {8, 9, 10},
      );
    } catch (e) {
      _snack('PDF failed: $e', error: true);
    }
  }

  // ── UI ──────────────────────────────────────────────────────────────────
  Color _statusColor(String s) => s == 'Joined' ? kGreen : s == 'Cancelled' ? kTextMute : kAmber;

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final open = rows.where((e) => e.status == 'Open').fold<double>(0, (s, e) => s + e.total);
    final joined = rows.where((e) => e.status == 'Joined').fold<double>(0, (s, e) => s + e.total);
    final total = rows.where((e) => e.status != 'Cancelled').fold<double>(0, (s, e) => s + e.total);

    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(
        backgroundColor: kBg,
        surfaceTintColor: kBg,
        foregroundColor: kTextDark,
        elevation: 0,
        title: const Text('Course Estimate', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
        actions: [
          IconButton(tooltip: 'Refresh', onPressed: _load, icon: const Icon(Icons.refresh_rounded)),
          const SizedBox(width: 6),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 24),
        children: [
          Row(children: [
            const Text('Course Estimate / Quotation',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: kTextDark)),
            const Spacer(),
            ElevatedButton.icon(
              onPressed: () => _open(),
              style: ElevatedButton.styleFrom(
                backgroundColor: kRed,
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Add Course Estimate', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
            ),
          ]),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                style: const TextStyle(fontSize: 13.5, color: kTextDark),
                decoration: InputDecoration(
                  hintText: 'Search student, course, ref no or phone',
                  hintStyle: const TextStyle(color: kTextMute),
                  prefixIcon: const Icon(Icons.search_rounded, color: kTextMute),
                  isDense: true,
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: kBorder)),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: kBorder)),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: kBorder),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: _status,
                  dropdownColor: Colors.white,
                  style: const TextStyle(fontSize: 13, color: kTextDark, fontWeight: FontWeight.w600),
                  items: [
                    for (final s in ['All Status', ...CourseEstimate.statuses]) DropdownMenuItem(value: s, child: Text(s)),
                  ],
                  onChanged: (v) => setState(() => _status = v ?? 'All Status'),
                ),
              ),
            ),
            const SizedBox(width: 10),
            OutlinedButton.icon(
              onPressed: _excel,
              icon: const Icon(Icons.grid_on_rounded, size: 17, color: kGreen),
              label: const Text('Excel', style: TextStyle(color: kTextDark)),
              style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: kBorder),
                  backgroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16)),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: _pdf,
              icon: const Icon(Icons.picture_as_pdf_outlined, size: 17, color: kRed),
              label: const Text('PDF', style: TextStyle(color: kTextDark)),
              style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: kBorder),
                  backgroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16)),
            ),
          ]),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
                color: Colors.white, borderRadius: BorderRadius.circular(10), border: Border.all(color: kBorder)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Total Course Quotations', style: TextStyle(fontSize: 13, color: kTextSub, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text('₹${_money.format(total)}',
                  style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: kTextDark)),
              const SizedBox(height: 4),
              Text('Joined: ₹${_money.format(joined)}  |  Open: ₹${_money.format(open)}  |  ${rows.length} quotations',
                  style: const TextStyle(fontSize: 12.5, color: kTextSub)),
            ]),
          ),
          const SizedBox(height: 14),
          if (_loading)
            const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
          else if (_error != null)
            Padding(
              padding: const EdgeInsets.all(30),
              child: Center(child: Text('Could not load: $_error', style: const TextStyle(color: kRed))),
            )
          else if (rows.isEmpty)
              Container(
                padding: const EdgeInsets.all(36),
                decoration: BoxDecoration(
                    color: Colors.white, borderRadius: BorderRadius.circular(10), border: Border.all(color: kBorder)),
                child: const Column(children: [
                  Icon(Icons.school_outlined, size: 44, color: kTextMute),
                  SizedBox(height: 10),
                  Text('No course estimates yet', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: kTextDark)),
                  SizedBox(height: 4),
                  Text('Tap "+ Add Course Estimate" to create one', style: TextStyle(color: kTextSub)),
                ]),
              )
            else
              _table(rows),
        ],
      ),
    );
  }

  Widget _table(List<CourseEstimate> rows) {
    const flex = [2, 2, 3, 4, 2, 2, 2, 2, 1];
    Widget cell(String t, int f, {TextAlign align = TextAlign.left, TextStyle? style}) => Expanded(
      flex: f,
      child: Text(t,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: align,
          style: style ?? const TextStyle(fontSize: 13, color: kTextDark)),
    );
    const head = TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: kTextSub);
    return Container(
      decoration: BoxDecoration(
          color: Colors.white, borderRadius: BorderRadius.circular(10), border: Border.all(color: kBorder)),
      child: Column(children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: const BoxDecoration(
            color: kHeaderBg,
            borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
          ),
          child: Row(children: [
            cell('Date', flex[0], style: head),
            cell('Ref No', flex[1], style: head),
            cell('Student Name', flex[2], style: head),
            cell('Course', flex[3], style: head),
            cell('Duration', flex[4], style: head),
            cell('Amount', flex[5], style: head, align: TextAlign.right),
            cell('Balance', flex[6], style: head, align: TextAlign.right),
            cell('   Status', flex[7], style: head),
            const SizedBox(width: 40),
          ]),
        ),
        for (final e in rows)
          InkWell(
            onTap: () => _open(existing: e),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: kBorder))),
              child: Row(children: [
                cell(_df.format(e.date), flex[0]),
                cell(e.refNo, flex[1]),
                cell(e.studentName, flex[2], style: const TextStyle(fontSize: 13, color: kTextDark, fontWeight: FontWeight.w700)),
                cell(e.courseName, flex[3]),
                cell(e.durationLabel, flex[4]),
                cell('₹${_money.format(e.total)}', flex[5],
                    align: TextAlign.right, style: const TextStyle(fontSize: 13, color: kTextDark, fontWeight: FontWeight.w700)),
                cell('₹${_money.format(e.balance)}', flex[6], align: TextAlign.right, style: const TextStyle(fontSize: 13, color: kTextSub)),
                cell('   ${e.status}', flex[7],
                    style: TextStyle(fontSize: 13, color: _statusColor(e.status), fontWeight: FontWeight.w700)),
                SizedBox(width: 40, child: _menu(e)),
              ]),
            ),
          ),
      ]),
    );
  }

  Widget _menu(CourseEstimate e) => PopupMenuButton<String>(
    icon: const Icon(Icons.more_vert_rounded, color: kTextSub, size: 20),
    color: Colors.white,
    onSelected: (v) {
      switch (v) {
        case 'edit':
          _open(existing: e);
          break;
        case 'preview':
          _preview(e);
          break;
        case 'share':
          _share(e);
          break;
        case 'joined':
          _setStatus(e, 'Joined');
          break;
        case 'open':
          _setStatus(e, 'Open');
          break;
        case 'cancel':
          _setStatus(e, 'Cancelled');
          break;
        case 'duplicate':
          _duplicate(e);
          break;
        case 'delete':
          _delete(e);
          break;
      }
    },
    itemBuilder: (_) {
      PopupMenuItem<String> item(String v, String t, IconData i, {Color c = kTextDark}) => PopupMenuItem(
        value: v,
        child: Row(children: [
          Icon(i, size: 18, color: c),
          const SizedBox(width: 10),
          Text(t, style: TextStyle(color: c, fontWeight: FontWeight.w600, fontSize: 13.5)),
        ]),
      );
      return [
        item('edit', 'View / Edit', Icons.edit_outlined),
        item('preview', 'Preview / Print', Icons.visibility_outlined),
        item('share', 'Share PDF', Icons.share_outlined),
        if (e.status != 'Joined') item('joined', 'Mark as Joined', Icons.how_to_reg_outlined, c: kGreen),
        if (e.status != 'Open') item('open', 'Mark as Open', Icons.radio_button_unchecked),
        if (e.status != 'Cancelled') item('cancel', 'Cancel Quotation', Icons.block_rounded),
        item('duplicate', 'Duplicate', Icons.copy_rounded),
        item('delete', 'Delete', Icons.delete_outline_rounded, c: kRed),
      ];
    },
  );
}