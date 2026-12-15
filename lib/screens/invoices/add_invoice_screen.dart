// lib/screens/invoices/add_invoice_screen.dart
//
// "Add Sale" — Vyapar desktop "Sale" screen style:
//   tab strip (Sale #1 ×  ⊕ … History ⚙ ⓧ)
//   Sale | Credit ⬤ Cash
//   Search by Name/Phone *  ·  Phone No.        Invoice Number / Invoice Date /
//   Billing details                             State of supply / Firm-Branch
//   ITEM | SERIAL NO. | DESCRIPTION | QTY | UNIT | PRICE/UNIT (Without/With Tax)
//        | DISCOUNT % · AMOUNT | TAX % · AMOUNT | AMOUNT
//   ADD ROW ............................. TOTAL qty · disc · tax · amount
//   Terms & Conditions / ADD DESCRIPTION / ADD BANK DETAILS
//   Payment Type · Shipping · Round Off · Total · Received · Balance
//   Share ▾  |  Save
//
// Stock logic is unchanged: items come from New Products (stock shown,
// qty can't go above stock). On save NewProductSaleService reduces the
// New Product qty and REMOVES it when it reaches 0. Edit/delete rolls back.

import 'package:flutter/material.dart';
import 'package:cda_inventory/widgets/common/email_id_field.dart';
import 'package:printing/printing.dart';
import 'package:cda_inventory/models/invoice.dart';
import 'package:cda_inventory/models/invoice_line_item.dart';
import 'package:cda_inventory/models/customer_details.dart';
import 'package:cda_inventory/models/payment_record.dart';
import 'package:cda_inventory/services/invoice_service.dart';
import 'package:cda_inventory/services/current_user_service.dart';
import 'package:cda_inventory/services/invoice_pdf_service.dart';
import 'package:cda_inventory/services/new_product_sale_service.dart';
import 'package:cda_inventory/services/new_product_service.dart';
import 'package:cda_inventory/widgets/reports/branch_filter_bar.dart';
import 'package:cda_inventory/constants/payment_modes.dart';
import 'package:cda_inventory/constants/payment_accounts.dart';
import 'package:cda_inventory/widgets/common/light_date_picker.dart';
import 'package:cda_inventory/widgets/common/serial_numbers_dialog.dart';

class AddInvoiceScreen extends StatefulWidget {
  final Invoice? invoiceToEdit;
  /// "Duplicate" from the list: a NEW sale pre-filled with this invoice's
  /// party + items (new invoice number, today's date, nothing received).
  final Invoice? duplicateFrom;

  const AddInvoiceScreen({super.key, this.invoiceToEdit, this.duplicateFrom});

  @override
  State<AddInvoiceScreen> createState() => _AddInvoiceScreenState();
}

// ── One editable row in the item table ────────────────────────────────────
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
  bool priceIncludesTax = false; // PRICE/UNIT "With Tax"
  String? newProductId; // set when picked from the New Products list
  String? linkedName;
  int maxQty = 0; // stock left for that product (0 = unknown / free-typed)

  _ItemRow({required this.id, this.unit = 'NONE', this.taxPercent = 0});

  double get qty => double.tryParse(qtyController.text.trim()) ?? 0;
  double get enteredPrice => double.tryParse(priceController.text.trim()) ?? 0;
  double get netUnitPrice =>
      priceIncludesTax ? enteredPrice / (1 + taxPercent / 100) : enteredPrice;
  double get discPercent => double.tryParse(discController.text.trim()) ?? 0;
  double get gross => qty * netUnitPrice;
  double get discAmount => gross * (discPercent / 100);
  double get taxable => gross - discAmount;
  double get taxAmount => taxable * (taxPercent / 100);
  double get amount => taxable + taxAmount;

  bool get isEmpty =>
      itemController.text.trim().isEmpty && qty == 0 && enteredPrice == 0;

  /// Serial numbers of this row (stored comma-joined in serialController).
  List<String> get serials => splitSerials(serialController.text);

  InvoiceLineItem toLineItem() => InvoiceLineItem(
    id: id,
    description: itemController.text.trim(),
    // Serials (one per unit). hsnCode keeps the same list as text for the PDF.
    hsnCode: serials.isEmpty ? null : joinSerials(serials),
    serialNumbers: serials,
    skuCode: descController.text.trim().isEmpty
        ? null
        : descController.text.trim(),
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

class _AddInvoiceScreenState extends State<AddInvoiceScreen> {
  final _formKey = GlobalKey<FormState>();
  final InvoiceService _invoiceService = InvoiceService();

  final _partyController = TextEditingController();
  final _partyFocus = FocusNode();
  final _invoiceNoController = TextEditingController();
  final _phoneController = TextEditingController();
  final _emailController = TextEditingController();
  final _gstinController = TextEditingController();
  final _billingAddressController = TextEditingController();
  final _shippingAddressController = TextEditingController();
  final _shippingController = TextEditingController(text: '0');
  final _termsNotesController =
  TextEditingController(text: 'Thanks for doing business with us!');
  final _descriptionController = TextEditingController();
  final _bankDetailsController = TextEditingController();
  final _receivedController = TextEditingController(text: '0');
  DateTime _invoiceDate = DateTime.now();
  // Invoice date as typed text (DD-MM-YYYY) — editable by hand or calendar.
  final TextEditingController _invoiceDateCtrl =
  TextEditingController(text: formatDmy(DateTime.now(), sep: '-'));

  double _shippingTaxRate = 0;
  List<CustomerDetails> _customerSuggestions = [];
  List<SellableNewProduct> _productSuggestions = [];

  String _paymentMode = kDefaultPaymentMode;
  bool _isCash = true; // Credit ⬤ Cash toggle (Cash = fully paid now)
  bool _priceWithTax = false; // PRICE/UNIT header dropdown
  String _selectedBranch = kBranch1;
  String _stateOfSupply = 'Tamil Nadu';
  String _termsTitle = 'Sale Invoice';
  bool _roundOffEnabled = true;
  bool _showDescriptionField = false;
  bool _showBankField = false;
  bool _showBillingDetails = false;

  final List<_ItemRow> _rows = [];
  int _rowSeq = 0;

  bool _isSaving = false;
  bool get _isEditMode => widget.invoiceToEdit != null;
  bool _invoiceNoAutoGenerating = false;

  static const List<String> _termsTitles = [
    'Sale Invoice',
    'Quotation',
    'Proforma Invoice',
    'Estimate',
  ];

  static const List<String> _units = [
    'NONE', 'PCS', 'BOX', 'KG', 'GM', 'LITRE', 'ML', 'DOZEN', 'PACK', 'METER', 'SET',
  ];

  static const Map<String, String> _npUnitToSale = {
    'Pcs': 'PCS', 'Set': 'SET', 'Box': 'BOX', 'Kg': 'KG', 'Gram': 'GM',
    'Meter': 'METER', 'Litre': 'LITRE',
  };

  static const List<String> _indianStates = [
    'Andhra Pradesh', 'Arunachal Pradesh', 'Assam', 'Bihar', 'Chhattisgarh',
    'Goa', 'Gujarat', 'Haryana', 'Himachal Pradesh', 'Jharkhand', 'Karnataka',
    'Kerala', 'Madhya Pradesh', 'Maharashtra', 'Manipur', 'Meghalaya',
    'Mizoram', 'Nagaland', 'Odisha', 'Punjab', 'Rajasthan', 'Sikkim',
    'Tamil Nadu', 'Telangana', 'Tripura', 'Uttar Pradesh', 'Uttarakhand',
    'West Bengal', 'Delhi', 'Jammu and Kashmir', 'Ladakh', 'Puducherry',
    'Chandigarh', 'Andaman and Nicobar Islands',
  ];

  static const List<double> _taxRates = [0, 5, 12, 18, 28];

  // ── Vyapar-style light theme tokens ─────────────────────────────────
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

  // ═══════════════════════════════════════════════════════════════════
  // INIT
  // ═══════════════════════════════════════════════════════════════════
  @override
  void initState() {
    super.initState();
    // New invoice: start with the default payment mode's bank details.
    _bankDetailsController.text = bankTextForMode(_paymentMode);
    final src = widget.invoiceToEdit ?? widget.duplicateFrom;
    final dup = !_isEditMode && widget.duplicateFrom != null;
    if (src != null) {
      final inv = src;
      if (!dup) _invoiceNoController.text = inv.invoiceNo;
      _partyController.text = inv.customer?.name ?? inv.vendorName;
      _phoneController.text = inv.customer?.phone ?? '';
      _emailController.text = inv.customer?.email ?? '';
      _gstinController.text = inv.customer?.gstin ?? '';
      _billingAddressController.text = inv.customer?.billingAddress ?? '';
      _shippingAddressController.text = inv.customer?.shippingAddress ?? '';
      _showBillingDetails = _billingAddressController.text.isNotEmpty ||
          _gstinController.text.isNotEmpty;
      _stateOfSupply = inv.customer?.placeOfSupply ?? 'Tamil Nadu';
      if (!_indianStates.contains(_stateOfSupply)) _stateOfSupply = 'Tamil Nadu';
      _paymentMode = resolvePaymentMode(inv.paymentMode);
      _isCash = dup ? true : inv.status == 'Paid';
      _receivedController.text = dup ? '0' : inv.amountPaid.toStringAsFixed(2);
      _selectedBranch = normalizeBranch(inv.branch) ?? kBranch1;
      _termsTitle = _termsTitles.contains(inv.termsTitle) ? inv.termsTitle : 'Sale Invoice';
      _termsNotesController.text = inv.termsNotes ?? _termsNotesController.text;
      _descriptionController.text = inv.notes ?? '';
      // Saved bank text; old invoices without one get their mode's account.
      _bankDetailsController.text = !paymentModeShowsBank(_paymentMode)
          ? ''
          : ((inv.bankDetails ?? '').trim().isEmpty
          ? bankTextForMode(_paymentMode)
          : inv.bankDetails!);
      _showDescriptionField = (inv.notes ?? '').isNotEmpty;
      _showBankField = _bankDetailsController.text.isNotEmpty;
      _shippingController.text = inv.shipping.toStringAsFixed(0);
      _shippingTaxRate = inv.shippingTaxRate;
      _roundOffEnabled = inv.roundOffEnabled;
      _invoiceDate = dup ? DateTime.now() : (inv.purchaseDateTime ?? DateTime.now());
      _invoiceDateCtrl.text = formatDmy(_invoiceDate, sep: '-');

      if (inv.usesLineItems) {
        for (final li in inv.lineItems) {
          final row = _ItemRow(
            id: dup ? 'row_${_rowSeq++}_${DateTime.now().microsecondsSinceEpoch}' : li.id,
            unit: _units.contains(li.unit) ? li.unit : 'NONE',
            taxPercent: _taxRates.contains(li.taxPercent) ? li.taxPercent : 0,
          )
            ..newProductId = li.newProductId
            ..linkedName = li.newProductId != null ? li.description : null;
          row.itemController.text = li.description;
          // A duplicated sale is for different units -> serials start empty.
          row.serialController.text = dup ? '' : joinSerials(li.serialNumbers);
          row.descController.text = li.skuCode ?? '';
          row.qtyController.text = li.quantity.toString();
          row.priceController.text = _num(li.unitPrice);
          row.discController.text = li.discountPercent == 0 ? '' : _num(li.discountPercent);
          _rows.add(row);
        }
      } else if (inv.productName.isNotEmpty) {
        final row = _ItemRow(id: 'row_${_rowSeq++}');
        row.itemController.text = inv.productName;
        row.qtyController.text = inv.quantity.toString();
        row.priceController.text = _num(inv.amount);
        _rows.add(row);
      }
      _rowSeq = _rows.length + 1;
    }
    while (_rows.length < 2) {
      _rows.add(_ItemRow(id: 'row_${_rowSeq++}_${DateTime.now().microsecondsSinceEpoch}'));
    }
    for (final r in _rows) {
      _syncDiscAmt(r);
    }
    if (!_isEditMode) _invoiceNoAutoGenerating = true;
    _loadSuggestions();
  }

  static String _num(double v) =>
      v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  Future<void> _loadSuggestions() async {
    try {
      final customers = await _invoiceService.fetchCustomerSuggestions();
      final products = await NewProductSaleService.getSellableProducts(
        excludeInvoiceId: widget.invoiceToEdit?.id,
      );
      final left = {for (final p in products) p.product.productId: p.remaining};
      for (final r in _rows) {
        if (r.newProductId != null) r.maxQty = left[r.newProductId] ?? 0;
      }
      if (!_isEditMode) {
        final nextNo = await _invoiceService.suggestNextInvoiceNumber();
        if (mounted && _invoiceNoController.text.trim().isEmpty) {
          _invoiceNoController.text = nextNo;
        }
      }
      if (mounted) {
        setState(() {
          _customerSuggestions = customers;
          _productSuggestions = products;
          _invoiceNoAutoGenerating = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _invoiceNoAutoGenerating = false);
    }
  }

  @override
  void dispose() {
    _partyController.dispose();
    _partyFocus.dispose();
    _invoiceDateCtrl.dispose();
    _invoiceNoController.dispose();
    _phoneController.dispose();
    _emailController.dispose();
    _gstinController.dispose();
    _billingAddressController.dispose();
    _shippingAddressController.dispose();
    _shippingController.dispose();
    _receivedController.dispose();
    _termsNotesController.dispose();
    _descriptionController.dispose();
    _bankDetailsController.dispose();
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  // ═══════════════════════════════════════════════════════════════════
  // TOTALS
  // ═══════════════════════════════════════════════════════════════════
  List<_ItemRow> get _validRows => _rows.where((r) => !r.isEmpty).toList();
  double get _totalQty => _validRows.fold(0.0, (s, r) => s + r.qty);
  double get _totalDisc => _validRows.fold(0.0, (s, r) => s + r.discAmount);
  double get _totalTax => _validRows.fold(0.0, (s, r) => s + r.taxAmount);
  double get _itemsAmount => _validRows.fold(0.0, (s, r) => s + r.amount);
  double get _shipping => double.tryParse(_shippingController.text.trim()) ?? 0;
  double get _shippingTaxAmount => _shipping * _shippingTaxRate / 100;
  double get _preRoundTotal => _itemsAmount + _shipping + _shippingTaxAmount;
  double get _roundOffAmount =>
      _roundOffEnabled ? (_preRoundTotal.roundToDouble() - _preRoundTotal) : 0.0;
  double get _grandTotal => _preRoundTotal + _roundOffAmount;
  double get _amountReceived {
    if (_isCash) return _grandTotal;
    final v = double.tryParse(_receivedController.text.trim()) ?? 0.0;
    return v.clamp(0.0, _grandTotal).toDouble();
  }

  double get _balance =>
      (_grandTotal - _amountReceived).clamp(0.0, double.infinity).toDouble();

  void _recalc() => setState(() {});

  void _syncDiscAmt(_ItemRow r) {
    r.discAmtController.text = r.discAmount == 0 ? '' : r.discAmount.toStringAsFixed(2);
  }

  void _addRow() {
    setState(() => _rows.add(
        _ItemRow(id: 'row_${_rowSeq++}_${DateTime.now().microsecondsSinceEpoch}')
          ..priceIncludesTax = _priceWithTax));
  }

  void _removeRow(_ItemRow row) {
    setState(() {
      if (_rows.length <= 1) {
        // keep one row, just clear it
        row.itemController.clear();
        row.qtyController.clear();
        row.priceController.clear();
        row.discController.clear();
        row.discAmtController.clear();
        row.serialController.clear();
        row.descController.clear();
        row.newProductId = null;
        row.linkedName = null;
        row.maxQty = 0;
        return;
      }
      _rows.remove(row);
      row.dispose();
    });
  }

  void _setPriceWithTax(bool v) {
    setState(() {
      _priceWithTax = v;
      for (final r in _rows) {
        r.priceIncludesTax = v;
        _syncDiscAmt(r);
      }
    });
  }

  /// Serials still in stock for the New Product picked in [row], minus
  /// those already chosen in other rows of this invoice.
  List<String> _stockSerialsFor(_ItemRow row) {
    final pid = row.newProductId;
    if (pid == null) return const [];
    List<String> stock = const [];
    for (final p in _productSuggestions) {
      if (p.product.productId == pid) {
        stock = p.product.serialNumbers;
        break;
      }
    }
    final usedElsewhere = <String>{
      for (final r in _rows)
        if (!identical(r, row) && r.newProductId == pid)
          ...r.serials.map((e) => e.toLowerCase()),
    };
    return stock.where((s) => !usedElsewhere.contains(s.toLowerCase())).toList();
  }

  Future<void> _pickInvoiceDate() async {
    final picked = await showLightDatePicker(
      context: context,
      initialDate: parseDmy(_invoiceDateCtrl.text) ?? _invoiceDate,
      helpText: 'Select Invoice Date',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _invoiceDate = picked;
      _invoiceDateCtrl.text = formatDmy(picked, sep: '-');
    });
  }

  // ═══════════════════════════════════════════════════════════════════
  // BUILD INVOICE + SAVE
  // ═══════════════════════════════════════════════════════════════════
  Invoice _buildInvoiceFromForm() {
    // Use whatever date is in the box right now (typed or picked).
    _invoiceDate = parseDmy(_invoiceDateCtrl.text) ?? _invoiceDate;
    final lineItems = _validRows.map((r) => r.toLineItem()).toList();
    final customerName = _partyController.text.trim();

    final existingPayment =
    (_isEditMode && widget.invoiceToEdit!.payments.isNotEmpty)
        ? widget.invoiceToEdit!.payments.first
        : null;
    final received = _amountReceived;
    final payments = received > 0
        ? [
      PaymentRecord(
        id: existingPayment?.id ??
            'pay_${DateTime.now().millisecondsSinceEpoch}',
        amount: received,
        date: existingPayment?.date ?? _invoiceDate,
        method: _paymentMode,
      )
    ]
        : <PaymentRecord>[];
    final fullyPaid = (_grandTotal - received) <= 0.01;

    String? t(TextEditingController c) =>
        c.text.trim().isEmpty ? null : c.text.trim();

    return Invoice(
      id: widget.invoiceToEdit?.id,
      invoiceNo: _invoiceNoController.text.trim(),
      vendorName: customerName,
      purchaseDate:
      '${_invoiceDate.day.toString().padLeft(2, '0')}-${_invoiceDate.month.toString().padLeft(2, '0')}-${_invoiceDate.year}',
      status: fullyPaid ? 'Paid' : 'Pending',
      notes: t(_descriptionController),
      lineItems: lineItems,
      customer: CustomerDetails(
        name: customerName,
        phone: t(_phoneController),
        email: t(_emailController),
        gstin: t(_gstinController)?.toUpperCase(),
        billingAddress: t(_billingAddressController),
        shippingAddress: t(_shippingAddressController),
        placeOfSupply: _stateOfSupply,
      ),
      gstEnabled: false,
      payments: payments,
      addedBy: widget.invoiceToEdit?.addedBy ?? CurrentUserService.nameSync,
      addedAt: _isEditMode ? widget.invoiceToEdit!.addedAt : DateTime.now(),
      branch: _selectedBranch,
      paymentMode: _paymentMode,
      shipping: _shipping,
      shippingTaxRate: _shippingTaxRate,
      roundOffEnabled: _roundOffEnabled,
      termsTitle: _termsTitle,
      termsNotes: t(_termsNotesController),
      bankDetails: paymentModeShowsBank(_paymentMode)
          ? t(_bankDetailsController)
          : null,
    );
  }

  Future<void> _saveInvoice() async {
    if (_partyController.text.trim().isEmpty) {
      _showSnack('Party name is required', isError: true);
      _partyFocus.requestFocus();
      return;
    }
    final emailErr = EmailIdField.problem(_emailController.text);
    if (emailErr != null) {
      _showSnack(emailErr, isError: true);
      return;
    }
    if (_validRows.isEmpty) {
      _showSnack('Add at least one item', isError: true);
      return;
    }
    for (final r in _validRows) {
      if (r.itemController.text.trim().isEmpty) {
        _showSnack('Item name missing in a row', isError: true);
        return;
      }
      if (serialsHaveDuplicates(
          r.serialController.text.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList())) {
        _showSnack(
          '"${r.itemController.text.trim()}" has the same serial number twice',
          isError: true,
        );
        return;
      }
      if (r.serials.length > r.qty.round()) {
        _showSnack(
          '"${r.itemController.text.trim()}" has ${r.serials.length} serial numbers '
              'but qty is ${r.qty.round()}',
          isError: true,
        );
        return;
      }
      if (r.qty <= 0) {
        _showSnack('"${r.itemController.text.trim()}" – enter qty', isError: true);
        return;
      }
      if (r.newProductId != null && r.qty > r.maxQty) {
        _showSnack('"${r.itemController.text.trim()}" – only ${r.maxQty} in stock',
            isError: true);
        return;
      }
    }
    if (parseDmy(_invoiceDateCtrl.text) == null) {
      _showSnack('Enter a valid invoice date (DD-MM-YYYY)', isError: true);
      return;
    }
    if (_invoiceNoController.text.trim().isEmpty) {
      _showSnack('Invoice number is required', isError: true);
      return;
    }

    setState(() => _isSaving = true);
    try {
      final invoiceNo = _invoiceNoController.text.trim();
      final noChanged = !_isEditMode || invoiceNo != widget.invoiceToEdit!.invoiceNo;
      if (noChanged) {
        final exists = await _invoiceService.invoiceNumberExists(
          invoiceNo,
          excludeId: widget.invoiceToEdit?.id,
        );
        if (exists) {
          if (mounted) {
            setState(() => _isSaving = false);
            _showSnack('Invoice number "$invoiceNo" already exists', isError: true);
          }
          return;
        }
      }

      final invoice = _buildInvoiceFromForm();
      final Invoice saved = _isEditMode
          ? await _invoiceService.updateInvoice(invoice)
          : await _invoiceService.createInvoice(invoice);

      // Stock OUT -> New Products qty down, removed at 0.
      try {
        await NewProductSaleService.recordSales(saved);
        NewProductService.clearCache();
      } catch (e) {
        debugPrint('New product stock update failed: $e');
        if (mounted) {
          _showSnack('Sale saved, but New Product stock update failed: $e', isError: true);
        }
      }

      if (mounted) {
        _showSnack(_isEditMode ? 'Sale updated successfully' : 'Sale saved successfully');
        await Future.delayed(const Duration(milliseconds: 600));
        if (mounted) Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) _showSnack('Error: ${e.toString()}', isError: true);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _printInvoice() async {
    if (_validRows.isEmpty) {
      _showSnack('Add at least one item before printing', isError: true);
      return;
    }
    final invoice = _buildInvoiceFromForm();
    await Printing.layoutPdf(onLayout: (format) => InvoicePdfService.generate(invoice));
  }

  Future<void> _sharePdf() async {
    if (_validRows.isEmpty) {
      _showSnack('Add at least one item before sharing', isError: true);
      return;
    }
    final invoice = _buildInvoiceFromForm();
    final bytes = await InvoicePdfService.generate(invoice);
    final no = invoice.invoiceNo.isEmpty ? 'Sale' : invoice.invoiceNo;
    await Printing.sharePdf(bytes: bytes, filename: 'Invoice_$no.pdf');
  }

  void _showSnack(String msg, {bool isError = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? kRed : kGreen,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        margin: const EdgeInsets.all(12),
      ),
    );
  }

  // ── History: which New Products were sold (and on which invoice) ───────
  Future<void> _showSoldHistory() async {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.75,
        maxChildSize: 0.95,
        builder: (_, scroll) => FutureBuilder<List<NewProductSale>>(
          future: NewProductSaleService.getSalesHistory(),
          builder: (c, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            final list = snap.data ?? const <NewProductSale>[];
            return Column(children: [
              const SizedBox(height: 12),
              const Text('Sold New Products',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: kTextDark)),
              const SizedBox(height: 8),
              Expanded(
                child: list.isEmpty
                    ? const Center(child: Text('No new product sold yet'))
                    : ListView.separated(
                  controller: scroll,
                  padding: const EdgeInsets.all(12),
                  itemCount: list.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final x = list[i];
                    final d = x.soldAt;
                    String date = '';
                    if (d != null) {
                      final h12 = d.hour % 12 == 0 ? 12 : d.hour % 12;
                      final ap = d.hour >= 12 ? 'PM' : 'AM';
                      date = '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}  '
                          '${h12.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')} $ap';
                    }
                    return ListTile(
                      dense: true,
                      leading: const Icon(Icons.check_circle_rounded, color: kGreen),
                      title: Text(x.productName,
                          style: const TextStyle(fontWeight: FontWeight.w700, color: kTextDark)),
                      isThreeLine: true,
                      subtitle: Text('Customer: ${x.customerName}\n${x.invoiceNo}  •  $date',
                          style: const TextStyle(fontSize: 12, color: kTextSub)),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text('Qty ${x.quantity}',
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: kTextDark)),
                          Text('₹${x.unitPrice.toStringAsFixed(2)}',
                              style: const TextStyle(fontSize: 12, color: kTextDark)),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ]);
          },
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════
  // BUILD
  // ═══════════════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      body: SafeArea(
        child: Theme(
          data: Theme.of(context).copyWith(
            brightness: Brightness.light,
            colorScheme: Theme.of(context).colorScheme.copyWith(
              brightness: Brightness.light,
              primary: kBlue,
              onSurface: kTextDark,
              surface: Colors.white,
            ),
            textTheme: Theme.of(context)
                .textTheme
                .apply(bodyColor: kTextDark, displayColor: kTextDark),
            iconTheme: const IconThemeData(color: kTextSub),
            canvasColor: Colors.white,
            inputDecorationTheme: const InputDecorationTheme(
              hintStyle: TextStyle(color: kTextMute),
            ),
          ),
          child: Form(
            key: _formKey,
            child: Column(children: [
              _buildTabStrip(),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                  child: Container(
                    color: Colors.white,
                    padding: const EdgeInsets.fromLTRB(18, 16, 18, 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildSaleHeader(),
                        const SizedBox(height: 18),
                        _buildPartyAndInvoiceRow(),
                        const SizedBox(height: 22),
                        _buildItemTable(),
                        _buildAddRowAndTotal(),
                        const SizedBox(height: 22),
                        _buildBottomSection(),
                      ],
                    ),
                  ),
                ),
              ),
              _buildFooterBar(),
            ]),
          ),
        ),
      ),
    );
  }

  // ── Tab strip: "Sale #1 ×  ⊕ ............ History ⚙ ⓧ" ────────────────
  Widget _buildTabStrip() {
    return Container(
      height: 46,
      color: kTabBar,
      child: Row(children: [
        IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back_rounded, size: 19, color: kTextSub),
          onPressed: () => Navigator.pop(context),
        ),
        Container(
          margin: const EdgeInsets.only(top: 7),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(8)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(_isEditMode ? 'Edit Sale' : 'Sale #1',
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: kTextDark)),
            const SizedBox(width: 10),
            InkWell(
              onTap: () => Navigator.pop(context),
              child: const Icon(Icons.close_rounded, size: 15, color: kTextMute),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 6, top: 6),
          child: Tooltip(
            message: 'New sale',
            child: InkWell(
              onTap: _isEditMode
                  ? null
                  : () => Navigator.pushReplacement(
                context,
                MaterialPageRoute(
                  settings: const RouteSettings(name: 'Add Invoice'),
                  builder: (_) => const AddInvoiceScreen(),
                ),
              ),
              child: const Icon(Icons.add_circle, size: 20, color: kBlue),
            ),
          ),
        ),
        const Spacer(),
        TextButton.icon(
          onPressed: _showSoldHistory,
          icon: const Icon(Icons.history_rounded, size: 17, color: kTextSub),
          label: const Text('History',
              style: TextStyle(color: kTextSub, fontWeight: FontWeight.w600, fontSize: 12.5)),
        ),
        IconButton(
          tooltip: 'Print',
          icon: const Icon(Icons.print_outlined, size: 18, color: kTextSub),
          onPressed: _printInvoice,
        ),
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
  }

  // ── "Sale | Credit ⬤ Cash" ──────────────────────────────────────────
  Widget _buildSaleHeader() {
    return Row(children: [
      const Text('Sale',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: kTextDark)),
      Container(
        margin: const EdgeInsets.symmetric(horizontal: 12),
        width: 1,
        height: 20,
        color: kBorder,
      ),
      GestureDetector(
        onTap: () => setState(() => _isCash = false),
        child: Text('Credit',
            style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: _isCash ? kTextMute : kBlue)),
      ),
      const SizedBox(width: 6),
      SizedBox(
        height: 28,
        child: FittedBox(
          child: Switch(
            value: _isCash,
            activeThumbColor: Colors.white,
            activeTrackColor: kBlue,
            inactiveThumbColor: Colors.white,
            inactiveTrackColor: kBlue,
            trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
            onChanged: (v) => setState(() {
              _isCash = v;
              if (!v && (double.tryParse(_receivedController.text.trim()) ?? 0) >= _grandTotal) {
                _receivedController.text = '0';
              }
            }),
          ),
        ),
      ),
      const SizedBox(width: 6),
      GestureDetector(
        onTap: () => setState(() => _isCash = true),
        child: Text('Cash',
            style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: _isCash ? kBlue : kTextMute)),
      ),
    ]);
  }

  InputDecoration _fieldDecoration({String? hint, String? label, EdgeInsets? padding, Widget? suffix}) =>
      InputDecoration(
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

  // ── Party (left)  +  Invoice No / Date / State / Branch (right) ──────
  Widget _buildPartyAndInvoiceRow() {
    return LayoutBuilder(builder: (context, constraints) {
      final isNarrow = constraints.maxWidth < 760;
      final party = _partyColumn();
      final meta = Column(
        crossAxisAlignment: isNarrow ? CrossAxisAlignment.stretch : CrossAxisAlignment.end,
        children: [
          _metaRow('Invoice Number', _invoiceNoField(), isNarrow),
          const SizedBox(height: 8),
          _metaRow('Invoice Date', _dateField(), isNarrow),
          const SizedBox(height: 8),
          _metaRow('State of supply', _stateDropdown(), isNarrow),
          const SizedBox(height: 8),
          _metaRow('Firm / Branch', _branchDropdown(), isNarrow),
        ],
      );
      if (isNarrow) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          party,
          const SizedBox(height: 16),
          meta,
        ]);
      }
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(flex: 3, child: party),
        const SizedBox(width: 28),
        Expanded(flex: 3, child: meta),
      ]);
    });
  }

  Widget _partyColumn() {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(flex: 2, child: _partyAutocomplete()),
        const SizedBox(width: 10),
        Expanded(
          flex: 1,
          child: TextFormField(
            controller: _phoneController,
            keyboardType: TextInputType.phone,
            style: const TextStyle(color: kTextDark, fontSize: 13),
            decoration: _fieldDecoration(hint: 'Phone No.'),
          ),
        ),
      ]),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(
          flex: 2,
          child: EmailIdField(controller: _emailController, decoration: _fieldDecoration(hint: 'Email ID')),
        ),
        const SizedBox(width: 10),
        const Expanded(flex: 1, child: SizedBox()),
      ]),
      if (_partyController.text.trim().isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 5, left: 2),
          child: Text(
            _isKnownCustomer ? 'Saved party — details filled' : 'New party — saved automatically',
            style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: _isKnownCustomer ? kGreen : kTextMute),
          ),
        ),
      const SizedBox(height: 8),
      InkWell(
        onTap: () => setState(() => _showBillingDetails = !_showBillingDetails),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(_showBillingDetails ? Icons.remove_rounded : Icons.add_rounded, size: 15, color: kBlue),
            const SizedBox(width: 4),
            const Text('Billing Address / GSTIN',
                style: TextStyle(fontSize: 12, color: kBlue, fontWeight: FontWeight.w700)),
          ]),
        ),
      ),
      if (_showBillingDetails) ...[
        const SizedBox(height: 8),
        TextFormField(
          controller: _billingAddressController,
          maxLines: 2,
          style: const TextStyle(color: kTextDark, fontSize: 13),
          decoration: _fieldDecoration(label: 'Billing Address'),
        ),
        const SizedBox(height: 8),
        TextFormField(
          controller: _gstinController,
          textCapitalization: TextCapitalization.characters,
          style: const TextStyle(color: kTextDark, fontSize: 13),
          decoration: _fieldDecoration(label: 'GSTIN'),
        ),
      ],
    ]);
  }

  bool get _isKnownCustomer {
    final n = _partyController.text.trim().toLowerCase();
    return n.isNotEmpty &&
        _customerSuggestions.any((c) => c.name.trim().toLowerCase() == n);
  }

  Widget _partyAutocomplete() {
    return LayoutBuilder(builder: (context, constraints) {
      return RawAutocomplete<CustomerDetails>(
        textEditingController: _partyController,
        focusNode: _partyFocus,
        displayStringForOption: (c) => c.name,
        optionsBuilder: (value) {
          final q = value.text.trim().toLowerCase();
          if (q.isEmpty) return _customerSuggestions.take(15);
          return _customerSuggestions.where(
                (c) => c.name.toLowerCase().contains(q) || (c.phone ?? '').contains(q),
          );
        },
        onSelected: (c) {
          setState(() {
            _phoneController.text = c.phone ?? '';
            _emailController.text = c.email ?? '';
            _gstinController.text = c.gstin ?? '';
            _billingAddressController.text = c.billingAddress ?? '';
            _shippingAddressController.text = c.shippingAddress ?? '';
            if (_indianStates.contains(c.placeOfSupply)) _stateOfSupply = c.placeOfSupply;
          });
        },
        fieldViewBuilder: (context, controller, focusNode, onSubmit) {
          return TextFormField(
            controller: controller,
            focusNode: focusNode,
            textCapitalization: TextCapitalization.words,
            onChanged: (_) => setState(() {}),
            style: const TextStyle(color: kTextDark, fontSize: 13),
            decoration: _fieldDecoration(
              hint: 'Search by Name/Phone *',
              suffix: const Icon(Icons.keyboard_arrow_down_rounded, color: kTextMute, size: 20),
            ),
          );
        },
        optionsViewBuilder: (context, onSelected, options) {
          return Align(
            alignment: Alignment.topLeft,
            child: Material(
              elevation: 4,
              color: Colors.white,
              borderRadius: BorderRadius.circular(6),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: 240, maxWidth: constraints.maxWidth),
                child: ListView.builder(
                  padding: EdgeInsets.zero,
                  shrinkWrap: true,
                  itemCount: options.length,
                  itemBuilder: (context, index) {
                    final o = options.elementAt(index);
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
                                style: const TextStyle(fontSize: 13, color: kTextDark, fontWeight: FontWeight.w600)),
                          ),
                          if ((o.phone ?? '').isNotEmpty)
                            Text(o.phone!, style: const TextStyle(fontSize: 11.5, color: kTextMute)),
                        ]),
                      ),
                    );
                  },
                ),
              ),
            ),
          );
        },
      );
    });
  }

  Widget _metaRow(String label, Widget field, bool isNarrow) {
    if (isNarrow) {
      return Row(children: [
        SizedBox(
          width: 120,
          child: Text(label, style: const TextStyle(fontSize: 12.5, color: kTextSub, fontWeight: FontWeight.w500)),
        ),
        Expanded(child: field),
      ]);
    }
    return Row(mainAxisAlignment: MainAxisAlignment.end, children: [
      Text(label, style: const TextStyle(fontSize: 12.5, color: kTextSub, fontWeight: FontWeight.w500)),
      const SizedBox(width: 14),
      ConstrainedBox(constraints: const BoxConstraints(maxWidth: 200, minWidth: 160), child: field),
    ]);
  }

  static const EdgeInsets _metaPad = EdgeInsets.symmetric(horizontal: 10, vertical: 8);

  Widget _invoiceNoField() => TextFormField(
    controller: _invoiceNoController,
    textAlign: TextAlign.right,
    style: const TextStyle(color: kTextDark, fontSize: 13),
    decoration: _fieldDecoration(
      hint: _invoiceNoAutoGenerating ? 'Generating…' : 'Invoice no.',
      padding: _metaPad,
    ),
  );

  // Type the date (DD-MM-YYYY) or pick it from the calendar.
  Widget _dateField() => TextFormField(
    controller: _invoiceDateCtrl,
    textAlign: TextAlign.right,
    keyboardType: TextInputType.datetime,
    inputFormatters: dmyInputFormatters(sep: '-'),
    style: const TextStyle(fontSize: 13, color: kTextDark),
    onChanged: (v) {
      final dt = parseDmy(v);
      if (dt != null) _invoiceDate = dt;
    },
    decoration: _fieldDecoration(
      hint: 'DD-MM-YYYY',
      padding: _metaPad,
      suffix: IconButton(
        tooltip: 'Pick from calendar',
        padding: EdgeInsets.zero,
        icon: const Icon(Icons.calendar_today_rounded, size: 14, color: kBlue),
        onPressed: _pickInvoiceDate,
      ),
    ),
  );

  Widget _stateDropdown() => DropdownButtonFormField<String>(
    initialValue: _stateOfSupply,
    isExpanded: true,
    dropdownColor: Colors.white,
    style: const TextStyle(fontSize: 12.5, color: kTextDark),
    decoration: _fieldDecoration(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4)),
    items: _indianStates
        .map((s) => DropdownMenuItem(
        value: s,
        child: Text(s,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12.5, color: kTextDark))))
        .toList(),
    onChanged: (v) => setState(() => _stateOfSupply = v ?? _stateOfSupply),
  );

  Widget _branchDropdown() => DropdownButtonFormField<String>(
    initialValue: _selectedBranch,
    isExpanded: true,
    dropdownColor: Colors.white,
    style: const TextStyle(fontSize: 12.5, color: kTextDark),
    decoration: _fieldDecoration(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4)),
    items: const [kBranch1, kBranch2]
        .map((b) => DropdownMenuItem(
        value: b,
        child: Text(branchDisplayName(b),
            style: const TextStyle(fontSize: 12.5, color: kTextDark))))
        .toList(),
    onChanged: (v) => setState(() => _selectedBranch = v ?? _selectedBranch),
  );

  // ═══════════════════════════════════════════════════════════════════
  // ITEM TABLE
  // ═══════════════════════════════════════════════════════════════════
  static const double cIcon = 34;
  static const double cItem = 230;
  static const double cSerial = 100;
  static const double cDesc = 130;
  static const double cQty = 64;
  static const double cUnit = 86;
  static const double cPrice = 120;
  static const double cDiscPct = 60;
  static const double cDiscAmt = 86;
  static const double cTaxPct = 92;
  static const double cTaxAmt = 84;
  static const double cAmount = 104;
  static const double cDelete = 34;

  // Item column grows when the screen is wider than the table.
  double _itemColW = cItem;

  double get _tableWidth =>
      cIcon + cItem + cSerial + cDesc + cQty + cUnit + cPrice + cDiscPct +
          cDiscAmt + cTaxPct + cTaxAmt + cAmount + cDelete + 20;

  Widget _buildItemTable() {
    return LayoutBuilder(builder: (context, constraints) {
      if (constraints.maxWidth < 760) return _buildItemCardsList();
      final width = constraints.maxWidth > _tableWidth ? constraints.maxWidth : _tableWidth;
      _itemColW = cItem + (width - _tableWidth);
      return Container(
        decoration: BoxDecoration(
          border: Border.all(color: kBorder),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
        ),
        clipBehavior: Clip.antiAlias,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: width,
            child: Column(children: [
              _tableHeader(),
              for (var i = 0; i < _rows.length; i++) _tableRow(i),
            ]),
          ),
        ),
      );
    });
  }

  Widget _th(double w, String text, {TextAlign align = TextAlign.left}) => SizedBox(
    width: w,
    child: Text(text,
        textAlign: align,
        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: kTextSub, letterSpacing: 0.2)),
  );

  Widget _subTh(String text, {TextAlign align = TextAlign.left}) => Text(text,
      textAlign: align, style: const TextStyle(fontSize: 10, color: kTextMute));

  Widget _tableHeader() {
    return Container(
      color: kHeaderBg,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Row(children: [
        const SizedBox(width: cIcon, child: Icon(Icons.qr_code_scanner_rounded, size: 16, color: kGreen)),
        _th(_itemColW, 'ITEM'),
        _th(cSerial, 'SERIAL NO.'),
        _th(cDesc, 'DESCRIPTION'),
        _th(cQty, 'QTY'),
        _th(cUnit, 'UNIT'),
        SizedBox(
          width: cPrice,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('PRICE/UNIT',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: kTextSub)),
            SizedBox(
              height: 20,
              child: DropdownButtonHideUnderline(
                child: DropdownButton<bool>(
                  value: _priceWithTax,
                  isDense: true,
                  dropdownColor: Colors.white,
                  iconSize: 16,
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
            Row(children: [
              SizedBox(width: cDiscPct, child: _subTh('%', align: TextAlign.center)),
              SizedBox(width: cDiscAmt, child: _subTh('AMOUNT', align: TextAlign.center)),
            ]),
          ]),
        ),
        SizedBox(
          width: cTaxPct + cTaxAmt,
          child: Column(children: [
            const Text('TAX', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: kTextSub)),
            const SizedBox(height: 3),
            Row(children: [
              SizedBox(width: cTaxPct, child: _subTh('%', align: TextAlign.center)),
              SizedBox(width: cTaxAmt, child: _subTh('AMOUNT', align: TextAlign.center)),
            ]),
          ]),
        ),
        _th(cAmount, 'AMOUNT', align: TextAlign.right),
        SizedBox(
          width: cDelete,
          child: IconButton(
            tooltip: 'Add row',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
            icon: const Icon(Icons.add_circle_outline_rounded, size: 18, color: kBlue),
            onPressed: _addRow,
          ),
        ),
      ]),
    );
  }

  BoxDecoration get _cellBorder => const BoxDecoration(
    border: Border(left: BorderSide(color: kBorder)),
  );

  Widget _cell(double w, Widget child, {bool first = false}) => Container(
    width: w,
    height: 46,
    alignment: Alignment.centerLeft,
    padding: const EdgeInsets.symmetric(horizontal: 6),
    decoration: first ? null : _cellBorder,
    child: child,
  );

  Widget _tableRow(int index) {
    final row = _rows[index];
    final overStock = row.newProductId != null && row.qty > row.maxQty;
    return Container(
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: kBorder))),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(children: [
        _cell(cIcon, Text('${index + 1}', style: const TextStyle(fontSize: 12, color: kTextMute)), first: true),
        _cell(_itemColW, _itemSearchField(row)),
        _cell(cSerial, _serialButton(row)),
        _cell(cDesc, _cellField(row.descController)),
        _cell(cQty, _cellField(row.qtyController,
            numeric: true,
            color: overStock ? kRed : kTextDark,
            onChanged: (_) => setState(() => _syncDiscAmt(row)))),
        _cell(cUnit, _unitDropdown(row)),
        _cell(cPrice, _cellField(row.priceController,
            numeric: true, hint: '0', onChanged: (_) => setState(() => _syncDiscAmt(row)))),
        _cell(cDiscPct, _cellField(row.discController,
            numeric: true, hint: '0', align: TextAlign.center,
            onChanged: (_) => setState(() => _syncDiscAmt(row)))),
        _cell(cDiscAmt, _cellField(row.discAmtController,
            numeric: true, hint: '0', align: TextAlign.right,
            onChanged: (v) => _onDiscAmountTyped(row, v))),
        _cell(cTaxPct, _taxDropdown(row)),
        _cell(cTaxAmt, Align(
          alignment: Alignment.centerRight,
          child: Text(row.taxAmount == 0 ? '' : row.taxAmount.toStringAsFixed(2),
              style: const TextStyle(fontSize: 12.5, color: kTextSub)),
        )),
        _cell(cAmount, Align(
          alignment: Alignment.centerRight,
          child: Text(row.amount == 0 ? '' : row.amount.toStringAsFixed(2),
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: kTextDark)),
        )),
        _cell(cDelete, IconButton(
          tooltip: 'Remove row',
          icon: const Icon(Icons.delete_outline_rounded, size: 17, color: kTextMute),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
          onPressed: () => _removeRow(row),
        )),
      ]),
    );
  }

  void _onDiscAmountTyped(_ItemRow row, String v) {
    final amt = double.tryParse(v.trim()) ?? 0;
    final g = row.gross;
    setState(() {
      row.discController.text = (g <= 0 || amt <= 0) ? '' : _num(amt / g * 100);
    });
  }

  Widget _cellField(TextEditingController controller,
      {String hint = '',
        bool numeric = false,
        TextAlign align = TextAlign.left,
        Color color = kTextDark,
        ValueChanged<String>? onChanged}) {
    return TextFormField(
      controller: controller,
      textAlign: align,
      keyboardType: numeric ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
      onChanged: onChanged ?? (_) => _recalc(),
      style: TextStyle(fontSize: 12.5, color: color),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(color: kTextMute, fontSize: 12.5),
        isDense: true,
        border: InputBorder.none,
        contentPadding: const EdgeInsets.symmetric(vertical: 6),
      ),
    );
  }

  /// "2/4" button -> one serial per unit; stock serials show as chips.
  Widget _serialButton(_ItemRow row) => SerialNumbersButton(
    dense: true,
    quantity: row.qty.round(),
    serials: row.serials,
    itemName: row.itemController.text.trim(),
    pickFrom: _stockSerialsFor(row),
    onChanged: (list) =>
        setState(() => row.serialController.text = joinSerials(list)),
  );

  Widget _unitDropdown(_ItemRow row) => DropdownButtonHideUnderline(
    child: DropdownButton<String>(
      value: row.unit,
      isDense: true,
      isExpanded: true,
      dropdownColor: Colors.white,
      style: const TextStyle(fontSize: 12.5, color: kTextDark),
      items: _units
          .map((u) => DropdownMenuItem(value: u, child: Text(u, style: const TextStyle(color: kTextDark))))
          .toList(),
      onChanged: (v) => setState(() => row.unit = v ?? 'NONE'),
    ),
  );

  Widget _taxDropdown(_ItemRow row) => DropdownButtonHideUnderline(
    child: DropdownButton<double>(
      value: row.taxPercent,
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
        row.taxPercent = v ?? 0;
        _syncDiscAmt(row);
      }),
    ),
  );

  // ── Item search: New Products with stock (same list as before) ──────
  Widget _itemSearchField(_ItemRow row, {bool boxed = false}) {
    return RawAutocomplete<SellableNewProduct>(
      textEditingController: row.itemController,
      focusNode: row.itemFocus,
      displayStringForOption: (s) => s.product.productName,
      optionsBuilder: (value) {
        final q = value.text.trim().toLowerCase();
        // A product already picked in another row isn't offered twice.
        final usedElsewhere = _rows
            .where((r) => !identical(r, row) && r.newProductId != null)
            .map((r) => r.newProductId)
            .toSet();
        final list = _productSuggestions
            .where((p) => !usedElsewhere.contains(p.product.productId));
        if (q.isEmpty) return list.take(25);
        return list.where((p) =>
        p.product.productName.toLowerCase().contains(q) ||
            p.product.productCode.toLowerCase().contains(q)).take(25);
      },
      onSelected: (sel) {
        final p = sel.product;
        setState(() {
          // Different product -> its own serials have to be picked again.
          if (row.newProductId != p.productId) row.serialController.clear();
          row.newProductId = p.productId;
          row.linkedName = p.productName;
          row.maxQty = sel.remaining;
          // Sale price with the row's tax mode.
          final gst = _taxRates.contains(p.gstRate) ? p.gstRate : 0.0;
          row.taxPercent = gst;
          final price = _priceWithTax ? p.salePriceWithGst : p.salePrice;
          row.priceController.text = price == 0 ? '' : _num(price);
          if (p.saleDiscount > 0 && p.saleDiscountIsPercent) {
            row.discController.text = _num(p.saleDiscount);
          }
          final u = _npUnitToSale[p.unit];
          if (u != null) row.unit = u;
          if (row.qtyController.text.trim().isEmpty) row.qtyController.text = '1';
          _syncDiscAmt(row);
        });
      },
      fieldViewBuilder: (context, controller, focusNode, onSubmit) {
        return TextFormField(
          controller: controller,
          focusNode: focusNode,
          style: const TextStyle(fontSize: 12.5, color: kTextDark),
          onChanged: (v) {
            setState(() {
              if (row.newProductId != null && v.trim() != (row.linkedName ?? '').trim()) {
                row.newProductId = null;
                row.linkedName = null;
                row.maxQty = 0;
              }
            });
          },
          decoration: InputDecoration(
            hintText: 'Search item',
            hintStyle: const TextStyle(color: kTextMute, fontSize: 12.5),
            isDense: true,
            border: InputBorder.none,
            contentPadding: EdgeInsets.symmetric(vertical: boxed ? 9 : 6),
            suffixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
            suffixIcon: row.newProductId != null
                ? Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Text('Stock ${row.maxQty}',
                  style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: row.qty > row.maxQty ? kRed : kGreen)),
            )
                : null,
          ),
        );
      },
      optionsViewBuilder: (context, onSelected, options) {
        return Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 4,
            color: Colors.white,
            borderRadius: BorderRadius.circular(6),
            child: Container(
              width: 330,
              constraints: const BoxConstraints(maxHeight: 280),
              decoration: BoxDecoration(
                border: Border.all(color: kBorder),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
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
                    itemBuilder: (context, i) {
                      final o = options.elementAt(i);
                      return InkWell(
                        onTap: () => onSelected(o),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          child: Row(children: [
                            Expanded(
                              child: Text(o.product.productName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12.5, color: kTextDark, fontWeight: FontWeight.w600)),
                            ),
                            SizedBox(
                              width: 70,
                              child: Text('₹${o.product.salePrice.toStringAsFixed(0)}',
                                  textAlign: TextAlign.right,
                                  style: const TextStyle(fontSize: 12, color: kTextSub)),
                            ),
                            SizedBox(
                              width: 60,
                              child: Text('${o.remaining}',
                                  textAlign: TextAlign.right,
                                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: kGreen)),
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
        );
      },
    );
  }

  // ── Phone layout: one card per item ─────────────────────────────────
  Widget _buildItemCardsList() {
    return Column(children: [
      Row(children: [
        const Text('Items', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: kTextDark)),
        const Spacer(),
        const Text('Price', style: TextStyle(fontSize: 11.5, color: kTextSub)),
        const SizedBox(width: 6),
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
      for (var i = 0; i < _rows.length; i++) _itemCard(i),
    ]);
  }

  Widget _itemCard(int index) {
    final row = _rows[index];
    Widget box(String label, Widget child) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 11, color: kTextMute)),
        const SizedBox(height: 3),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
          decoration: BoxDecoration(color: kHeaderBg, borderRadius: BorderRadius.circular(6)),
          child: child,
        ),
      ],
    );
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: kBorder),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: kHeaderBg, borderRadius: BorderRadius.circular(6)),
            child: Text('${index + 1}',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: kTextSub)),
          ),
          const SizedBox(width: 8),
          Expanded(child: box('Item', _itemSearchField(row, boxed: true))),
          IconButton(
            icon: const Icon(Icons.delete_outline_rounded, size: 18, color: kTextMute),
            onPressed: () => _removeRow(row),
          ),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: box('Serial no.', _serialButton(row))),
          const SizedBox(width: 10),
          Expanded(child: box('Description', _cellField(row.descController))),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
              child: box('Qty', _cellField(row.qtyController,
                  numeric: true,
                  color: row.newProductId != null && row.qty > row.maxQty ? kRed : kTextDark,
                  onChanged: (_) => setState(() => _syncDiscAmt(row))))),
          const SizedBox(width: 10),
          Expanded(child: box('Unit', _unitDropdown(row))),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
              child: box(_priceWithTax ? 'Price/unit (with tax)' : 'Price/unit',
                  _cellField(row.priceController,
                      numeric: true, hint: '0', onChanged: (_) => setState(() => _syncDiscAmt(row))))),
          const SizedBox(width: 10),
          Expanded(
              child: box('Discount %', _cellField(row.discController,
                  numeric: true, hint: '0', onChanged: (_) => setState(() => _syncDiscAmt(row))))),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: box('Tax', _taxDropdown(row))),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Discount / Tax amt', style: TextStyle(fontSize: 11, color: kTextMute)),
              const SizedBox(height: 6),
              Text('₹${row.discAmount.toStringAsFixed(2)}  ·  ₹${row.taxAmount.toStringAsFixed(2)}',
                  style: const TextStyle(fontSize: 12.5, color: kTextSub)),
            ]),
          ),
        ]),
        const SizedBox(height: 10),
        const Divider(height: 1, color: kBorder),
        const SizedBox(height: 8),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          const Text('Amount', style: TextStyle(fontSize: 13, color: kTextSub)),
          Text('₹${row.amount.toStringAsFixed(2)}',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: kTextDark)),
        ]),
      ]),
    );
  }

  // ── ADD ROW ...... TOTAL line ───────────────────────────────────────
  Widget _buildAddRowAndTotal() {
    final addRowBtn = OutlinedButton(
      onPressed: _addRow,
      style: OutlinedButton.styleFrom(
        foregroundColor: kBlue,
        side: const BorderSide(color: kBlue),
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      ),
      child: const Text('ADD ROW', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
    );
    const bold = TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: kTextDark);

    return LayoutBuilder(builder: (context, constraints) {
      if (constraints.maxWidth < 760) {
        return Container(
          decoration: BoxDecoration(border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(8)),
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Align(alignment: Alignment.centerLeft, child: addRowBtn),
            const SizedBox(height: 10),
            _sumLine('Total qty', _num(_totalQty)),
            _sumLine('Total discount', '₹${_totalDisc.toStringAsFixed(2)}'),
            _sumLine('Total tax', '₹${_totalTax.toStringAsFixed(2)}'),
            _sumLine('Total amount', '₹${_itemsAmount.toStringAsFixed(2)}', strong: true),
          ]),
        );
      }
      final width = constraints.maxWidth > _tableWidth ? constraints.maxWidth : _tableWidth;
      final extra = width - _tableWidth; // table grows -> keep columns aligned
      return Container(
        decoration: const BoxDecoration(
          border: Border(
            left: BorderSide(color: kBorder),
            right: BorderSide(color: kBorder),
            bottom: BorderSide(color: kBorder),
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: width - 20,
            child: Row(children: [
              SizedBox(width: cIcon + cItem + extra, child: Align(alignment: Alignment.centerLeft, child: addRowBtn)),
              const SizedBox(width: cSerial + cDesc, child: Text('TOTAL', textAlign: TextAlign.right, style: bold)),
              SizedBox(width: cQty, child: Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Text(_num(_totalQty), style: bold),
              )),
              const SizedBox(width: cUnit + cPrice + cDiscPct),
              SizedBox(width: cDiscAmt, child: Text(_totalDisc.toStringAsFixed(0), textAlign: TextAlign.right, style: bold)),
              const SizedBox(width: cTaxPct),
              SizedBox(width: cTaxAmt, child: Text(_totalTax.toStringAsFixed(0), textAlign: TextAlign.right, style: bold)),
              SizedBox(width: cAmount, child: Text(_itemsAmount.toStringAsFixed(0), textAlign: TextAlign.right,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: kTextDark))),
              const SizedBox(width: cDelete),
            ]),
          ),
        ),
      );
    });
  }

  Widget _sumLine(String label, String value, {bool strong = false}) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
      Text(label,
          style: TextStyle(
              fontSize: strong ? 13.5 : 12.5,
              color: strong ? kTextDark : kTextSub,
              fontWeight: strong ? FontWeight.w700 : FontWeight.w500)),
      Text(value,
          style: TextStyle(
              fontSize: strong ? 15 : 12.5,
              color: kTextDark,
              fontWeight: strong ? FontWeight.w800 : FontWeight.w700)),
    ]),
  );

  // ═══════════════════════════════════════════════════════════════════
  // BOTTOM: Terms / Description (left)  +  Payment & totals (right)
  // ═══════════════════════════════════════════════════════════════════
  Widget _buildBottomSection() {
    return LayoutBuilder(builder: (context, constraints) {
      final isNarrow = constraints.maxWidth < 760;
      final left = _termsColumn(narrow: isNarrow);
      final right = _totalsColumn();
      if (isNarrow) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          right,
          const SizedBox(height: 18),
          left,
        ]);
      }
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 300, child: left),
        const SizedBox(width: 20),
        Expanded(
          child: Align(
            alignment: Alignment.topCenter,
            child: _attachButtons(vertical: true),
          ),
        ),
        const SizedBox(width: 20),
        SizedBox(width: 330, child: right),
      ]);
    });
  }

  Widget _termsColumn({required bool narrow}) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          border: Border.all(color: kBorder),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Terms & Conditions',
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: kTextDark)),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: _termsTitle,
            isExpanded: true,
            dropdownColor: Colors.white,
            style: const TextStyle(fontSize: 13, color: kTextDark),
            decoration: _fieldDecoration(label: 'Title'),
            items: _termsTitles
                .map((t) => DropdownMenuItem(value: t, child: Text(t, style: const TextStyle(color: kTextDark))))
                .toList(),
            onChanged: (v) => setState(() => _termsTitle = v ?? _termsTitle),
          ),
          const SizedBox(height: 10),
          TextFormField(
            controller: _termsNotesController,
            maxLines: 2,
            style: const TextStyle(fontSize: 13, color: kTextDark),
            decoration: _fieldDecoration(label: 'Notes'),
          ),
        ]),
      ),
      // On phones the ADD DESCRIPTION / BANK buttons sit here.
      if (narrow)
        Padding(padding: const EdgeInsets.only(top: 12), child: _attachButtons(vertical: false)),
      if (_showDescriptionField) ...[
        const SizedBox(height: 12),
        TextFormField(
          controller: _descriptionController,
          maxLines: 3,
          style: const TextStyle(fontSize: 13, color: kTextDark),
          decoration: _fieldDecoration(label: 'Description'),
        ),
      ],
      if (_showBankField) ...[
        const SizedBox(height: 12),
        if (paymentModeShowsBank(_paymentMode))
          TextFormField(
            controller: _bankDetailsController,
            maxLines: 5,
            style: const TextStyle(fontSize: 13, color: kTextDark),
            decoration: _fieldDecoration(label: 'Bank details (shown on invoice PDF)'),
          )
        else
          const Text('Cash payment - no bank details will be shown on the invoice.',
              style: TextStyle(fontSize: 12.5, color: kTextSub, fontWeight: FontWeight.w600)),
      ],
      const SizedBox(height: 12),
      _sellerInfo(),
    ]);
  }

  /// Which company this invoice goes out under (from Payment Type).
  Widget _sellerInfo() {
    final acc = paymentAccountFor(_paymentMode);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: kHeaderBg,
        border: Border.all(color: kBorder),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Icon(Icons.business_rounded, size: 18, color: kBlue),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Invoice from (auto, by Payment Type: $_paymentMode)',
                style: const TextStyle(fontSize: 11, color: kTextSub, fontWeight: FontWeight.w600)),
            const SizedBox(height: 3),
            Text(acc.companyName,
                style: const TextStyle(fontSize: 13, color: kTextDark, fontWeight: FontWeight.w800)),
            Text('GSTIN: ${acc.gstin}',
                style: const TextStyle(fontSize: 12, color: kTextDark)),
            Text(acc.companyAddress,
                style: const TextStyle(fontSize: 11.5, color: kTextSub)),
          ]),
        ),
      ]),
    );
  }

  Widget _attachButtons({required bool vertical}) {
    Widget btn(IconData icon, String text, bool active, VoidCallback onTap) => OutlinedButton.icon(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        foregroundColor: active ? kBlue : kTextMute,
        side: BorderSide(color: active ? kBlue : kBorder),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      ),
      icon: Icon(icon, size: 16),
      label: Text(text, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
    );
    final a = btn(Icons.description_outlined, 'ADD DESCRIPTION', _showDescriptionField,
            () => setState(() => _showDescriptionField = !_showDescriptionField));
    final b = btn(Icons.account_balance_outlined, 'ADD BANK DETAILS', _showBankField,
            () => setState(() => _showBankField = !_showBankField));
    if (vertical) {
      return Column(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(width: 190, child: a),
        const SizedBox(height: 10),
        SizedBox(width: 190, child: b),
      ]);
    }
    return Wrap(spacing: 10, runSpacing: 10, children: [a, b]);
  }

  Widget _totalsColumn() {
    const labelStyle = TextStyle(fontSize: 13, color: kTextSub, fontWeight: FontWeight.w500);
    Widget line(String label, Widget field) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(children: [
        Expanded(child: Text(label, style: labelStyle)),
        SizedBox(width: 160, child: field),
      ]),
    );
    final smallPad = const EdgeInsets.symmetric(horizontal: 10, vertical: 9);

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      line(
        'Payment Type',
        DropdownButtonFormField<String>(
          initialValue: _paymentMode,
          isExpanded: true,
          dropdownColor: Colors.white,
          style: const TextStyle(fontSize: 12.5, color: kTextDark),
          decoration: _fieldDecoration(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5)),
          items: kPaymentModes
              .map((m) => DropdownMenuItem(value: m, child: Text(m, overflow: TextOverflow.ellipsis, style: const TextStyle(color: kTextDark))))
              .toList(),
          onChanged: (v) {
            if (v == null) return;
            setState(() {
              _paymentMode = v;
              // Fetch this mode's bank details. Cash -> no bank details.
              _bankDetailsController.text = bankTextForMode(v);
              _showBankField = paymentModeShowsBank(v);
            });
          },
        ),
      ),
      line(
        'Shipping',
        TextFormField(
          controller: _shippingController,
          textAlign: TextAlign.right,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (_) => _recalc(),
          style: const TextStyle(fontSize: 13, color: kTextDark),
          decoration: _fieldDecoration(padding: smallPad),
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(children: [
          SizedBox(
            width: 22,
            height: 22,
            child: Checkbox(
              value: _roundOffEnabled,
              activeColor: kBlue,
              onChanged: (v) => setState(() => _roundOffEnabled = v ?? true),
            ),
          ),
          const SizedBox(width: 8),
          const Text('Round Off', style: labelStyle),
          const Spacer(),
          Container(
            width: 90,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            decoration: BoxDecoration(border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(6)),
            child: Text(_roundOffAmount.toStringAsFixed(2),
                textAlign: TextAlign.right, style: const TextStyle(fontSize: 13, color: kTextDark)),
          ),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(children: [
          const Expanded(
            child: Text('Total', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: kTextDark)),
          ),
          Container(
            width: 160,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            decoration: BoxDecoration(
              color: kHeaderBg,
              border: Border.all(color: kBorder),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text('₹${_grandTotal.toStringAsFixed(2)}',
                textAlign: TextAlign.right,
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: kTextDark)),
          ),
        ]),
      ),
      if (!_isCash)
        line(
          'Received',
          TextFormField(
            controller: _receivedController,
            textAlign: TextAlign.right,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => _recalc(),
            style: const TextStyle(fontSize: 13, color: kTextDark),
            decoration: _fieldDecoration(padding: smallPad),
          ),
        ),
      Row(children: [
        Text(_isCash ? 'Received (Cash)' : 'Balance', style: labelStyle),
        const Spacer(),
        Text(
          _isCash ? '₹${_grandTotal.toStringAsFixed(2)}' : '₹${_balance.toStringAsFixed(2)}',
          style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
              color: _isCash || _balance <= 0.01 ? kGreen : kRed),
        ),
      ]),
    ]);
  }

  // ── Footer: Share ▾ | Save ──────────────────────────────────────────
  Widget _buildFooterBar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: kBorder)),
      ),
      child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
        PopupMenuButton<String>(
          tooltip: 'Share',
          color: Colors.white,
          onSelected: (v) {
            if (v == 'print') _printInvoice();
            if (v == 'pdf') _sharePdf();
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'print', child: Text('Print / Preview', style: TextStyle(color: kTextDark))),
            PopupMenuItem(value: 'pdf', child: Text('Share PDF', style: TextStyle(color: kTextDark))),
          ],
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
            decoration: BoxDecoration(
              border: Border.all(color: kBorder),
              borderRadius: BorderRadius.circular(6),
            ),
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
            onPressed: _isSaving ? null : _saveInvoice,
            style: ElevatedButton.styleFrom(
              backgroundColor: kBlue,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 34),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
            ),
            child: _isSaving
                ? const SizedBox(
                width: 18, height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : Text(_isEditMode ? 'Update' : 'Save',
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
          ),
        ),
      ]),
    );
  }
}