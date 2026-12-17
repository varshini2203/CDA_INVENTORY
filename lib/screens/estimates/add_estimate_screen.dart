// lib/screens/estimates/add_estimate_screen.dart
//
// "Add Estimate / Quotation" — Vyapar desktop style, same look as Add Sale:
//
//   tab strip (Estimate #1 ×  ⊕ ............ Print ⓧ)
//   Estimate/ Quotation
//   Search by Name/Phone * · Phone No.        Ref No. / Date / Valid Till /
//   + Billing Address / GSTIN                 State of supply / Firm
//   ITEM | SERIAL NO. | DESCRIPTION | QTY | UNIT | PRICE/UNIT (Without/With Tax)
//        | DISCOUNT % · AMOUNT | TAX % · AMOUNT | AMOUNT
//   ADD ROW ............................ TOTAL
//   Terms & Conditions · ADD DESCRIPTION · ADD BANK DETAILS
//   Shipping · Round Off · Total
//   Share ▾ | Save
//
// Items are picked from New Products (stock shown for information only —
// an estimate does not change stock). Saved through EstimateService.

import 'package:flutter/material.dart';
import 'package:cda_inventory/widgets/common/email_id_field.dart';
import 'package:printing/printing.dart';

import 'package:cda_inventory/models/customer_details.dart';
import 'package:cda_inventory/models/estimate.dart';
import 'package:cda_inventory/models/invoice_line_item.dart';
import 'package:cda_inventory/models/new_product.dart';
import 'package:cda_inventory/services/current_user_service.dart';
import 'package:cda_inventory/services/estimate_pdf_service.dart';
import 'package:cda_inventory/services/estimate_service.dart';
import 'package:cda_inventory/services/new_product_service.dart';
import 'package:cda_inventory/widgets/reports/branch_filter_bar.dart';

class AddEstimateScreen extends StatefulWidget {
  final Estimate? estimateToEdit;
  const AddEstimateScreen({super.key, this.estimateToEdit});

  @override
  State<AddEstimateScreen> createState() => _AddEstimateScreenState();
}

class _ItemRow {
  final String id;
  final TextEditingController itemController = TextEditingController();
  final FocusNode itemFocus = FocusNode();
  final TextEditingController serialController = TextEditingController();
  final TextEditingController descController = TextEditingController();
  final TextEditingController qtyController = TextEditingController();
  final TextEditingController priceController = TextEditingController();
  final TextEditingController discController = TextEditingController();
  final TextEditingController discAmtController = TextEditingController();
  double taxPercent;
  String unit;
  bool priceIncludesTax = false;
  String? newProductId;
  String? linkedName;
  int stock = 0;
  bool manual = false; // typed by hand, not picked from New Products

  _ItemRow({required this.id, this.unit = 'NONE', this.taxPercent = 0});

  double get qty => double.tryParse(qtyController.text.trim()) ?? 0;
  double get enteredPrice => double.tryParse(priceController.text.trim()) ?? 0;
  double get netUnitPrice => priceIncludesTax ? enteredPrice / (1 + taxPercent / 100) : enteredPrice;
  double get discPercent => double.tryParse(discController.text.trim()) ?? 0;
  double get gross => qty * netUnitPrice;
  double get discAmount => gross * (discPercent / 100);
  double get taxable => gross - discAmount;
  double get taxAmount => taxable * (taxPercent / 100);
  double get amount => taxable + taxAmount;

  bool get isEmpty => itemController.text.trim().isEmpty && qty == 0 && enteredPrice == 0;

  InvoiceLineItem toLineItem() => InvoiceLineItem(
    id: id,
    description: itemController.text.trim(),
    hsnCode: serialController.text.trim().isEmpty ? null : serialController.text.trim(),
    skuCode: descController.text.trim().isEmpty ? null : descController.text.trim(),
    quantity: qty.round(),
    unit: unit,
    unitPrice: double.parse(netUnitPrice.toStringAsFixed(4)),
    discountPercent: discPercent,
    taxPercent: taxPercent,
    newProductId: newProductId,
  );

  void dispose() {
    itemController.dispose();
    itemFocus.dispose();
    serialController.dispose();
    descController.dispose();
    qtyController.dispose();
    priceController.dispose();
    discController.dispose();
    discAmtController.dispose();
  }
}

class _AddEstimateScreenState extends State<AddEstimateScreen> {
  final EstimateService _service = EstimateService();

  final _partyController = TextEditingController();
  final _partyFocus = FocusNode();
  final _refNoController = TextEditingController();
  final _phoneController = TextEditingController();
  final _emailController = TextEditingController();
  final _gstinController = TextEditingController();
  final _billingAddressController = TextEditingController();
  final _shippingAddressController = TextEditingController();
  final _shippingController = TextEditingController(text: '0');
  final _termsNotesController = TextEditingController(text: 'Thanks for doing business with us!');
  final _descriptionController = TextEditingController();
  final _bankDetailsController = TextEditingController();

  DateTime _estimateDate = DateTime.now();
  DateTime? _validTill;
  List<CustomerDetails> _customerSuggestions = [];
  List<NewProduct> _products = [];

  bool _priceWithTax = false;
  String _selectedBranch = kBranch1;
  String _stateOfSupply = 'Tamil Nadu';
  bool _roundOffEnabled = true;
  bool _showDescriptionField = false;
  bool _showBankField = false;
  bool _showBillingDetails = false;
  bool _refAutoGenerating = false;

  final List<_ItemRow> _rows = [];
  int _rowSeq = 0;
  bool _isSaving = false;

  bool get _isEditMode => widget.estimateToEdit != null;

  static const List<String> _units = ['NONE', 'PCS', 'BOX', 'KG', 'GM', 'LITRE', 'ML', 'DOZEN', 'PACK', 'METER', 'SET'];
  static const Map<String, String> _npUnit = {
    'Pcs': 'PCS', 'Set': 'SET', 'Box': 'BOX', 'Kg': 'KG', 'Gram': 'GM', 'Meter': 'METER', 'Litre': 'LITRE',
  };
  static const List<double> _taxRates = [0, 5, 12, 18, 28];
  static const List<String> _indianStates = [
    'Andhra Pradesh', 'Arunachal Pradesh', 'Assam', 'Bihar', 'Chhattisgarh', 'Goa', 'Gujarat', 'Haryana',
    'Himachal Pradesh', 'Jharkhand', 'Karnataka', 'Kerala', 'Madhya Pradesh', 'Maharashtra', 'Manipur',
    'Meghalaya', 'Mizoram', 'Nagaland', 'Odisha', 'Punjab', 'Rajasthan', 'Sikkim', 'Tamil Nadu', 'Telangana',
    'Tripura', 'Uttar Pradesh', 'Uttarakhand', 'West Bengal', 'Delhi', 'Jammu and Kashmir', 'Ladakh',
    'Puducherry', 'Chandigarh', 'Andaman and Nicobar Islands',
  ];

  static const Color kBg = Color(0xFFF4F6F9);
  static const Color kTabBar = Color(0xFFECEEF1);
  static const Color kRed = Color(0xFFE94D5F);
  static const Color kBlue = Color(0xFF2F6FE4);
  static const Color kGreen = Color(0xFF00B894);
  static const Color kBorder = Color(0xFFE3E7EE);
  static const Color kHeaderBg = Color(0xFFF7F9FC);
  static const Color kTextDark = Color(0xFF1F2937);
  static const Color kTextSub = Color(0xFF6B7280);
  static const Color kTextMute = Color(0xFF9CA3AF);

  // ═══════════════════════════════════════════════════════════════════════
  @override
  void initState() {
    super.initState();
    final e = widget.estimateToEdit;
    if (e != null) {
      _refNoController.text = e.referenceNo;
      _partyController.text = e.partyName.isNotEmpty ? e.partyName : (e.customer?.name ?? '');
      _phoneController.text = e.customer?.phone ?? e.partyPhone ?? '';
      _emailController.text = e.customer?.email ?? '';
      _gstinController.text = e.customer?.gstin ?? '';
      _billingAddressController.text = e.customer?.billingAddress ?? '';
      _shippingAddressController.text = e.customer?.shippingAddress ?? '';
      _showBillingDetails = _billingAddressController.text.isNotEmpty || _gstinController.text.isNotEmpty;
      _stateOfSupply = e.customer?.placeOfSupply ?? 'Tamil Nadu';
      if (!_indianStates.contains(_stateOfSupply)) _stateOfSupply = 'Tamil Nadu';
      _selectedBranch = normalizeBranch(e.branch) ?? kBranch1;
      _termsNotesController.text = e.termsNotes ?? _termsNotesController.text;
      _descriptionController.text = e.notes ?? '';
      _bankDetailsController.text = e.bankDetails ?? '';
      _showDescriptionField = (e.notes ?? '').isNotEmpty;
      _showBankField = (e.bankDetails ?? '').isNotEmpty;
      _shippingController.text = e.shipping.toStringAsFixed(0);
      _roundOffEnabled = e.roundOffEnabled;
      _estimateDate = e.estimateDateTime ?? DateTime.now();
      _validTill = e.validTillDate;
      for (final li in e.lineItems) {
        final row = _ItemRow(
          id: li.id,
          unit: _units.contains(li.unit) ? li.unit : 'NONE',
          taxPercent: _taxRates.contains(li.taxPercent) ? li.taxPercent : 0,
        )
          ..newProductId = li.newProductId
          ..linkedName = li.newProductId != null ? li.description : null;
        row.itemController.text = li.description;
        row.serialController.text = li.hsnCode ?? '';
        row.descController.text = li.skuCode ?? '';
        row.qtyController.text = li.quantity.toString();
        row.priceController.text = _num(li.unitPrice);
        row.discController.text = li.discountPercent == 0 ? '' : _num(li.discountPercent);
        _rows.add(row);
      }
      _rowSeq = _rows.length + 1;
    } else {
      _refAutoGenerating = true;
    }
    while (_rows.length < 2) {
      _rows.add(_ItemRow(id: 'row_${_rowSeq++}_${DateTime.now().microsecondsSinceEpoch}'));
    }
    for (final r in _rows) {
      _syncDiscAmt(r);
    }
    _load();
  }

  static String _num(double v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  Future<void> _load() async {
    try {
      final customers = await _service.fetchCustomerSuggestions();
      final products = await NewProductService.getNewProducts(forceRefresh: true);
      products.sort((a, b) => a.productName.toLowerCase().compareTo(b.productName.toLowerCase()));
      final byId = {for (final p in products) p.productId: p};
      final byName = {for (final p in products) p.productName.trim().toLowerCase(): p};
      for (final r in _rows) {
        if (r.manual) continue;
        final p = (r.newProductId != null ? byId[r.newProductId] : null) ??
            (r.itemController.text.trim().isEmpty ? null : byName[r.itemController.text.trim().toLowerCase()]);
        if (p != null) {
          r.newProductId = p.productId;
          r.linkedName = p.productName;
          r.stock = p.quantity;
        }
      }
      if (!_isEditMode) {
        try {
          final n = await _service.suggestNextReferenceNumber();
          if (mounted && _refNoController.text.trim().isEmpty) _refNoController.text = n;
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _customerSuggestions = customers;
        _products = products;
        _refAutoGenerating = false;
      });
    } catch (_) {
      if (mounted) setState(() => _refAutoGenerating = false);
    }
  }

  @override
  void dispose() {
    for (final c in [
      _partyController, _refNoController, _phoneController, _emailController, _gstinController,
      _billingAddressController, _shippingAddressController, _shippingController, _termsNotesController,
      _descriptionController, _bankDetailsController,
    ]) {
      c.dispose();
    }
    _partyFocus.dispose();
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  // ── totals ──────────────────────────────────────────────────────────────
  List<_ItemRow> get _validRows => _rows.where((r) => !r.isEmpty).toList();
  double get _totalQty => _validRows.fold(0.0, (s, r) => s + r.qty);
  double get _totalDisc => _validRows.fold(0.0, (s, r) => s + r.discAmount);
  double get _totalTax => _validRows.fold(0.0, (s, r) => s + r.taxAmount);
  double get _itemsAmount => _validRows.fold(0.0, (s, r) => s + r.amount);
  double get _shipping => double.tryParse(_shippingController.text.trim()) ?? 0;
  double get _preRound => _itemsAmount + _shipping;
  double get _roundOff => _roundOffEnabled ? (_preRound.roundToDouble() - _preRound) : 0.0;
  double get _grandTotal => _preRound + _roundOff;

  void _recalc() => setState(() {});
  void _syncDiscAmt(_ItemRow r) => r.discAmtController.text = r.discAmount == 0 ? '' : r.discAmount.toStringAsFixed(2);

  void _addRow() => setState(() => _rows.add(
      _ItemRow(id: 'row_${_rowSeq++}_${DateTime.now().microsecondsSinceEpoch}')..priceIncludesTax = _priceWithTax));

  void _removeRow(_ItemRow row) {
    setState(() {
      if (_rows.length <= 1) {
        for (final c in [row.itemController, row.qtyController, row.priceController, row.discController,
          row.discAmtController, row.serialController, row.descController]) {
          c.clear();
        }
        row.newProductId = null;
        row.linkedName = null;
        return;
      }
      _rows.remove(row);
      row.dispose();
    });
  }

  void _setPriceWithTax(bool v) => setState(() {
    _priceWithTax = v;
    for (final r in _rows) {
      r.priceIncludesTax = v;
      _syncDiscAmt(r);
    }
  });

  String _fmt(DateTime d) => '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';
  String _fmtSlash(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  // ── build + save ────────────────────────────────────────────────────────
  Estimate _build() {
    String? t(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
    final name = _partyController.text.trim();
    return Estimate(
      id: widget.estimateToEdit?.id,
      referenceNo: _refNoController.text.trim(),
      partyName: name,
      partyPhone: t(_phoneController),
      customer: CustomerDetails(
        name: name,
        phone: t(_phoneController),
        email: t(_emailController),
        gstin: t(_gstinController)?.toUpperCase(),
        billingAddress: t(_billingAddressController),
        shippingAddress: t(_shippingAddressController),
        placeOfSupply: _stateOfSupply,
      ),
      lineItems: _validRows.map((r) => r.toLineItem()).toList(),
      estimateDate: _fmt(_estimateDate),
      validTill: _validTill == null ? null : _fmt(_validTill!),
      gstEnabled: false,
      shipping: _shipping,
      roundOffEnabled: _roundOffEnabled,
      status: widget.estimateToEdit?.status ?? 'Open',
      convertedInvoiceId: widget.estimateToEdit?.convertedInvoiceId,
      convertedInvoiceNo: widget.estimateToEdit?.convertedInvoiceNo,
      notes: t(_descriptionController),
      termsNotes: t(_termsNotesController),
      bankDetails: t(_bankDetailsController),
      branch: _selectedBranch,
      addedBy: widget.estimateToEdit?.addedBy ?? CurrentUserService.nameSync,
      addedAt: widget.estimateToEdit?.addedAt ?? DateTime.now(),
    );
  }

  bool _checkRows() {
    if (_partyController.text.trim().isEmpty) {
      _snack('Party name is required', error: true);
      _partyFocus.requestFocus();
      return false;
    }
    final emailErr = EmailIdField.problem(_emailController.text);
    if (emailErr != null) {
      _snack(emailErr, error: true);
      return false;
    }
    if (_validRows.isEmpty) {
      _snack('Add at least one item', error: true);
      return false;
    }
    for (final r in _validRows) {
      if (r.itemController.text.trim().isEmpty) {
        _snack('Item name missing in a row', error: true);
        return false;
      }
      if (r.qty <= 0) {
        _snack('"${r.itemController.text.trim()}" – enter qty', error: true);
        return false;
      }
    }
    return true;
  }

  Future<void> _save() async {
    if (!_checkRows()) return;
    final ref = _refNoController.text.trim();
    if (ref.isEmpty) {
      _snack('Reference number is required', error: true);
      return;
    }
    setState(() => _isSaving = true);
    try {
      if (!_isEditMode || ref != widget.estimateToEdit!.referenceNo) {
        if (await _service.referenceNoExists(ref, excludeId: widget.estimateToEdit?.id)) {
          if (mounted) {
            setState(() => _isSaving = false);
            _snack('Reference number "$ref" already exists', error: true);
          }
          return;
        }
      }
      final est = _build();
      if (_isEditMode) {
        await _service.updateEstimate(est);
      } else {
        await _service.createEstimate(est);
      }
      if (!mounted) return;
      _snack(_isEditMode ? 'Estimate updated' : 'Estimate saved');
      await Future.delayed(const Duration(milliseconds: 500));
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) _snack('Failed to save: $e', error: true);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _print() async {
    if (!_checkRows()) return;
    final est = _build();
    try {
      await Printing.layoutPdf(
        name: 'Estimate_${est.referenceNo}.pdf',
        onLayout: (_) => EstimatePdfService.generate(est),
      );
    } catch (e) {
      _snack('Could not create PDF: $e', error: true);
    }
  }

  Future<void> _sharePdf() async {
    if (!_checkRows()) return;
    final est = _build();
    try {
      final bytes = await EstimatePdfService.generate(est);
      await Printing.sharePdf(bytes: bytes, filename: 'Estimate_${est.referenceNo}.pdf');
    } catch (e) {
      _snack('Could not share PDF: $e', error: true);
    }
  }

  void _snack(String m, {bool error = false}) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(m),
    backgroundColor: error ? kRed : kGreen,
    behavior: SnackBarBehavior.floating,
    margin: const EdgeInsets.all(12),
  ));

  // ═══════════════════════════════════════════════════════════════════════
  // UI
  // ═══════════════════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      body: SafeArea(
        child: Theme(
          data: Theme.of(context).copyWith(
            brightness: Brightness.light,
            colorScheme: Theme.of(context).colorScheme.copyWith(
                brightness: Brightness.light, primary: kBlue, onSurface: kTextDark, surface: Colors.white),
            textTheme: Theme.of(context).textTheme.apply(bodyColor: kTextDark, displayColor: kTextDark),
            canvasColor: Colors.white,
          ),
          child: Column(children: [
            _tabStrip(),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                child: Container(
                  color: Colors.white,
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 20),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Estimate/ Quotation',
                        style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: kTextDark)),
                    const SizedBox(height: 18),
                    _partyAndMeta(),
                    const SizedBox(height: 22),
                    _itemTable(),
                    _addRowAndTotal(),
                    const SizedBox(height: 22),
                    _bottom(),
                  ]),
                ),
              ),
            ),
            _footer(),
          ]),
        ),
      ),
    );
  }

  Widget _tabStrip() => Container(
    height: 46,
    color: kTabBar,
    child: Row(children: [
      IconButton(
        icon: const Icon(Icons.arrow_back_rounded, size: 19, color: kTextSub),
        onPressed: () => Navigator.pop(context),
      ),
      Container(
        margin: const EdgeInsets.only(top: 7),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: const BoxDecoration(color: Colors.white, borderRadius: BorderRadius.vertical(top: Radius.circular(8))),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(_isEditMode ? 'Edit Estimate' : 'Estimate #1',
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: kTextDark)),
          const SizedBox(width: 10),
          InkWell(onTap: () => Navigator.pop(context), child: const Icon(Icons.close_rounded, size: 15, color: kTextMute)),
        ]),
      ),
      if (!_isEditMode)
        Padding(
          padding: const EdgeInsets.only(left: 6, top: 6),
          child: InkWell(
            onTap: () => Navigator.pushReplacement(
              context,
              MaterialPageRoute(settings: const RouteSettings(name: 'Add Estimate'), builder: (_) => const AddEstimateScreen()),
            ),
            child: const Icon(Icons.add_circle, size: 20, color: kBlue),
          ),
        ),
      const Spacer(),
      IconButton(tooltip: 'Print', icon: const Icon(Icons.print_outlined, size: 18, color: kTextSub), onPressed: _print),
      IconButton(
        tooltip: 'Close',
        icon: Container(
          padding: const EdgeInsets.all(2),
          decoration: const BoxDecoration(color: kTextMute, shape: BoxShape.circle),
          child: const Icon(Icons.close_rounded, size: 12, color: Colors.white),
        ),
        onPressed: () => Navigator.pop(context),
      ),
      const SizedBox(width: 6),
    ]),
  );

  InputDecoration _dec({String? hint, String? label, EdgeInsets? padding, Widget? suffix}) => InputDecoration(
    hintText: hint,
    labelText: label,
    labelStyle: const TextStyle(color: kTextSub, fontSize: 12.5),
    hintStyle: const TextStyle(color: kTextMute, fontSize: 13),
    isDense: true,
    suffixIcon: suffix,
    contentPadding: padding ?? const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: kBorder)),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: kBorder)),
    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: kBlue)),
    filled: true,
    fillColor: Colors.white,
  );

  static const EdgeInsets _metaPad = EdgeInsets.symmetric(horizontal: 10, vertical: 8);

  Widget _partyAndMeta() {
    return LayoutBuilder(builder: (context, c) {
      final narrow = c.maxWidth < 760;
      final party = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 2, child: _partyField()),
          const SizedBox(width: 10),
          Expanded(
            child: TextFormField(
              controller: _phoneController,
              keyboardType: TextInputType.phone,
              style: const TextStyle(color: kTextDark, fontSize: 13),
              decoration: _dec(hint: 'Phone No.'),
            ),
          ),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(flex: 2, child: EmailIdField(controller: _emailController, decoration: _dec(hint: 'Email ID'))),
          const SizedBox(width: 10),
          const Expanded(child: SizedBox()),
        ]),
        const SizedBox(height: 8),
        InkWell(
          onTap: () => setState(() => _showBillingDetails = !_showBillingDetails),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(_showBillingDetails ? Icons.remove_rounded : Icons.add_rounded, size: 15, color: kBlue),
              const SizedBox(width: 4),
              const Text('Billing Address / GSTIN', style: TextStyle(fontSize: 12, color: kBlue, fontWeight: FontWeight.w700)),
            ]),
          ),
        ),
        if (_showBillingDetails) ...[
          const SizedBox(height: 8),
          TextFormField(
            controller: _billingAddressController,
            maxLines: 2,
            style: const TextStyle(color: kTextDark, fontSize: 13),
            decoration: _dec(label: 'Billing Address'),
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: _gstinController,
            textCapitalization: TextCapitalization.characters,
            style: const TextStyle(color: kTextDark, fontSize: 13),
            decoration: _dec(label: 'GSTIN'),
          ),
        ],
      ]);
      Widget metaRow(String label, Widget field) => narrow
          ? Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(children: [
          SizedBox(width: 120, child: Text(label, style: const TextStyle(fontSize: 12.5, color: kTextSub))),
          Expanded(child: field),
        ]),
      )
          : Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          Text(label, style: const TextStyle(fontSize: 12.5, color: kTextSub)),
          const SizedBox(width: 14),
          ConstrainedBox(constraints: const BoxConstraints(minWidth: 160, maxWidth: 200), child: field),
        ]),
      );
      Widget dateBox(String text, VoidCallback onTap, {VoidCallback? onClear}) => InkWell(
        onTap: onTap,
        child: InputDecorator(
          decoration: _dec(padding: _metaPad),
          child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            Text(text, style: const TextStyle(fontSize: 13, color: kTextDark)),
            const SizedBox(width: 6),
            if (onClear != null)
              InkWell(onTap: onClear, child: const Icon(Icons.close_rounded, size: 14, color: kTextMute))
            else
              const Icon(Icons.calendar_today_rounded, size: 14, color: kBlue),
          ]),
        ),
      );
      final meta = Column(
        crossAxisAlignment: narrow ? CrossAxisAlignment.stretch : CrossAxisAlignment.end,
        children: [
          metaRow(
            'Ref No.',
            TextFormField(
              controller: _refNoController,
              textAlign: TextAlign.right,
              style: const TextStyle(color: kTextDark, fontSize: 13),
              decoration: _dec(hint: _refAutoGenerating ? 'Generating…' : 'EST-001', padding: _metaPad),
            ),
          ),
          metaRow('Date', dateBox(_fmtSlash(_estimateDate), () async {
            final d = await showDatePicker(
                context: context, initialDate: _estimateDate, firstDate: DateTime(2020), lastDate: DateTime(2100));
            if (d != null) setState(() => _estimateDate = d);
          })),
          metaRow(
            'Valid Till',
            dateBox(_validTill == null ? 'Select' : _fmtSlash(_validTill!), () async {
              final d = await showDatePicker(
                context: context,
                initialDate: _validTill ?? _estimateDate.add(const Duration(days: 15)),
                firstDate: DateTime(2020),
                lastDate: DateTime(2100),
              );
              if (d != null) setState(() => _validTill = d);
            }, onClear: _validTill == null ? null : () => setState(() => _validTill = null)),
          ),
          metaRow(
            'State of supply',
            DropdownButtonFormField<String>(
              initialValue: _stateOfSupply,
              isExpanded: true,
              dropdownColor: Colors.white,
              style: const TextStyle(fontSize: 12.5, color: kTextDark),
              decoration: _dec(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4)),
              items: _indianStates
                  .map((s) => DropdownMenuItem(value: s, child: Text(s, overflow: TextOverflow.ellipsis)))
                  .toList(),
              onChanged: (v) => setState(() => _stateOfSupply = v ?? _stateOfSupply),
            ),
          ),
          metaRow(
            'Firm / Branch',
            DropdownButtonFormField<String>(
              initialValue: _selectedBranch,
              isExpanded: true,
              dropdownColor: Colors.white,
              style: const TextStyle(fontSize: 12.5, color: kTextDark),
              decoration: _dec(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4)),
              items: const [kBranch1, kBranch2]
                  .map((b) => DropdownMenuItem(value: b, child: Text(branchDisplayName(b))))
                  .toList(),
              onChanged: (v) => setState(() => _selectedBranch = v ?? _selectedBranch),
            ),
          ),
        ],
      );
      if (narrow) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [party, const SizedBox(height: 16), meta]);
      }
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(flex: 3, child: party),
        const SizedBox(width: 28),
        Expanded(flex: 3, child: meta),
      ]);
    });
  }

  Widget _partyField() => LayoutBuilder(builder: (context, c) {
    return RawAutocomplete<CustomerDetails>(
      textEditingController: _partyController,
      focusNode: _partyFocus,
      displayStringForOption: (x) => x.name,
      optionsBuilder: (v) {
        final q = v.text.trim().toLowerCase();
        if (q.isEmpty) return _customerSuggestions.take(15);
        return _customerSuggestions.where((x) => x.name.toLowerCase().contains(q) || (x.phone ?? '').contains(q));
      },
      onSelected: (x) => setState(() {
        _phoneController.text = x.phone ?? '';
        _emailController.text = x.email ?? '';
        _gstinController.text = x.gstin ?? '';
        _billingAddressController.text = x.billingAddress ?? '';
        _shippingAddressController.text = x.shippingAddress ?? '';
        if (_indianStates.contains(x.placeOfSupply)) _stateOfSupply = x.placeOfSupply;
      }),
      fieldViewBuilder: (context, controller, focusNode, _) => TextFormField(
        controller: controller,
        focusNode: focusNode,
        textCapitalization: TextCapitalization.words,
        onChanged: (_) => setState(() {}),
        style: const TextStyle(color: kTextDark, fontSize: 13),
        decoration: _dec(
          hint: 'Search by Name/Phone *',
          suffix: const Icon(Icons.keyboard_arrow_down_rounded, color: kTextMute, size: 20),
        ),
      ),
      optionsViewBuilder: (context, onSelected, options) => Align(
        alignment: Alignment.topLeft,
        child: Material(
          elevation: 4,
          color: Colors.white,
          borderRadius: BorderRadius.circular(6),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: 240, maxWidth: c.maxWidth),
            child: ListView.builder(
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              itemCount: options.length,
              itemBuilder: (_, i) {
                final o = options.elementAt(i);
                return InkWell(
                  onTap: () => onSelected(o),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                    child: Row(children: [
                      const Icon(Icons.person_outline_rounded, size: 17, color: kTextMute),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(o.name,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: kTextDark)),
                      ),
                      if ((o.phone ?? '').isNotEmpty) Text(o.phone!, style: const TextStyle(fontSize: 11.5, color: kTextMute)),
                    ]),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  });

  // ── item table ──────────────────────────────────────────────────────────
  static const double cIcon = 34, cItem = 230, cSerial = 100, cDesc = 130, cQty = 64, cUnit = 86;
  static const double cPrice = 120, cDiscPct = 60, cDiscAmt = 86, cTaxPct = 92, cTaxAmt = 84, cAmount = 104, cDelete = 34;
  double _itemW = cItem;
  double get _tableW =>
      cIcon + cItem + cSerial + cDesc + cQty + cUnit + cPrice + cDiscPct + cDiscAmt + cTaxPct + cTaxAmt + cAmount + cDelete + 20;

  Widget _th(double w, String t, {TextAlign align = TextAlign.left}) => SizedBox(
    width: w,
    child: Text(t, textAlign: align, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: kTextSub)),
  );

  Widget _cell(double w, Widget child, {bool first = false}) => Container(
    width: w,
    height: 46,
    alignment: Alignment.centerLeft,
    padding: const EdgeInsets.symmetric(horizontal: 6),
    decoration: first ? null : const BoxDecoration(border: Border(left: BorderSide(color: kBorder))),
    child: child,
  );

  Widget _field(TextEditingController c,
      {String hint = '', bool numeric = false, TextAlign align = TextAlign.left, ValueChanged<String>? onChanged}) =>
      TextFormField(
        controller: c,
        textAlign: align,
        keyboardType: numeric ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
        onChanged: onChanged ?? (_) => _recalc(),
        style: const TextStyle(fontSize: 12.5, color: kTextDark),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: const TextStyle(color: kTextMute, fontSize: 12.5),
          isDense: true,
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(vertical: 6),
        ),
      );

  Widget _unitDrop(_ItemRow r) => DropdownButtonHideUnderline(
    child: DropdownButton<String>(
      value: r.unit,
      isDense: true,
      isExpanded: true,
      dropdownColor: Colors.white,
      style: const TextStyle(fontSize: 12.5, color: kTextDark),
      items: _units.map((u) => DropdownMenuItem(value: u, child: Text(u))).toList(),
      onChanged: (v) => setState(() => r.unit = v ?? 'NONE'),
    ),
  );

  Widget _taxDrop(_ItemRow r) => DropdownButtonHideUnderline(
    child: DropdownButton<double>(
      value: r.taxPercent,
      isDense: true,
      isExpanded: true,
      dropdownColor: Colors.white,
      style: const TextStyle(fontSize: 12.5, color: kTextDark),
      items: _taxRates
          .map((t) => DropdownMenuItem(
          value: t,
          child: Text(t == 0 ? 'Select' : 'GST@${t.toStringAsFixed(0)}%',
              style: TextStyle(color: t == 0 ? kTextMute : kTextDark))))
          .toList(),
      onChanged: (v) => setState(() {
        r.taxPercent = v ?? 0;
        _syncDiscAmt(r);
      }),
    ),
  );

  /// Keeps whatever was typed as a manual item (not from New Products)
  /// and closes the suggestion list.
  void _useManualItem(_ItemRow r) {
    if (r.itemController.text.trim().isEmpty) return;
    setState(() {
      r.manual = true;
      r.newProductId = null;
      r.linkedName = null;
      r.stock = 0;
      if (r.qtyController.text.trim().isEmpty) r.qtyController.text = '1';
    });
    r.itemFocus.unfocus();
  }

  Widget _itemSearch(_ItemRow r) => RawAutocomplete<NewProduct>(
    textEditingController: r.itemController,
    focusNode: r.itemFocus,
    displayStringForOption: (p) => p.productName,
    optionsBuilder: (v) {
      final q = v.text.trim().toLowerCase();
      if (q.isEmpty) return const Iterable<NewProduct>.empty();
      return _products.where((p) => p.productName.toLowerCase().contains(q) || p.productCode.toLowerCase().contains(q)).take(25);
    },
    onSelected: (p) => setState(() {
      r.manual = false;
      r.newProductId = p.productId;
      r.linkedName = p.productName;
      r.stock = p.quantity;
      r.taxPercent = _taxRates.contains(p.gstRate) ? p.gstRate : 0;
      final price = _priceWithTax ? p.salePriceWithGst : p.salePrice;
      r.priceController.text = price == 0 ? '' : _num(price);
      final u = _npUnit[p.unit];
      if (u != null) r.unit = u;
      if (p.itemHsn.isNotEmpty && r.serialController.text.trim().isEmpty) r.serialController.text = p.itemHsn;
      if (r.qtyController.text.trim().isEmpty) r.qtyController.text = '1';
      _syncDiscAmt(r);
    }),
    fieldViewBuilder: (context, controller, focusNode, _) => TextFormField(
      controller: controller,
      focusNode: focusNode,
      style: const TextStyle(fontSize: 12.5, color: kTextDark),
      onChanged: (v) => setState(() {
        if (r.newProductId != null && v.trim() != (r.linkedName ?? '').trim()) {
          r.newProductId = null;
          r.linkedName = null;
        }
        if (v.trim().isEmpty) r.manual = false;
      }),
      // Enter = keep the typed text as a new (manual) item
      onFieldSubmitted: (_) => _useManualItem(r),
      decoration: InputDecoration(
        hintText: 'Search or type new item',
        hintStyle: const TextStyle(color: kTextMute, fontSize: 12.5),
        isDense: true,
        border: InputBorder.none,
        contentPadding: const EdgeInsets.symmetric(vertical: 6),
        suffixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
        suffixIcon: r.newProductId != null
            ? Text('Stock ${r.stock}',
            style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: r.stock > 0 ? kGreen : kRed))
            : (r.itemController.text.trim().isNotEmpty
            ? Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(color: const Color(0xFFFFF4E5), borderRadius: BorderRadius.circular(4)),
          child: const Text('New item',
              style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: Color(0xFFE67E22))),
        )
            : null),
      ),
    ),
    optionsViewBuilder: (context, onSelected, options) => Align(
      alignment: Alignment.topLeft,
      child: Material(
        elevation: 4,
        color: Colors.white,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          width: 330,
          constraints: const BoxConstraints(maxHeight: 280),
          decoration: BoxDecoration(border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(6)),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            InkWell(
              onTap: () => _useManualItem(r),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: kBorder))),
                child: Row(children: [
                  const Icon(Icons.add_circle_outline_rounded, size: 16, color: kBlue),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('Add "${r.itemController.text.trim()}" as new item',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: kBlue)),
                  ),
                ]),
              ),
            ),
            Container(
              color: kHeaderBg,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              child: const Row(children: [
                Expanded(child: Text('ITEM', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: kTextMute))),
                SizedBox(width: 70, child: Text('SALE PRICE', textAlign: TextAlign.right, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: kTextMute))),
                SizedBox(width: 60, child: Text('STOCK', textAlign: TextAlign.right, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: kTextMute))),
              ]),
            ),
            Flexible(
              child: ListView.builder(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                itemCount: options.length,
                itemBuilder: (_, i) {
                  final o = options.elementAt(i);
                  return InkWell(
                    onTap: () => onSelected(o),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      child: Row(children: [
                        Expanded(
                          child: Text(o.productName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: kTextDark)),
                        ),
                        SizedBox(
                          width: 70,
                          child: Text('₹${o.salePrice.toStringAsFixed(0)}',
                              textAlign: TextAlign.right, style: const TextStyle(fontSize: 12, color: kTextSub)),
                        ),
                        SizedBox(
                          width: 60,
                          child: Text('${o.quantity}',
                              textAlign: TextAlign.right,
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: o.quantity > 0 ? kGreen : kRed)),
                        ),
                      ]),
                    ),
                  );
                },
              ),
            ),
          ]),
        ),
      ),
    ),
  );

  Widget _itemTable() => LayoutBuilder(builder: (context, c) {
    if (c.maxWidth < 760) return _itemCards();
    final width = c.maxWidth > _tableW ? c.maxWidth : _tableW;
    _itemW = cItem + (width - _tableW);
    return Container(
      decoration: BoxDecoration(border: Border.all(color: kBorder), borderRadius: const BorderRadius.vertical(top: Radius.circular(4))),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: width,
          child: Column(children: [
            Container(
              color: kHeaderBg,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(children: [
                const SizedBox(width: cIcon, child: Icon(Icons.qr_code_scanner_rounded, size: 16, color: kGreen)),
                _th(_itemW, 'ITEM'),
                _th(cSerial, 'SERIAL NO.'),
                _th(cDesc, 'DESCRIPTION'),
                _th(cQty, 'QTY'),
                _th(cUnit, 'UNIT'),
                SizedBox(
                  width: cPrice,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('PRICE/UNIT', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: kTextSub)),
                    SizedBox(
                      height: 20,
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<bool>(
                          value: _priceWithTax,
                          isDense: true,
                          iconSize: 16,
                          dropdownColor: Colors.white,
                          style: const TextStyle(fontSize: 10.5, color: kTextSub),
                          items: const [
                            DropdownMenuItem(value: false, child: Text('Without Tax')),
                            DropdownMenuItem(value: true, child: Text('With Tax')),
                          ],
                          onChanged: (v) => _setPriceWithTax(v ?? false),
                        ),
                      ),
                    ),
                  ]),
                ),
                SizedBox(
                  width: cDiscPct + cDiscAmt,
                  child: Column(children: [
                    const Text('DISCOUNT', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: kTextSub)),
                    const SizedBox(height: 3),
                    Row(children: [_th(cDiscPct, '%', align: TextAlign.center), _th(cDiscAmt, 'AMOUNT', align: TextAlign.center)]),
                  ]),
                ),
                SizedBox(
                  width: cTaxPct + cTaxAmt,
                  child: Column(children: [
                    const Text('TAX', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: kTextSub)),
                    const SizedBox(height: 3),
                    Row(children: [_th(cTaxPct, '%', align: TextAlign.center), _th(cTaxAmt, 'AMOUNT', align: TextAlign.center)]),
                  ]),
                ),
                _th(cAmount, 'AMOUNT', align: TextAlign.right),
                SizedBox(
                  width: cDelete,
                  child: IconButton(
                    padding: EdgeInsets.zero,
                    icon: const Icon(Icons.add_circle_outline_rounded, size: 18, color: kBlue),
                    onPressed: _addRow,
                  ),
                ),
              ]),
            ),
            for (var i = 0; i < _rows.length; i++) _row(i),
          ]),
        ),
      ),
    );
  });

  Widget _row(int i) {
    final r = _rows[i];
    return Container(
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: kBorder))),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(children: [
        _cell(cIcon, Text('${i + 1}', style: const TextStyle(fontSize: 12, color: kTextMute)), first: true),
        _cell(_itemW, _itemSearch(r)),
        _cell(cSerial, _field(r.serialController)),
        _cell(cDesc, _field(r.descController)),
        _cell(cQty, _field(r.qtyController, numeric: true, onChanged: (_) => setState(() => _syncDiscAmt(r)))),
        _cell(cUnit, _unitDrop(r)),
        _cell(cPrice, _field(r.priceController, numeric: true, hint: '0', onChanged: (_) => setState(() => _syncDiscAmt(r)))),
        _cell(cDiscPct,
            _field(r.discController, numeric: true, hint: '0', align: TextAlign.center, onChanged: (_) => setState(() => _syncDiscAmt(r)))),
        _cell(
          cDiscAmt,
          _field(r.discAmtController, numeric: true, hint: '0', align: TextAlign.right, onChanged: (v) {
            final amt = double.tryParse(v.trim()) ?? 0;
            setState(() => r.discController.text = (r.gross <= 0 || amt <= 0) ? '' : _num(amt / r.gross * 100));
          }),
        ),
        _cell(cTaxPct, _taxDrop(r)),
        _cell(
          cTaxAmt,
          Align(
            alignment: Alignment.centerRight,
            child: Text(r.taxAmount == 0 ? '' : r.taxAmount.toStringAsFixed(2), style: const TextStyle(fontSize: 12.5, color: kTextSub)),
          ),
        ),
        _cell(
          cAmount,
          Align(
            alignment: Alignment.centerRight,
            child: Text(r.amount == 0 ? '' : r.amount.toStringAsFixed(2),
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: kTextDark)),
          ),
        ),
        _cell(
          cDelete,
          IconButton(
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.delete_outline_rounded, size: 17, color: kTextMute),
            onPressed: () => _removeRow(r),
          ),
        ),
      ]),
    );
  }

  Widget _itemCards() => Column(children: [
    Row(children: [
      const Text('Items', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: kTextDark)),
      const Spacer(),
      DropdownButtonHideUnderline(
        child: DropdownButton<bool>(
          value: _priceWithTax,
          isDense: true,
          dropdownColor: Colors.white,
          style: const TextStyle(fontSize: 12, color: kTextDark),
          items: const [
            DropdownMenuItem(value: false, child: Text('Without Tax')),
            DropdownMenuItem(value: true, child: Text('With Tax')),
          ],
          onChanged: (v) => _setPriceWithTax(v ?? false),
        ),
      ),
    ]),
    const SizedBox(height: 8),
    for (var i = 0; i < _rows.length; i++) _card(i),
  ]);

  Widget _card(int i) {
    final r = _rows[i];
    Widget box(String label, Widget child) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(fontSize: 11, color: kTextMute)),
      const SizedBox(height: 3),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        decoration: BoxDecoration(color: kHeaderBg, borderRadius: BorderRadius.circular(6)),
        child: child,
      ),
    ]);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(8)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Text('${i + 1}.', style: const TextStyle(fontWeight: FontWeight.w700, color: kTextSub)),
          const SizedBox(width: 8),
          Expanded(child: box('Item', _itemSearch(r))),
          IconButton(icon: const Icon(Icons.delete_outline_rounded, size: 18, color: kTextMute), onPressed: () => _removeRow(r)),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: box('Qty', _field(r.qtyController, numeric: true, onChanged: (_) => setState(() => _syncDiscAmt(r))))),
          const SizedBox(width: 10),
          Expanded(child: box('Unit', _unitDrop(r))),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
              child: box('Price/unit',
                  _field(r.priceController, numeric: true, hint: '0', onChanged: (_) => setState(() => _syncDiscAmt(r))))),
          const SizedBox(width: 10),
          Expanded(
              child: box('Discount %',
                  _field(r.discController, numeric: true, hint: '0', onChanged: (_) => setState(() => _syncDiscAmt(r))))),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: box('Tax', _taxDrop(r))),
          const SizedBox(width: 10),
          Expanded(child: box('Serial / HSN', _field(r.serialController))),
        ]),
        const Divider(height: 20, color: kBorder),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          const Text('Amount', style: TextStyle(color: kTextSub)),
          Text('₹${r.amount.toStringAsFixed(2)}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: kTextDark)),
        ]),
      ]),
    );
  }

  Widget _addRowAndTotal() {
    final addBtn = OutlinedButton(
      onPressed: _addRow,
      style: OutlinedButton.styleFrom(
        foregroundColor: kBlue,
        side: const BorderSide(color: kBlue),
        visualDensity: VisualDensity.compact,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      ),
      child: const Text('ADD ROW', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
    );
    const bold = TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: kTextDark);
    return LayoutBuilder(builder: (context, c) {
      if (c.maxWidth < 760) {
        return Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(children: [
            addBtn,
            const Spacer(),
            Text('Total: ₹${_itemsAmount.toStringAsFixed(2)}', style: bold),
          ]),
        );
      }
      final width = c.maxWidth > _tableW ? c.maxWidth : _tableW;
      final extra = width - _tableW;
      return Container(
        decoration: const BoxDecoration(
          border: Border(left: BorderSide(color: kBorder), right: BorderSide(color: kBorder), bottom: BorderSide(color: kBorder)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: width - 20,
            child: Row(children: [
              SizedBox(width: cIcon + cItem + extra, child: Align(alignment: Alignment.centerLeft, child: addBtn)),
              const SizedBox(width: cSerial + cDesc, child: Text('TOTAL', textAlign: TextAlign.right, style: bold)),
              SizedBox(width: cQty, child: Padding(padding: const EdgeInsets.only(left: 6), child: Text(_num(_totalQty), style: bold))),
              const SizedBox(width: cUnit + cPrice + cDiscPct),
              SizedBox(width: cDiscAmt, child: Text(_totalDisc.toStringAsFixed(0), textAlign: TextAlign.right, style: bold)),
              const SizedBox(width: cTaxPct),
              SizedBox(width: cTaxAmt, child: Text(_totalTax.toStringAsFixed(0), textAlign: TextAlign.right, style: bold)),
              SizedBox(
                width: cAmount,
                child: Text(_itemsAmount.toStringAsFixed(0),
                    textAlign: TextAlign.right, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: kTextDark)),
              ),
              const SizedBox(width: cDelete),
            ]),
          ),
        ),
      );
    });
  }

  Widget _bottom() => LayoutBuilder(builder: (context, c) {
    final narrow = c.maxWidth < 760;
    final terms = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(6)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Terms & Conditions', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: kTextDark)),
          const SizedBox(height: 10),
          TextFormField(
            controller: _termsNotesController,
            maxLines: 3,
            style: const TextStyle(fontSize: 13, color: kTextDark),
            decoration: _dec(label: 'Notes'),
          ),
        ]),
      ),
      if (narrow) Padding(padding: const EdgeInsets.only(top: 12), child: _attach(false)),
      if (_showDescriptionField) ...[
        const SizedBox(height: 12),
        TextFormField(controller: _descriptionController, maxLines: 3, decoration: _dec(label: 'Description')),
      ],
      if (_showBankField) ...[
        const SizedBox(height: 12),
        TextFormField(controller: _bankDetailsController, maxLines: 3, decoration: _dec(label: 'Bank details')),
      ],
    ]);
    final totals = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(children: [
          const Expanded(child: Text('Shipping', style: TextStyle(fontSize: 13, color: kTextSub))),
          SizedBox(
            width: 160,
            child: TextFormField(
              controller: _shippingController,
              textAlign: TextAlign.right,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              onChanged: (_) => _recalc(),
              style: const TextStyle(fontSize: 13, color: kTextDark),
              decoration: _dec(padding: _metaPad),
            ),
          ),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(children: [
          SizedBox(
            width: 22,
            height: 22,
            child: Checkbox(value: _roundOffEnabled, activeColor: kBlue, onChanged: (v) => setState(() => _roundOffEnabled = v ?? true)),
          ),
          const SizedBox(width: 8),
          const Text('Round Off', style: TextStyle(fontSize: 13, color: kTextSub)),
          const Spacer(),
          Text(_roundOff.toStringAsFixed(2), style: const TextStyle(fontSize: 13, color: kTextDark)),
        ]),
      ),
      Row(children: [
        const Expanded(child: Text('Total', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: kTextDark))),
        Container(
          width: 160,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          decoration: BoxDecoration(color: kHeaderBg, border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(6)),
          child: Text('₹${_grandTotal.toStringAsFixed(2)}',
              textAlign: TextAlign.right, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: kTextDark)),
        ),
      ]),
    ]);
    if (narrow) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [totals, const SizedBox(height: 18), terms]);
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(width: 300, child: terms),
      const SizedBox(width: 20),
      Expanded(child: Align(alignment: Alignment.topCenter, child: _attach(true))),
      const SizedBox(width: 20),
      SizedBox(width: 330, child: totals),
    ]);
  });

  Widget _attach(bool vertical) {
    Widget btn(IconData icon, String text, bool active, VoidCallback onTap) => OutlinedButton.icon(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        foregroundColor: active ? kBlue : kTextSub,
        side: BorderSide(color: active ? kBlue : kBorder),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      ),
      icon: Icon(icon, size: 16),
      label: Text(text, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
    );
    final a = btn(Icons.description_outlined, 'ADD DESCRIPTION', _showDescriptionField,
            () => setState(() => _showDescriptionField = !_showDescriptionField));
    final b = btn(Icons.account_balance_outlined, 'ADD BANK DETAILS', _showBankField, () => setState(() => _showBankField = !_showBankField));
    if (vertical) {
      return Column(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(width: 190, child: a),
        const SizedBox(height: 10),
        SizedBox(width: 190, child: b),
      ]);
    }
    return Wrap(spacing: 10, runSpacing: 10, children: [a, b]);
  }

  Widget _footer() => Container(
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
    decoration: const BoxDecoration(color: Colors.white, border: Border(top: BorderSide(color: kBorder))),
    child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
      PopupMenuButton<String>(
        tooltip: 'Share',
        color: Colors.white,
        onSelected: (v) {
          if (v == 'print') _print();
          if (v == 'pdf') _sharePdf();
        },
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'print', child: Text('Print / Preview')),
          PopupMenuItem(value: 'pdf', child: Text('Share PDF')),
        ],
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          decoration: BoxDecoration(border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(6)),
          child: const Row(mainAxisSize: MainAxisSize.min, children: [
            Text('Share', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: kTextDark)),
            SizedBox(width: 10),
            Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: kTextSub),
          ]),
        ),
      ),
      const SizedBox(width: 12),
      SizedBox(
        height: 44,
        child: ElevatedButton(
          onPressed: _isSaving ? null : _save,
          style: ElevatedButton.styleFrom(
            backgroundColor: kBlue,
            foregroundColor: Colors.white,
            elevation: 0,
            padding: const EdgeInsets.symmetric(horizontal: 34),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          ),
          child: _isSaving
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : Text(_isEditMode ? 'Update' : 'Save', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
        ),
      ),
    ]),
  );
}