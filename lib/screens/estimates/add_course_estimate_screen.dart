// lib/screens/estimates/add_course_estimate_screen.dart
//
// Course Estimate / Course Quotation page (Vyapar-style white page):
//
//   Student Details : Student Name*, Phone No., Email ID, Address / City
//   Course Details  : Course Name* (type or pick), Duration + unit,
//                     Batch Start Date, Training Mode
//   Right side      : Ref No (CE-001…), Date, Valid Till, Firm / Branch, Status
//   Fee Details     : Course Fee, Discount %, GST %, Advance Paid,
//                     Payment Plan → Total, Balance, per-installment amount
//   Course Includes : tick list (Certificate, Study Material, Simulator…)
//   Notes
//   Bottom bar      : Preview · Share · Save

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:printing/printing.dart';

import 'package:cda_inventory/models/course_estimate.dart';
import 'package:cda_inventory/services/course_estimate_pdf_service.dart';
import 'package:cda_inventory/services/course_estimate_service.dart';
import 'package:cda_inventory/services/current_user_service.dart';
import 'package:cda_inventory/widgets/common/email_id_field.dart';
import 'package:cda_inventory/widgets/reports/branch_filter_bar.dart';
import 'package:cda_inventory/widgets/reports/pdf_preview_page.dart';

class AddCourseEstimateScreen extends StatefulWidget {
  final CourseEstimate? existing;
  const AddCourseEstimateScreen({super.key, this.existing});

  @override
  State<AddCourseEstimateScreen> createState() => _AddCourseEstimateScreenState();
}

class _AddCourseEstimateScreenState extends State<AddCourseEstimateScreen> {
  static const Color kBg = Color(0xFFF4F6F9);
  static const Color kTabBar = Color(0xFFECEEF1);
  static const Color kBlue = Color(0xFF2F6FE4);
  static const Color kRed = Color(0xFFE94D5F);
  static const Color kGreen = Color(0xFF00A383);
  static const Color kBorder = Color(0xFFE3E7EE);
  static const Color kHeaderBg = Color(0xFFF7F9FC);
  static const Color kTextDark = Color(0xFF111827);
  static const Color kTextSub = Color(0xFF4B5563);
  static const Color kTextMute = Color(0xFF9CA3AF);

  final _formKey = GlobalKey<FormState>();

  final _studentController = TextEditingController();
  final _phoneController = TextEditingController();
  final _emailController = TextEditingController();
  final _addressController = TextEditingController();
  final _courseController = TextEditingController();
  final _courseFocus = FocusNode();
  final _durationController = TextEditingController();
  final _feeController = TextEditingController();
  final _discController = TextEditingController();
  final _advanceController = TextEditingController();
  final _notesController = TextEditingController();
  final _refController = TextEditingController();

  DateTime _date = DateTime.now();
  DateTime? _validTill;
  DateTime? _batchStart;
  String _durationUnit = 'Days';
  String _mode = 'Offline';
  String _branch = kBranch1;
  String _status = 'Open';
  double _gst = 18;
  String _plan = 'Full Payment';
  final Set<String> _includes = {};

  List<String> _courseNames = List.of(CourseEstimate.courseSuggestions);
  bool _saving = false;

  bool get _isEdit => widget.existing?.id != null;
  final _df = DateFormat('dd/MM/yyyy');
  final _money = NumberFormat('#,##,##0.00', 'en_IN');

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    if (e != null) {
      _studentController.text = e.studentName;
      _phoneController.text = e.phone;
      _emailController.text = e.email;
      _addressController.text = e.address;
      _courseController.text = e.courseName;
      _durationController.text = e.duration <= 0 ? '' : _num(e.duration);
      _feeController.text = e.courseFee <= 0 ? '' : _num(e.courseFee);
      _discController.text = e.discountPercent <= 0 ? '' : _num(e.discountPercent);
      _advanceController.text = e.advancePaid <= 0 ? '' : _num(e.advancePaid);
      _notesController.text = e.notes;
      _refController.text = e.refNo;
      _date = e.date;
      _validTill = e.validTill;
      _batchStart = e.batchStart;
      _durationUnit = CourseEstimate.durationUnits.contains(e.durationUnit) ? e.durationUnit : 'Days';
      _mode = CourseEstimate.modes.contains(e.mode) ? e.mode : 'Offline';
      _branch = normalizeBranch(e.branch) ?? kBranch1;
      _status = CourseEstimate.statuses.contains(e.status) ? e.status : 'Open';
      _gst = CourseEstimate.gstRates.contains(e.gstPercent) ? e.gstPercent : 18;
      _plan = CourseEstimate.paymentPlans.contains(e.paymentPlan) ? e.paymentPlan : 'Full Payment';
      _includes.addAll(e.includes);
    } else {
      _validTill = DateTime.now().add(const Duration(days: 15));
      _includes.addAll(['Course Completion Certificate', 'Study Material', 'Practical Flying Sessions']);
      CourseEstimateService.nextRefNo().then((n) {
        if (mounted && _refController.text.trim().isEmpty) setState(() => _refController.text = n);
      });
    }
    CourseEstimateService.usedCourseNames().then((used) {
      if (!mounted) return;
      final all = {...CourseEstimate.courseSuggestions, ...used}.toList();
      setState(() => _courseNames = all);
    });
  }

  @override
  void dispose() {
    for (final c in [
      _studentController, _phoneController, _emailController, _addressController, _courseController,
      _durationController, _feeController, _discController, _advanceController, _notesController, _refController,
    ]) {
      c.dispose();
    }
    _courseFocus.dispose();
    super.dispose();
  }

  String _num(double v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toString();
  double _d(TextEditingController c) => double.tryParse(c.text.trim()) ?? 0;

  CourseEstimate _build() => CourseEstimate(
    id: widget.existing?.id,
    refNo: _refController.text.trim(),
    date: _date,
    validTill: _validTill,
    status: _status,
    studentName: _studentController.text.trim(),
    phone: _phoneController.text.trim(),
    email: _emailController.text.trim(),
    address: _addressController.text.trim(),
    courseName: _courseController.text.trim(),
    duration: _d(_durationController),
    durationUnit: _durationUnit,
    batchStart: _batchStart,
    mode: _mode,
    branch: _branch,
    courseFee: _d(_feeController),
    discountPercent: _d(_discController).clamp(0, 100).toDouble(),
    gstPercent: _gst,
    advancePaid: _d(_advanceController),
    paymentPlan: _plan,
    includes: CourseEstimate.includeOptions.where(_includes.contains).toList(),
    notes: _notesController.text.trim(),
    createdBy: widget.existing?.createdBy ?? CurrentUserService.nameSync,
    createdAt: widget.existing?.createdAt,
  );

  void _snack(String m, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(m), backgroundColor: error ? kRed : kGreen, behavior: SnackBarBehavior.floating));
  }

  bool _check() {
    if (_studentController.text.trim().isEmpty) {
      _snack('Student name is required', error: true);
      return false;
    }
    final emailErr = EmailIdField.problem(_emailController.text);
    if (emailErr != null) {
      _snack(emailErr, error: true);
      return false;
    }
    if (_courseController.text.trim().isEmpty) {
      _snack('Course name is required', error: true);
      return false;
    }
    if (_d(_feeController) <= 0) {
      _snack('Enter the course fee', error: true);
      return false;
    }
    if (_refController.text.trim().isEmpty) {
      _snack('Ref No. is required', error: true);
      return false;
    }
    return true;
  }

  Future<void> _save() async {
    if (_saving || !_check()) return;
    setState(() => _saving = true);
    try {
      final ref = _refController.text.trim();
      if (await CourseEstimateService.refNoExists(ref, exceptId: widget.existing?.id)) {
        _snack('Ref No. $ref already exists', error: true);
        return;
      }
      final e = _build();
      if (_isEdit) {
        await CourseEstimateService.update(e.id!, e);
      } else {
        await CourseEstimateService.add(e);
      }
      if (!mounted) return;
      _snack(_isEdit ? 'Course estimate updated' : 'Course estimate saved');
      Navigator.pop(context, true);
    } catch (e) {
      _snack('Could not save: $e', error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _preview() async {
    if (!_check()) return;
    final e = _build();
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

  Future<void> _share() async {
    if (!_check()) return;
    final e = _build();
    try {
      final bytes = await CourseEstimatePdfService.generate(e);
      await Printing.sharePdf(bytes: bytes, filename: 'Course_Quotation_${e.refNo}.pdf');
    } catch (err) {
      _snack('Share failed: $err', error: true);
    }
  }

  Future<DateTime?> _pick(DateTime? initial) => showDatePicker(
    context: context,
    initialDate: initial ?? DateTime.now(),
    firstDate: DateTime(2020),
    lastDate: DateTime(2100),
    builder: (ctx, child) => Theme(
      data: Theme.of(ctx).copyWith(
        colorScheme: const ColorScheme.light(primary: kBlue, onSurface: kTextDark, surface: Colors.white),
      ),
      child: child!,
    ),
  );

  // ── UI helpers ──────────────────────────────────────────────────────────
  InputDecoration _dec({String? hint, String? label, String? prefix}) => InputDecoration(
    hintText: hint,
    labelText: label,
    prefixText: prefix,
    hintStyle: const TextStyle(color: kTextMute, fontSize: 13),
    labelStyle: const TextStyle(color: kTextSub, fontSize: 13),
    isDense: true,
    filled: true,
    fillColor: Colors.white,
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: kBorder)),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: kBorder)),
    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: kBlue)),
  );

  Widget _text(TextEditingController c, String hint,
      {TextInputType? type, String? prefix, ValueChanged<String>? onChanged, int maxLines = 1, TextCapitalization cap = TextCapitalization.none}) =>
      TextFormField(
        controller: c,
        keyboardType: type,
        maxLines: maxLines,
        textCapitalization: cap,
        onChanged: onChanged ?? (_) => setState(() {}),
        style: const TextStyle(color: kTextDark, fontSize: 13),
        decoration: _dec(label: hint, prefix: prefix),
      );

  Widget _drop<T>(String label, T value, List<T> items, ValueChanged<T> onChanged, {String Function(T)? text}) =>
      DropdownButtonFormField<T>(
        initialValue: value,
        isExpanded: true,
        isDense: true,
        dropdownColor: Colors.white,
        style: const TextStyle(color: kTextDark, fontSize: 13),
        decoration: _dec(label: label),
        items: [for (final i in items) DropdownMenuItem(value: i, child: Text(text?.call(i) ?? '$i'))],
        onChanged: (v) {
          if (v != null) setState(() => onChanged(v));
        },
      );

  Widget _dateBox(String label, DateTime? value, ValueChanged<DateTime?> onPick, {bool clearable = false}) => InkWell(
    onTap: () async {
      final d = await _pick(value);
      if (d != null) setState(() => onPick(d));
    },
    child: InputDecorator(
      decoration: _dec(label: label).copyWith(
        suffixIcon: clearable && value != null
            ? IconButton(
          icon: const Icon(Icons.close_rounded, size: 16, color: kTextMute),
          onPressed: () => setState(() => onPick(null)),
        )
            : const Icon(Icons.calendar_today_rounded, size: 16, color: kBlue),
      ),
      child: Text(value == null ? 'Select' : _df.format(value),
          style: TextStyle(fontSize: 13, color: value == null ? kTextMute : kTextDark)),
    ),
  );

  Widget _section(String title, IconData icon, Widget child) => Container(
    margin: const EdgeInsets.only(bottom: 14),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: kBorder),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: const BoxDecoration(
          color: kHeaderBg,
          border: Border(bottom: BorderSide(color: kBorder)),
          borderRadius: BorderRadius.vertical(top: Radius.circular(8)),
        ),
        child: Row(children: [
          Icon(icon, size: 17, color: kBlue),
          const SizedBox(width: 8),
          Text(title, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: kTextDark)),
        ]),
      ),
      Padding(padding: const EdgeInsets.all(14), child: child),
    ]),
  );

  Widget _grid(List<Widget> children, {int cols = 2}) => LayoutBuilder(builder: (context, c) {
    final n = c.maxWidth < 560 ? 1 : cols;
    final w = (c.maxWidth - (n - 1) * 12) / n;
    return Wrap(spacing: 12, runSpacing: 12, children: [for (final ch in children) SizedBox(width: w, child: ch)]);
  });

  // ── Course name: type anything or pick a suggestion ─────────────────────
  Widget _courseField() => RawAutocomplete<String>(
    textEditingController: _courseController,
    focusNode: _courseFocus,
    optionsBuilder: (v) {
      final q = v.text.trim().toLowerCase();
      if (q.isEmpty) return _courseNames;
      return _courseNames.where((n) => n.toLowerCase().contains(q));
    },
    onSelected: (_) => setState(() {}),
    fieldViewBuilder: (context, controller, focus, _) => TextFormField(
      controller: controller,
      focusNode: focus,
      textCapitalization: TextCapitalization.words,
      onChanged: (_) => setState(() {}),
      style: const TextStyle(color: kTextDark, fontSize: 13),
      decoration: _dec(label: 'Course Name *').copyWith(
        hintText: 'Type or pick a course',
        suffixIcon: const Icon(Icons.keyboard_arrow_down_rounded, color: kTextMute),
      ),
    ),
    optionsViewBuilder: (context, onSelected, options) => Align(
      alignment: Alignment.topLeft,
      child: Material(
        elevation: 4,
        color: Colors.white,
        borderRadius: BorderRadius.circular(6),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 260, maxWidth: 420),
          child: ListView(
            padding: EdgeInsets.zero,
            shrinkWrap: true,
            children: [
              for (final o in options)
                InkWell(
                  onTap: () => onSelected(o),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    child: Row(children: [
                      const Icon(Icons.school_outlined, size: 16, color: kTextSub),
                      const SizedBox(width: 10),
                      Expanded(child: Text(o, style: const TextStyle(fontSize: 13, color: kTextDark, fontWeight: FontWeight.w500))),
                    ]),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );

  // ── Build ───────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final e = _build();
    return Scaffold(
      backgroundColor: kBg,
      body: SafeArea(
        child: Column(children: [
          // Tab bar like Vyapar
          Container(
            color: kTabBar,
            padding: const EdgeInsets.fromLTRB(4, 6, 8, 0),
            child: Row(children: [
              IconButton(
                icon: const Icon(Icons.arrow_back_rounded, color: kTextSub, size: 20),
                onPressed: () => Navigator.pop(context),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(6)),
                ),
                child: Text(_isEdit ? 'Edit Course Estimate' : 'Course Estimate #1',
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: kTextDark)),
              ),
              const Spacer(),
              IconButton(
                tooltip: 'Preview',
                icon: const Icon(Icons.print_outlined, color: kTextSub, size: 20),
                onPressed: _preview,
              ),
            ]),
          ),
          Expanded(
            child: Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                children: [
                  const Text('Course Estimate / Quotation',
                      style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: kTextDark)),
                  const SizedBox(height: 14),
                  LayoutBuilder(builder: (context, c) {
                    final wide = c.maxWidth >= 900;
                    final left = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      _section('Student Details', Icons.person_outline_rounded, _grid([
                        _text(_studentController, 'Student Name *', cap: TextCapitalization.words),
                        _text(_phoneController, 'Phone No.', type: TextInputType.phone),
                        EmailIdField(controller: _emailController, decoration: _dec(label: 'Email ID')),
                        _text(_addressController, 'Address / City', cap: TextCapitalization.words),
                      ])),
                      _section('Course Details', Icons.school_outlined, Column(children: [
                        _courseField(),
                        const SizedBox(height: 12),
                        _grid([
                          Row(children: [
                            Expanded(child: _text(_durationController, 'Duration',
                                type: const TextInputType.numberWithOptions(decimal: true))),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 120,
                              child: _drop('Unit', _durationUnit, CourseEstimate.durationUnits, (v) => _durationUnit = v),
                            ),
                          ]),
                          _dateBox('Batch Start Date', _batchStart, (d) => _batchStart = d, clearable: true),
                          _drop('Training Mode', _mode, CourseEstimate.modes, (v) => _mode = v),
                        ]),
                      ])),
                    ]);
                    final right = _section('Quotation Details', Icons.receipt_long_outlined, Column(children: [
                      _text(_refController, 'Ref No.'),
                      const SizedBox(height: 12),
                      _dateBox('Date', _date, (d) => _date = d ?? _date),
                      const SizedBox(height: 12),
                      _dateBox('Valid Till', _validTill, (d) => _validTill = d, clearable: true),
                      const SizedBox(height: 12),
                      _drop('Firm / Branch', _branch, const [kBranch1, kBranch2], (v) => _branch = v,
                          text: (b) => branchDisplayName(b)),
                      const SizedBox(height: 12),
                      _drop('Status', _status, CourseEstimate.statuses, (v) => _status = v),
                    ]));
                    if (!wide) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [left, right]);
                    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(flex: 3, child: left),
                      const SizedBox(width: 14),
                      Expanded(flex: 2, child: right),
                    ]);
                  }),
                  _section('Fee Details', Icons.currency_rupee_rounded, LayoutBuilder(builder: (context, c) {
                    final wide = c.maxWidth >= 800;
                    final inputs = _grid([
                      _text(_feeController, 'Course Fee *', prefix: '₹ ',
                          type: const TextInputType.numberWithOptions(decimal: true)),
                      _text(_discController, 'Discount %', type: const TextInputType.numberWithOptions(decimal: true)),
                      _drop<double>('GST %', _gst, CourseEstimate.gstRates, (v) => _gst = v,
                          text: (g) => g == 0 ? 'No GST' : 'GST ${g.toStringAsFixed(0)}%'),
                      _text(_advanceController, 'Advance Paid', prefix: '₹ ',
                          type: const TextInputType.numberWithOptions(decimal: true)),
                      _drop('Payment Plan', _plan, CourseEstimate.paymentPlans, (v) => _plan = v),
                    ]);
                    final summary = _summary(e);
                    if (!wide) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [inputs, const SizedBox(height: 14), summary]);
                    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(flex: 3, child: inputs),
                      const SizedBox(width: 16),
                      Expanded(flex: 2, child: summary),
                    ]);
                  })),
                  _section('Course Includes', Icons.checklist_rounded, Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final i in CourseEstimate.includeOptions)
                      FilterChip(
                        label: Text(i),
                        selected: _includes.contains(i),
                        showCheckmark: true,
                        checkmarkColor: kBlue,
                        selectedColor: const Color(0xFFE8F0FE),
                        backgroundColor: Colors.white,
                        side: BorderSide(color: _includes.contains(i) ? kBlue : kBorder),
                        labelStyle: TextStyle(
                            fontSize: 12.5,
                            color: _includes.contains(i) ? kBlue : kTextDark,
                            fontWeight: FontWeight.w600),
                        onSelected: (v) => setState(() => v ? _includes.add(i) : _includes.remove(i)),
                      ),
                  ])),
                  _section('Notes', Icons.sticky_note_2_outlined,
                      _text(_notesController, 'Notes (shown on the quotation)', maxLines: 3)),
                ],
              ),
            ),
          ),
          // Bottom bar
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            decoration: const BoxDecoration(color: Colors.white, border: Border(top: BorderSide(color: kBorder))),
            child: Row(children: [
              Text('Total: ₹${_money.format(e.total)}',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: kTextDark)),
              const Spacer(),
              OutlinedButton.icon(
                onPressed: _preview,
                icon: const Icon(Icons.visibility_outlined, size: 18),
                label: const Text('Preview'),
                style: OutlinedButton.styleFrom(
                    foregroundColor: kTextDark,
                    side: const BorderSide(color: kBorder),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14)),
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                onPressed: _share,
                icon: const Icon(Icons.share_outlined, size: 18),
                label: const Text('Share'),
                style: OutlinedButton.styleFrom(
                    foregroundColor: kTextDark,
                    side: const BorderSide(color: kBorder),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14)),
              ),
              const SizedBox(width: 10),
              ElevatedButton(
                onPressed: _saving ? null : _save,
                style: ElevatedButton.styleFrom(
                    backgroundColor: kBlue,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 34, vertical: 15)),
                child: _saving
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Text('Save', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _summary(CourseEstimate e) {
    Widget row(String k, String v, {bool bold = false, Color? color}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(children: [
        Expanded(child: Text(k, style: TextStyle(fontSize: 13, color: color ?? kTextSub, fontWeight: bold ? FontWeight.w700 : FontWeight.w500))),
        Text(v, style: TextStyle(fontSize: 13, color: color ?? kTextDark, fontWeight: bold ? FontWeight.w800 : FontWeight.w600)),
      ]),
    );
    final n = e.installmentCount;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF7FAFF),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFD6E4FB)),
      ),
      child: Column(children: [
        row('Course Fee', '₹${_money.format(e.courseFee)}'),
        if (e.discountPercent > 0) row('Discount (${_num(e.discountPercent)}%)', '- ₹${_money.format(e.discountAmount)}', color: kRed),
        if (e.gstPercent > 0) row('GST (${_num(e.gstPercent)}%)', '₹${_money.format(e.gstAmount)}'),
        const Divider(height: 14),
        row('Total', '₹${_money.format(e.total)}', bold: true, color: kBlue),
        if (e.advancePaid > 0) row('Advance Paid', '₹${_money.format(e.advancePaid)}', color: kGreen),
        row('Balance', '₹${_money.format(e.balance)}', bold: true),
        if (n > 1) ...[
          const Divider(height: 14),
          row('$n Installments', '₹${_money.format(e.balance / n)} each'),
        ],
      ]),
    );
  }
}