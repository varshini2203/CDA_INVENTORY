// lib/screens/purchases/add_purchase_screen.dart
//
// "Add Purchase" — rebuilt to match the Vyapar desktop "Purchase" bill
// entry screen pixel-for-pixel: workspace tab strip, Party search +
// Phone, Bill Number / Bill Date / State of supply, an itemized table
// (Item / Serial No. / Description / Qty / Unit / Price-per-unit /
// Discount % + Amount / Tax % + Amount / Amount), Terms & Conditions,
// Payment Type, Shipping, Round Off, Total, Upload Bill, Print + Save.
//
// NEW PRODUCTS LINK
//   • Item search lists New Products. Picking one links the row to it.
//   • "Add Products" (button / "+ Add new product" in the search list)
//     opens a Vyapar "Add Item" popup for a brand-new product.
//   • On Save every row goes into New Products with the exact qty
//     (NewProductPurchaseService): linked rows -> qty UP, new rows -> new
//     product created. Sales later reduce it and remove it at 0.

import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:cda_inventory/widgets/common/email_id_field.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image/image.dart' as img;
import 'package:printing/printing.dart';
import 'package:cda_inventory/models/purchase.dart';
import 'package:cda_inventory/models/invoice_line_item.dart';
import 'package:cda_inventory/widgets/common/serial_numbers_dialog.dart';
import 'package:cda_inventory/models/customer_details.dart';
import 'package:cda_inventory/models/new_product.dart';
import 'package:cda_inventory/services/purchase_service.dart';
import 'package:cda_inventory/services/purchase_pdf_service.dart';
import 'package:cda_inventory/services/new_product_service.dart';
import 'package:cda_inventory/services/new_product_purchase_service.dart';
import 'package:cda_inventory/services/current_user_service.dart';
import 'package:cda_inventory/constants/payment_modes.dart';
import 'purchase_add_product_dialog.dart';

// ── One editable row in the item table ────────────────────────────────────
class _ItemRow {
  final String id;
  final TextEditingController itemController = TextEditingController();
  final FocusNode itemFocusNode = FocusNode();
  final TextEditingController serialController = TextEditingController();
  final TextEditingController descController = TextEditingController();
  final TextEditingController qtyController = TextEditingController();
  final TextEditingController priceController = TextEditingController();
  final TextEditingController discPercentController = TextEditingController();
  final TextEditingController discAmountController = TextEditingController();
  String unit;
  double? taxPercent; // null == 'Select'
  String? newProductId; // linked New Product (picked from the list)
  String? linkedName;   // name of that product (link drops if text changes)
  NewProduct? draft;    // details from the "Add Products" popup
  String typed = '';    // last text typed in the item box

  _ItemRow({required this.id, this.unit = 'NONE', this.taxPercent});

  double get qty => double.tryParse(qtyController.text.trim()) ?? 0;
  double get price => double.tryParse(priceController.text.trim()) ?? 0;
  double get gross => qty * price;

  double get discPercent => double.tryParse(discPercentController.text.trim()) ?? 0;
  double get discAmount => gross * (discPercent / 100);
  double get taxable => gross - discAmount;
  double get taxAmount => taxable * ((taxPercent ?? 0) / 100);
  double get amount => taxable + taxAmount;

  bool get isEmpty => itemController.text.trim().isEmpty && qty == 0 && price == 0;

  /// Serial numbers of this row (stored comma-joined in serialController).
  List<String> get serials => splitSerials(serialController.text);

  InvoiceLineItem toLineItem() => InvoiceLineItem(
    id: id,
    description: itemController.text.trim(),
    hsnCode: serials.isEmpty ? null : joinSerials(serials),
    serialNumbers: serials,
    quantity: qty.round(),
    unit: unit,
    unitPrice: price,
    discountPercent: discPercent,
    taxPercent: taxPercent ?? 0,
    newProductId: newProductId,
  );

  void dispose() {
    itemController.dispose();
    itemFocusNode.dispose();
    serialController.dispose();
    descController.dispose();
    qtyController.dispose();
    priceController.dispose();
    discPercentController.dispose();
    discAmountController.dispose();
  }
}

class AddPurchaseScreen extends StatefulWidget {
  final Purchase? purchaseToEdit;
  const AddPurchaseScreen({super.key, this.purchaseToEdit});

  @override
  State<AddPurchaseScreen> createState() => _AddPurchaseScreenState();
}

class _AddPurchaseScreenState extends State<AddPurchaseScreen> {
  final _formKey = GlobalKey<FormState>();

  final _partyNameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _emailController = TextEditingController();
  final _billNumberController = TextEditingController();
  final _shippingController = TextEditingController(text: '0');
  final _termsNotesController = TextEditingController(text: 'Thanks for doing business with us!');
  final _descriptionController = TextEditingController();
  final _roundOffAmountController = TextEditingController(text: '0');
  final _totalOverrideController = TextEditingController();

  DateTime _billDate = DateTime.now();
  String _stateOfSupply = 'Tamil Nadu';
  String _paymentType = kDefaultPaymentMode;
  String _termsTitle = 'Purchase Bill';
  bool _roundOffEnabled = true;
  bool _showDescriptionField = false;

  // Raw value stored/filtered on ('Branch 1' / 'Branch 2')
  static const List<String> _branchOptions = ['Branch 1', 'Branch 2'];
  static const Map<String, String> _branchLabels = {
    'Branch 1': 'CDA Admin',
    'Branch 2': 'CDA Ops',
  };
  String _selectedBranch = _branchOptions.first;

  final List<_ItemRow> _rows = [];
  int _rowSeq = 0;

  bool _isSaving = false;
  bool get _isEditMode => widget.purchaseToEdit != null;

  // ── New Products, loaded once for the item-search Autocomplete ──────
  List<NewProduct> _products = [];

  Future<void> _loadProducts() async {
    try {
      final products = await NewProductService.getNewProducts(forceRefresh: true);
      if (!mounted) return;
      setState(() => _products = products);
    } catch (_) {
      // Silent — the item field just won't show suggestions if this fails.
    }
  }

  // Sentinel option = "+ Add new product" entry at the top of the list.
  static final NewProduct _addNewOption = NewProduct(
    productId: '__add_new__',
    productName: '',
    vendorName: '',
    purchaseDate: DateTime(2000),
    branch: '',
    addedBy: '',
  );

  static const Map<String, String> _npUnitToPurchase = {
    'Pcs': 'PCS', 'Set': 'SET', 'Box': 'BOX', 'Kg': 'KG', 'Gram': 'GM',
    'Meter': 'METER', 'Litre': 'LITRE',
  };

  /// Fills the row from a New Product picked in the search list.
  void _applyProductToRow(_ItemRow row, NewProduct p) {
    row.itemController.text = p.productName;
    row.newProductId = p.productId;
    row.linkedName = p.productName;
    row.draft = null;
    final price = p.purchaseCost > 0 ? p.purchaseCost : p.salePrice;
    row.priceController.text = price == 0 ? '' : price.toString();
    if (_taxRates.contains(p.gstRate)) row.taxPercent = p.gstRate;
    final u = _npUnitToPurchase[p.unit];
    if (u != null) row.unit = u;
    if (p.itemHsn.isNotEmpty && row.serialController.text.trim().isEmpty) {
      row.serialController.text = p.itemHsn;
    }
    if (row.qtyController.text.trim().isEmpty) row.qtyController.text = '1';
    _recalc();
  }

  /// Puts a product from the "Add Products" popup into a row
  /// ([target] row, else the first empty row, else a new row).
  void _addEntryToBill(PurchaseProductEntry e, {_ItemRow? target}) {
    _ItemRow? row = target;
    if (row == null) {
      for (final r in _rows) {
        if (r.isEmpty) {
          row = r;
          break;
        }
      }
    }
    if (row == null) {
      _addRow();
      row = _rows.last;
    }
    row.itemController.text = e.draft.productName;
    row.newProductId = null;
    row.linkedName = null;
    row.draft = e.draft;
    row.qtyController.text = e.qty.toString();
    row.priceController.text = e.purchasePrice == 0 ? '' : e.purchasePrice.toString();
    row.taxPercent = _taxRates.contains(e.taxPercent) ? e.taxPercent : null;
    row.unit = _units.contains(e.purchaseUnit) ? e.purchaseUnit : 'NONE';
    if (e.draft.itemHsn.isNotEmpty) row.serialController.text = e.draft.itemHsn;
    _recalc();
  }

  Future<void> _openAddProducts({_ItemRow? target, String initialName = ''}) async {
    bool first = true;
    await PurchaseAddProductDialog.show(
      context,
      branchLabel: NewProductPurchaseService.branchLabel(_selectedBranch),
      initialName: initialName,
      onAdd: (entry) {
        // The first product goes into the row that opened the popup;
        // "Save & New" products go into the next empty / new rows.
        _addEntryToBill(entry, target: first ? target : null);
        first = false;
      },
    );
  }

  /// Small tag under the item name: linked / new product.
  Widget _rowLinkTag(_ItemRow row) {
    if (row.itemController.text.trim().isEmpty) return const SizedBox.shrink();
    final linked = row.newProductId != null;
    final isDraft = row.draft != null;
    final text = linked
        ? 'New Products · stock +qty'
        : isDraft
        ? 'New product (Add Products)'
        : 'New item · will be added';
    final color = linked ? kGreen : kBlue;
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Text(text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 9.5, color: color, fontWeight: FontWeight.w600)),
    );
  }

  // ── Uploaded/scanned bill image (stored as Base64 in Firestore, same
  //    pattern as BillsService — no Firebase Storage/Blaze plan needed) ──
  Uint8List? _newBillImageBytes;
  String? _existingBillImageBase64;
  bool get _hasBillImage => _newBillImageBytes != null || (_existingBillImageBase64 ?? '').isNotEmpty;

  static const List<String> _units = [
    'NONE', 'PCS', 'BOX', 'KG', 'GM', 'LITRE', 'ML', 'DOZEN', 'PACK', 'METER', 'SET',
  ];

  static const List<double> _taxRates = [0, 5, 12, 18, 28];

  static const List<String> _indianStates = [
    'Andhra Pradesh', 'Arunachal Pradesh', 'Assam', 'Bihar', 'Chhattisgarh',
    'Goa', 'Gujarat', 'Haryana', 'Himachal Pradesh', 'Jharkhand', 'Karnataka',
    'Kerala', 'Madhya Pradesh', 'Maharashtra', 'Manipur', 'Meghalaya',
    'Mizoram', 'Nagaland', 'Odisha', 'Punjab', 'Rajasthan', 'Sikkim',
    'Tamil Nadu', 'Telangana', 'Tripura', 'Uttar Pradesh', 'Uttarakhand',
    'West Bengal', 'Delhi',
  ];

  // ── Vyapar-style light theme tokens ─────────────────────────────────
  static const Color kBg        = Color(0xFFF4F6F9);
  static const Color kTabBar    = Color(0xFFECEEF1);
  static const Color kNavy      = Color(0xFF0A1628);
  static const Color kRed       = Color(0xFFE94D5F);
  static const Color kBlue      = Color(0xFF2F6FE4);
  static const Color kGreen     = Color(0xFF00B894);
  static const Color kBorder    = Color(0xFFE3E7EE);
  static const Color kHeaderBg  = Color(0xFFF7F9FC);
  static const Color kTextDark  = Color(0xFF1F2937);
  static const Color kTextSub   = Color(0xFF6B7280);
  static const Color kTextMute  = Color(0xFF9CA3AF);

  @override
  void initState() {
    super.initState();
    _loadProducts();
    if (_isEditMode) {
      final p = widget.purchaseToEdit!;
      _partyNameController.text = p.displayVendorName;
      _phoneController.text = p.partyPhone ?? p.party?.phone ?? '';
      _emailController.text = p.party?.email ?? '';
      _billNumberController.text = p.invoiceNumber;
      _shippingController.text = p.shipping.toStringAsFixed(0);
      _termsNotesController.text = p.termsNotes ?? '';
      _termsTitle = p.termsTitle;
      _paymentType = resolvePaymentMode(p.paymentType);
      _stateOfSupply = p.stateOfSupply;
      _roundOffEnabled = p.roundOffEnabled;
      _selectedBranch = p.branch.isNotEmpty ? p.branch : _branchOptions.first;
      _descriptionController.text = p.description ?? '';
      _showDescriptionField = (p.description ?? '').isNotEmpty;
      _existingBillImageBase64 = p.imageUrl;
      for (final li in p.lineItems) {
        final row = _ItemRow(id: li.id, unit: li.unit, taxPercent: li.taxPercent)
          ..newProductId = li.newProductId
          ..linkedName = li.newProductId != null ? li.description : null;
        row.itemController.text = li.description;
        row.serialController.text = joinSerials(li.serialNumbers);
        row.qtyController.text = li.quantity.toString();
        row.priceController.text = li.unitPrice.toString();
        row.discPercentController.text = li.discountPercent.toString();
        _rows.add(row);
      }
      if (_rows.isEmpty && p.productName.isNotEmpty) {
        final row = _ItemRow(id: 'row_${_rowSeq++}');
        row.itemController.text = p.productName;
        row.qtyController.text = p.quantity.toString();
        row.priceController.text = p.cost.toString();
        _rows.add(row);
      }
    } else {
      _autoGenerateBillNumber();
    }
    while (_rows.length < 2) {
      _addRow();
    }
    for (final r in _rows) {
      r.qtyController.addListener(_recalc);
      r.priceController.addListener(_recalc);
      r.discPercentController.addListener(_recalc);
    }
  }

  // ── Auto-fill the Bill Number field for a brand-new purchase ─────────────
  // Suggests the next sequential number (e.g. "PB-0001") based on existing
  // purchase bills. Runs after the first frame so it never blocks opening
  // the form; the field stays editable if the user wants to type their own.
  Future<void> _autoGenerateBillNumber() async {
    try {
      final next = await PurchaseService.suggestNextBillNumber();
      if (!mounted) return;
      if (_billNumberController.text.trim().isNotEmpty) return;
      setState(() => _billNumberController.text = next);
    } catch (_) {
      // Silently ignore — user can still type a bill number manually.
    }
  }

  @override
  void dispose() {
    _partyNameController.dispose();
    _phoneController.dispose();
    _emailController.dispose();
    _billNumberController.dispose();
    _shippingController.dispose();
    _termsNotesController.dispose();
    _descriptionController.dispose();
    _roundOffAmountController.dispose();
    _totalOverrideController.dispose();
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  void _recalc() => setState(() {});

  void _addRow() {
    final row = _ItemRow(id: 'row_${_rowSeq++}');
    row.qtyController.addListener(_recalc);
    row.priceController.addListener(_recalc);
    row.discPercentController.addListener(_recalc);
    setState(() => _rows.add(row));
  }

  void _removeRow(int index) {
    setState(() {
      _rows[index].dispose();
      _rows.removeAt(index);
    });
  }

  // ── Totals ───────────────────────────────────────────────────────────
  double get _totalQty => _rows.fold(0.0, (s, r) => s + r.qty);
  double get _totalDiscountAmount => _rows.fold(0.0, (s, r) => s + r.discAmount);
  double get _totalTaxAmount => _rows.fold(0.0, (s, r) => s + r.taxAmount);
  double get _totalAmount => _rows.fold(0.0, (s, r) => s + r.amount);

  double get _shipping => double.tryParse(_shippingController.text.trim()) ?? 0;
  double get _preRoundTotal => _totalAmount + _shipping;
  double get _roundOff =>
      _roundOffEnabled ? (_preRoundTotal.roundToDouble() - _preRoundTotal) : 0.0;
  double get _grandTotal => _preRoundTotal + _roundOff;

  String _fmtDate(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  String _fmtDateStore(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';

  Future<void> _pickBillDate() async {
    // Date is stamped automatically — not editable.
  }

  // ── Upload Bill / Add Image ─────────────────────────────────────────
  Future<void> _pickBillImage() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey.shade300,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 8),
            ListTile(
              leading: const Icon(Icons.camera_alt_rounded, color: kBlue),
              title: const Text('Scan with Camera',
                  style: TextStyle(color: kTextDark, fontWeight: FontWeight.w600)),
              onTap: () => Navigator.pop(ctx, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_rounded, color: kBlue),
              title: const Text('Choose from Gallery',
                  style: TextStyle(color: kTextDark, fontWeight: FontWeight.w600)),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;

    final picker = ImagePicker();
    final picked = await picker.pickImage(source: source, imageQuality: 85);
    if (picked == null) return;

    // readAsBytes() works identically on Web, mobile, and desktop.
    final bytes = await picked.readAsBytes();
    if (!mounted) return;

    // image_picker's `imageQuality` is ignored on Flutter Web, so a photo
    // straight from a phone/desktop camera can be several MB. Encoding
    // that to Base64 on every save/print freezes the UI (Dart runs on the
    // single browser thread on Web) and can exceed Firestore's 1MB
    // document cap outright. Downscale/recompress once here, same
    // approach already used by BillsService for bill photos.
    final compressed = _compressBillImage(bytes);

    setState(() {
      _newBillImageBytes = compressed;
      _existingBillImageBase64 = null; // replaced by the new capture
    });
    _showSnack('Bill image attached');
  }

  // Firestore caps a document at 1,048,487 bytes and Base64 inflates raw
  // bytes by ~33%, so target well under that (500KB raw → ~667KB Base64)
  // to leave headroom for the rest of the purchase document's fields.
  static const int _maxRawImageBytes = 500000;
  static const int _maxImageDimension = 1600;

  static Uint8List _compressBillImage(Uint8List bytes) {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      // Not a decodable image — return as-is and let Firestore reject it
      // if it's really too big, rather than silently corrupting the bytes.
      return bytes;
    }

    img.Image working = decoded;
    if (working.width > _maxImageDimension || working.height > _maxImageDimension) {
      working = img.copyResize(
        working,
        width: working.width >= working.height ? _maxImageDimension : null,
        height: working.height > working.width ? _maxImageDimension : null,
      );
    }

    var quality = 85;
    Uint8List out = Uint8List.fromList(img.encodeJpg(working, quality: quality));

    while (out.length > _maxRawImageBytes && quality > 30) {
      quality -= 10;
      out = Uint8List.fromList(img.encodeJpg(working, quality: quality));
    }
    while (out.length > _maxRawImageBytes && working.width > 400 && working.height > 400) {
      working = img.copyResize(working, width: (working.width * 0.8).round());
      out = Uint8List.fromList(img.encodeJpg(working, quality: quality));
    }

    return out;
  }

  void _removeBillImage() {
    setState(() {
      _newBillImageBytes = null;
      _existingBillImageBase64 = null;
    });
  }

  // ── Build a Purchase object from the current form state. Used by both
  //    _save() (persist) and _printPreview() (live preview of unsaved
  //    changes) so the two never drift out of sync. ──────────────────
  Purchase _buildDraftPurchase(List<_ItemRow> validRows) {
    final totalQty = validRows.fold(0, (s, r) => s + r.qty.round());
    final avgCost = totalQty > 0 ? _grandTotal / totalQty : _grandTotal;
    final billImageBase64 = _newBillImageBytes != null
        ? base64Encode(_newBillImageBytes!)
        : _existingBillImageBase64;

    return Purchase(
      id: widget.purchaseToEdit?.id,
      productName: validRows.length == 1 ? validRows.first.itemController.text.trim() : '${validRows.length} items',
      vendorName: _partyNameController.text.trim(),
      quantity: totalQty,
      cost: avgCost,
      invoiceNumber: _billNumberController.text.trim(),
      branch: _selectedBranch,
      purchaseDate: _fmtDateStore(_billDate),
      addedBy: widget.purchaseToEdit?.addedBy ?? CurrentUserService.nameSync,
      createdAt: widget.purchaseToEdit?.createdAt ?? DateTime.now(),
      lineItems: validRows.map((r) => r.toLineItem()).toList(),
      party: CustomerDetails(
        name: _partyNameController.text.trim(),
        phone: _phoneController.text.trim().isEmpty ? null : _phoneController.text.trim(),
        email: EmailIdField.value(_emailController),
        placeOfSupply: _stateOfSupply,
      ),
      partyPhone: _phoneController.text.trim().isEmpty ? null : _phoneController.text.trim(),
      stateOfSupply: _stateOfSupply,
      paymentType: _paymentType,
      shipping: _shipping,
      roundOffEnabled: _roundOffEnabled,
      termsTitle: _termsTitle,
      termsNotes: _termsNotesController.text.trim(),
      description: _descriptionController.text.trim().isEmpty ? null : _descriptionController.text.trim(),
      imageUrl: billImageBase64,
    );
  }

  Future<void> _save() async {
    final validRows = _rows.where((r) => !r.isEmpty).toList();
    if (validRows.isEmpty) {
      _showSnack('Add at least one item', isError: true);
      return;
    }
    if (_partyNameController.text.trim().isEmpty) {
      _showSnack('Party name is required', isError: true);
      return;
    }
    final emailErr = EmailIdField.problem(_emailController.text);
    if (emailErr != null) {
      _showSnack(emailErr, isError: true);
      return;
    }

    for (final r in validRows) {
      if (r.itemController.text.trim().isEmpty) {
        _showSnack('Item name missing in a row', isError: true);
        return;
      }
      if (r.qty <= 0) {
        _showSnack('"${r.itemController.text.trim()}" – enter qty', isError: true);
        return;
      }
    }

    for (final r in validRows) {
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
    }

    setState(() => _isSaving = true);
    try {
      final purchase = _buildDraftPurchase(validRows);

      // Edit -> update the same document (was creating a duplicate before).
      final result = _isEditMode
          ? await PurchaseService.updatePurchase(purchase)
          : await PurchaseService.addPurchase(purchase);
      if (!mounted) return;
      if (result['success'] != true) {
        _showSnack(result['message'] ?? 'Something went wrong', isError: true);
        return;
      }

      // Stock IN -> New Products (exact qty per row).
      final id = (result['id'] ?? purchase.id)?.toString();
      if (id != null && id.isNotEmpty) {
        final drafts = <String, NewProduct>{
          for (final r in validRows)
            if (r.draft != null && r.newProductId == null) r.id: r.draft!,
        };
        try {
          final linked = await NewProductPurchaseService.recordPurchase(
            purchase.copyWith(id: id),
            drafts: drafts,
          );
          await PurchaseService.updateLineItems(id, linked);
        } catch (e) {
          if (mounted) {
            _showSnack('Purchase saved, but New Products stock update failed: $e', isError: true);
            await Future.delayed(const Duration(milliseconds: 1200));
          }
        }
      }
      if (!mounted) return;
      _showSnack('Purchase saved · ${validRows.length} item(s) stocked in New Products');
      await Future.delayed(const Duration(milliseconds: 500));
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      _showSnack('Failed to save: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _printPreview() async {
    final validRows = _rows.where((r) => !r.isEmpty).toList();
    if (validRows.isEmpty) {
      _showSnack('Add at least one item to preview', isError: true);
      return;
    }
    final draft = _buildDraftPurchase(validRows);
    await Printing.layoutPdf(onLayout: (format) => PurchasePdfService.generate(draft));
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

  // ═══════════════════════════════════════════════════════════════════
  // BUILD
  // ═══════════════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(
        backgroundColor: kNavy,
        foregroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_rounded, size: 20),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(_isEditMode ? 'Edit Purchase' : 'Add Purchase',
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
      ),
      body: SafeArea(
        // Force a light text/icon theme locally so this Vyapar-style light
        // card UI stays legible even when the app's ambient Theme is dark
        // (which was making unstyled Text/TextFormField/Dropdown labels
        // render white-on-white). Dropdown *menu popups* additionally need
        // an explicit `dropdownColor` per-widget — see each Dropdown below.
        child: Theme(
          data: Theme.of(context).copyWith(
            brightness: Brightness.light,
            colorScheme: Theme.of(context).colorScheme.copyWith(
              brightness: Brightness.light,
              onSurface: kTextDark,
              surface: Colors.white,
            ),
            textTheme: Theme.of(context).textTheme.apply(
              bodyColor: kTextDark,
              displayColor: kTextDark,
            ),
            iconTheme: const IconThemeData(color: kTextSub),
            canvasColor: Colors.white,
            inputDecorationTheme: const InputDecorationTheme(
              hintStyle: TextStyle(color: kTextMute),
            ),
          ),
          child: Column(
            children: [
              _buildTabStrip(),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 18, 24, 24),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          const Text('Purchase',
                              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: kTextDark)),
                          const Spacer(),
                          ElevatedButton.icon(
                            onPressed: () => _openAddProducts(),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: kBlue,
                              foregroundColor: Colors.white,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                            ),
                            icon: const Icon(Icons.add_box_outlined, size: 18),
                            label: const Text('Add Products', style: TextStyle(fontWeight: FontWeight.w700)),
                          ),
                        ]),
                        const SizedBox(height: 18),
                        _buildPartyAndBillRow(),
                        const SizedBox(height: 22),
                        _buildItemTable(),
                        const SizedBox(height: 8),
                        _buildAddRowAndTotal(),
                        const SizedBox(height: 22),
                        _buildBottomSection(),
                        const SizedBox(height: 22),
                        _buildFooterBar(),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── Workspace tab strip: "Purchase #1  ×  ⊕ … ⚙ ⓧ" ───────────────────
  Widget _buildTabStrip() {
    return Container(
      height: 44,
      color: kTabBar,
      child: Row(children: [
        Container(
          margin: const EdgeInsets.only(left: 8, top: 6, bottom: 0),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(8)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(_isEditMode ? 'Edit Purchase' : 'Purchase #1',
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
          child: InkWell(
            onTap: () {},
            child: const Icon(Icons.add_circle, size: 20, color: kBlue),
          ),
        ),
        const Spacer(),
        IconButton(
          tooltip: 'Save layout',
          icon: const Icon(Icons.dashboard_customize_outlined, size: 18, color: kTextSub),
          onPressed: () {},
        ),
        IconButton(
          tooltip: 'Settings',
          icon: const Icon(Icons.settings_outlined, size: 18, color: kTextSub),
          onPressed: () {},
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

  InputDecoration _fieldDecoration({String? hint, EdgeInsets? padding}) => InputDecoration(
    hintText: hint,
    hintStyle: const TextStyle(color: kTextMute, fontSize: 13),
    isDense: true,
    contentPadding: padding ?? const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: kBorder)),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: kBorder)),
    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: kBlue)),
    filled: true,
    fillColor: Colors.white,
  );

  Widget _label(String text, {bool required = false}) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: RichText(
      text: TextSpan(
        text: text,
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: kTextSub),
        children: required ? const [TextSpan(text: ' *', style: TextStyle(color: kRed))] : null,
      ),
    ),
  );

  // ── Party search / phone  +  Bill No. / Bill Date / State of supply ────
  Widget _buildPartyAndBillRow() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < 700;
        if (isNarrow) {
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _label('Party name', required: true),
            TextFormField(
              controller: _partyNameController,
              style: const TextStyle(color: kTextDark, fontSize: 13),
              decoration: _fieldDecoration(hint: 'Search by Name/Phone *').copyWith(
                suffixIcon: const Icon(Icons.keyboard_arrow_down_rounded, color: kTextMute, size: 20),
              ),
              validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
            ),
            const SizedBox(height: 12),
            _label('Email ID'),
            EmailIdField(controller: _emailController, decoration: _fieldDecoration(hint: 'Email ID')),
            const SizedBox(height: 12),
            _label('Phone number'),
            TextFormField(
              controller: _phoneController,
              keyboardType: TextInputType.phone,
              style: const TextStyle(color: kTextDark, fontSize: 13),
              decoration: _fieldDecoration(hint: 'Phone No.'),
            ),
            const SizedBox(height: 12),
            _label('Bill Number'),
            TextFormField(
              controller: _billNumberController,
              style: const TextStyle(color: kTextDark, fontSize: 13),
              decoration: _fieldDecoration(hint: 'Bill number'),
            ),
            const SizedBox(height: 12),
            _label('Bill Date'),
            InkWell(
              onTap: _pickBillDate,
              child: InputDecorator(
                decoration: _fieldDecoration(),
                child: Row(children: [
                  Text(_fmtDate(_billDate), style: const TextStyle(fontSize: 13, color: kTextDark)),
                  const Spacer(),
                  const Icon(Icons.calendar_today_rounded, size: 15, color: kTextMute),
                ]),
              ),
            ),
            const SizedBox(height: 12),
            _label('State of supply'),
            DropdownButtonFormField<String>(
              initialValue: _stateOfSupply,
              isExpanded: true,
              dropdownColor: Colors.white,
              style: const TextStyle(fontSize: 13, color: kTextDark),
              decoration: _fieldDecoration(),
              items: _indianStates
                  .map((s) => DropdownMenuItem(value: s, child: Text(s, style: const TextStyle(fontSize: 13, color: kTextDark), overflow: TextOverflow.ellipsis)))
                  .toList(),
              onChanged: (v) => setState(() => _stateOfSupply = v ?? _stateOfSupply),
            ),
            const SizedBox(height: 12),
            _label('Firm / Branch'),
            DropdownButtonFormField<String>(
              initialValue: _selectedBranch,
              isExpanded: true,
              dropdownColor: Colors.white,
              style: const TextStyle(fontSize: 13, color: kTextDark),
              decoration: _fieldDecoration(),
              items: _branchOptions
                  .map((b) => DropdownMenuItem(value: b, child: Text(_branchLabels[b] ?? b, style: const TextStyle(fontSize: 13, color: kTextDark))))
                  .toList(),
              onChanged: (v) => setState(() => _selectedBranch = v ?? _selectedBranch),
            ),
          ]);
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 3,
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  flex: 2,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    TextFormField(
                      controller: _partyNameController,
                      style: const TextStyle(color: kTextDark, fontSize: 13),
                      decoration: _fieldDecoration(hint: 'Search by Name/Phone *').copyWith(
                        suffixIcon: const Icon(Icons.keyboard_arrow_down_rounded, color: kTextMute, size: 20),
                      ),
                      validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
                    ),
                    const SizedBox(height: 8),
                    EmailIdField(controller: _emailController, decoration: _fieldDecoration(hint: 'Email ID')),
                  ]),
                ),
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
            ),
            const SizedBox(width: 24),
            Expanded(
              flex: 3,
              child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                _metaRow('Bill Number', ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 200),
                  child: TextFormField(
                    controller: _billNumberController,
                    textAlign: TextAlign.right,
                    style: const TextStyle(color: kTextDark, fontSize: 13),
                    decoration: _fieldDecoration(hint: 'Bill number', padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8)),
                  ),
                )),
                const SizedBox(height: 8),
                _metaRow('Bill Date', ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 200),
                  child: InkWell(
                    onTap: _pickBillDate,
                    child: InputDecorator(
                      decoration: _fieldDecoration(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8)),
                      child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                        Text(_fmtDate(_billDate), style: const TextStyle(fontSize: 13, color: kTextDark)),
                        const SizedBox(width: 6),
                        const Icon(Icons.calendar_today_rounded, size: 15, color: kTextMute),
                      ]),
                    ),
                  ),
                )),
                const SizedBox(height: 8),
                _metaRow('State of supply', ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 200),
                  child: DropdownButtonFormField<String>(
                    initialValue: _stateOfSupply,
                    isExpanded: true,
                    dropdownColor: Colors.white,
                    style: const TextStyle(fontSize: 12.5, color: kTextDark),
                    decoration: _fieldDecoration(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4)),
                    items: _indianStates
                        .map((s) => DropdownMenuItem(value: s, child: Text(s, style: const TextStyle(fontSize: 12.5, color: kTextDark), overflow: TextOverflow.ellipsis)))
                        .toList(),
                    onChanged: (v) => setState(() => _stateOfSupply = v ?? _stateOfSupply),
                  ),
                )),
                const SizedBox(height: 8),
                _metaRow('Firm / Branch', ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 200),
                  child: DropdownButtonFormField<String>(
                    initialValue: _selectedBranch,
                    isExpanded: true,
                    dropdownColor: Colors.white,
                    style: const TextStyle(fontSize: 12.5, color: kTextDark),
                    decoration: _fieldDecoration(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4)),
                    items: _branchOptions
                        .map((b) => DropdownMenuItem(value: b, child: Text(_branchLabels[b] ?? b, style: const TextStyle(fontSize: 12.5, color: kTextDark))))
                        .toList(),
                    onChanged: (v) => setState(() => _selectedBranch = v ?? _selectedBranch),
                  ),
                )),
              ]),
            ),
          ],
        );
      },
    );
  }

  Widget _metaRow(String label, Widget field) {
    return Row(mainAxisAlignment: MainAxisAlignment.end, children: [
      Text(label, style: const TextStyle(fontSize: 12.5, color: kTextSub, fontWeight: FontWeight.w500)),
      const SizedBox(width: 14),
      Flexible(child: field),
    ]);
  }

  // ── Item table ───────────────────────────────────────────────────────
  static const double cIcon    = 34;
  static const double cItem    = 220;
  static const double cSerial  = 110;
  static const double cDesc    = 130;
  static const double cQty     = 70;
  static const double cUnit    = 90;
  static const double cPrice   = 120;
  static const double cDiscPct = 64;
  static const double cDiscAmt = 90;
  static const double cTaxPct  = 92;
  static const double cTaxAmt  = 90;
  static const double cAmount  = 110;
  static const double cDelete  = 34;
  static const double kRowHPad = 10; // horizontal padding used inside header/row/footer containers

  double get _tableWidth =>
      cIcon + cItem + cSerial + cDesc + cQty + cUnit + cPrice + cDiscPct + cDiscAmt + cTaxPct + cTaxAmt + cAmount + cDelete + (kRowHPad * 2);

  Widget _buildItemTable() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < 700;
        if (isNarrow) return _buildItemCardsList();
        return Container(
          decoration: BoxDecoration(border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(4)),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: _tableWidth,
              child: Column(children: [
                _tableHeader(),
                ...List.generate(_rows.length, (i) => _tableRow(i)),
              ]),
            ),
          ),
        );
      },
    );
  }

  // ── Phone-friendly stacked card per item (replaces the wide table) ──────
  Widget _buildItemCardsList() {
    return Column(
      children: List.generate(_rows.length, (i) => _itemCard(i)),
    );
  }

  Widget _itemCard(int index) {
    final row = _rows[index];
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
            width: 22, height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: kHeaderBg, borderRadius: BorderRadius.circular(6)),
            child: Text('${index + 1}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: kTextSub)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Item', style: TextStyle(fontSize: 11, color: kTextMute)),
              const SizedBox(height: 3),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(color: kHeaderBg, borderRadius: BorderRadius.circular(6)),
                child: _itemSearchField(row),
              ),
              _rowLinkTag(row),
            ]),
          ),
          IconButton(
            icon: const Icon(Icons.close_rounded, size: 18, color: kTextMute),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
            onPressed: () => _removeRow(index),
          ),
        ]),
        const SizedBox(height: 8),
        _cardField(row.descController, hint: '—', label: 'Description'),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: _cardField(row.qtyController, hint: '0', label: 'Qty', numeric: true)),
          const SizedBox(width: 10),
          Expanded(
            child: _cardDropdownWrap(
              label: 'Unit',
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: row.unit,
                  isDense: true,
                  isExpanded: true,
                  dropdownColor: Colors.white,
                  style: const TextStyle(fontSize: 13, color: kTextDark),
                  items: _units.map((u) => DropdownMenuItem(value: u, child: Text(u, style: const TextStyle(color: kTextDark)))).toList(),
                  onChanged: (v) => setState(() => row.unit = v ?? 'NONE'),
                ),
              ),
            ),
          ),
        ]),
        const SizedBox(height: 8),
        // One serial per unit, typed right here.
        SerialNumbersTable(
          key: ValueKey('sn|${row.id}'),
          quantity: row.qty.round(),
          initial: row.serials,
          compact: true,
          maxTableHeight: 240,
          title: 'Serial Numbers',
          onChanged: (list) =>
              setState(() => row.serialController.text = joinSerials(list)),
        ),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: _cardField(row.priceController, hint: '0', label: 'Price/unit', numeric: true)),
          const SizedBox(width: 10),
          Expanded(child: _cardField(row.discPercentController, hint: '0', label: 'Discount %', numeric: true)),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: _cardDropdownWrap(
              label: 'Tax',
              child: DropdownButtonHideUnderline(
                child: DropdownButton<double?>(
                  value: row.taxPercent,
                  isDense: true,
                  isExpanded: true,
                  dropdownColor: Colors.white,
                  hint: const Text('Select', style: TextStyle(fontSize: 12.5, color: kTextMute)),
                  style: const TextStyle(fontSize: 13, color: kTextDark),
                  items: _taxRates.map((t) => DropdownMenuItem(value: t, child: Text('GST $t%', style: const TextStyle(color: kTextDark)))).toList(),
                  onChanged: (v) => setState(() => row.taxPercent = v),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Discount amt / Tax amt', style: TextStyle(fontSize: 11, color: kTextMute)),
              const SizedBox(height: 4),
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

  Widget _cardField(TextEditingController controller, {required String hint, required String label, bool numeric = false}) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(fontSize: 11, color: kTextMute)),
      const SizedBox(height: 3),
      TextFormField(
        controller: controller,
        keyboardType: numeric ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
        style: const TextStyle(fontSize: 13.5, color: kTextDark),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: const TextStyle(color: kTextMute, fontSize: 13.5),
          isDense: true,
          filled: true,
          fillColor: kHeaderBg,
          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide.none),
        ),
      ),
    ]);
  }

  Widget _cardDropdownWrap({required String label, required Widget child}) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(fontSize: 11, color: kTextMute)),
      const SizedBox(height: 3),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        decoration: BoxDecoration(color: kHeaderBg, borderRadius: BorderRadius.circular(6)),
        child: child,
      ),
    ]);
  }

  Widget _th(double w, String text, {TextAlign align = TextAlign.left}) => SizedBox(
    width: w,
    child: Text(text,
        textAlign: align,
        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: kTextSub, letterSpacing: 0.2)),
  );

  Widget _tableHeader() {
    return Container(
      color: kHeaderBg,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      child: Column(children: [
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          const SizedBox(width: cIcon, child: Icon(Icons.view_list_rounded, size: 16, color: kTextMute)),
          _th(cItem, 'ITEM'),
          _th(cSerial, 'SERIAL NO.'),
          _th(cDesc, 'DESCRIPTION'),
          _th(cQty, 'QTY'),
          _th(cUnit, 'UNIT'),
          SizedBox(
            width: cPrice,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: const [
              Text('PRICE/UNIT', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: kTextSub)),
              Text('Without Tax', style: TextStyle(fontSize: 10, color: kTextMute)),
            ]),
          ),
          SizedBox(
            width: cDiscPct + cDiscAmt,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('DISCOUNT', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: kTextSub)),
              Row(children: [
                SizedBox(width: cDiscPct, child: const Text('%', style: TextStyle(fontSize: 10, color: kTextMute))),
                SizedBox(width: cDiscAmt, child: const Text('AMOUNT', textAlign: TextAlign.right, style: TextStyle(fontSize: 10, color: kTextMute))),
              ]),
            ]),
          ),
          SizedBox(
            width: cTaxPct + cTaxAmt,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('TAX', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: kTextSub)),
              Row(children: [
                SizedBox(width: cTaxPct, child: const Text('%', style: TextStyle(fontSize: 10, color: kTextMute))),
                SizedBox(width: cTaxAmt, child: const Text('AMOUNT', textAlign: TextAlign.right, style: TextStyle(fontSize: 10, color: kTextMute))),
              ]),
            ]),
          ),
          _th(cAmount, 'AMOUNT', align: TextAlign.right),
          SizedBox(width: cDelete, child: const Icon(Icons.add_circle_outline_rounded, size: 16, color: kTextMute)),
        ]),
      ]),
    );
  }

  Widget _tableRow(int index) {
    final row = _rows[index];
    return Container(
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: kBorder))),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        SizedBox(
          width: cIcon,
          child: Text('${index + 1}', style: const TextStyle(fontSize: 12, color: kTextMute)),
        ),
        SizedBox(
          width: cItem,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [_itemSearchField(row), _rowLinkTag(row)],
          ),
        ),
        SizedBox(
          width: cSerial,
          // One serial per unit -> tap to enter them all.
          child: Text(
            row.qty.round() <= 0
                ? '-'
                : '${row.serials.length}/${row.qty.round()} below',
            style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: row.serials.length >= row.qty.round() && row.qty.round() > 0
                    ? const Color(0xFF00A884)
                    : kTextMute),
          ),
        ),
        SizedBox(width: cDesc, child: _cellField(row.descController, hint: '')),
        SizedBox(width: cQty, child: _cellField(row.qtyController, hint: '', numeric: true)),
        SizedBox(
          width: cUnit,
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: row.unit,
              isDense: true,
              isExpanded: true,
              dropdownColor: Colors.white,
              style: const TextStyle(fontSize: 12.5, color: kTextDark),
              items: _units.map((u) => DropdownMenuItem(value: u, child: Text(u, style: const TextStyle(color: kTextDark)))).toList(),
              onChanged: (v) => setState(() => row.unit = v ?? 'NONE'),
            ),
          ),
        ),
        SizedBox(width: cPrice, child: _cellField(row.priceController, hint: '0', numeric: true)),
        SizedBox(width: cDiscPct, child: _cellField(row.discPercentController, hint: '0', numeric: true)),
        SizedBox(
          width: cDiscAmt,
          child: Text('₹${row.discAmount.toStringAsFixed(2)}',
              textAlign: TextAlign.right, style: const TextStyle(fontSize: 12.5, color: kTextSub)),
        ),
        SizedBox(
          width: cTaxPct,
          child: DropdownButtonHideUnderline(
            child: DropdownButton<double?>(
              value: row.taxPercent,
              isDense: true,
              isExpanded: true,
              dropdownColor: Colors.white,
              hint: const Text('Select', style: TextStyle(fontSize: 12, color: kTextMute)),
              style: const TextStyle(fontSize: 12.5, color: kTextDark),
              items: _taxRates.map((t) => DropdownMenuItem(value: t, child: Text('GST $t%', style: const TextStyle(color: kTextDark)))).toList(),
              onChanged: (v) => setState(() => row.taxPercent = v),
            ),
          ),
        ),
        SizedBox(
          width: cTaxAmt,
          child: Text('₹${row.taxAmount.toStringAsFixed(2)}',
              textAlign: TextAlign.right, style: const TextStyle(fontSize: 12.5, color: kTextSub)),
        ),
        SizedBox(
          width: cAmount,
          child: Text('₹${row.amount.toStringAsFixed(2)}',
              textAlign: TextAlign.right, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: kTextDark)),
        ),
        SizedBox(
          width: cDelete,
          child: IconButton(
            icon: const Icon(Icons.close_rounded, size: 16, color: kTextMute),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            onPressed: () => _removeRow(index),
          ),
        ),
      ]),
        _serialSubRow(row),
      ]),
    );
  }


  // Serial numbers for one item row, typed right under it (one per unit).
  Widget _serialSubRow(_ItemRow row) {
    final q = row.qty.round();
    if (q <= 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8, left: cIcon, bottom: 4),
      child: SizedBox(
        width: 560,
        child: SerialNumbersTable(
          key: ValueKey('sn|${row.id}'),
          quantity: q,
          initial: row.serials,
          compact: true,
          maxTableHeight: 240,
          title: 'Serial Numbers - ${row.itemController.text.trim().isEmpty ? 'Item' : row.itemController.text.trim()}',
          onChanged: (list) =>
              setState(() => row.serialController.text = joinSerials(list)),
        ),
      ),
    );
  }
  Widget _cellField(TextEditingController controller, {required String hint, bool numeric = false}) {
    return TextFormField(
      controller: controller,
      keyboardType: numeric ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
      style: const TextStyle(fontSize: 12.5, color: kTextDark),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(color: kTextMute, fontSize: 12.5),
        isDense: true,
        border: InputBorder.none,
        contentPadding: const EdgeInsets.symmetric(vertical: 6),
      ),
    );
  }

  // ── Item search field — Autocomplete over New Products. Picking one
  //    links the row (qty goes UP on save). The first entry is always
  //    "+ Add new product" which opens the Add Products popup. Typing a
  //    different name drops the link (row becomes a new item). ─────────
  Widget _itemSearchField(_ItemRow row) {
    return RawAutocomplete<NewProduct>(
      textEditingController: row.itemController,
      focusNode: row.itemFocusNode,
      optionsBuilder: (TextEditingValue value) {
        final q = value.text.trim().toLowerCase();
        final matches = q.isEmpty
            ? _products.take(20)
            : _products.where((p) =>
        p.productName.toLowerCase().contains(q) ||
            p.productCode.toLowerCase().contains(q)).take(20);
        return [_addNewOption, ...matches];
      },
      displayStringForOption: (p) => p.productName,
      onSelected: (p) {
        if (p.productId == _addNewOption.productId) {
          // RawAutocomplete already cleared the box (sentinel name is ''),
          // so use the text the user had typed.
          final typed = row.linkedName == null ? row.typed.trim() : '';
          row.itemController.text = typed;
          _openAddProducts(target: row, initialName: typed);
          return;
        }
        _applyProductToRow(row, p);
      },
      fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
        return TextFormField(
          controller: controller,
          focusNode: focusNode,
          style: const TextStyle(fontSize: 12.5, color: kTextDark),
          onChanged: (v) {
            row.typed = v;
            if (row.newProductId != null && v.trim() != (row.linkedName ?? '').trim()) {
              setState(() {
                row.newProductId = null;
                row.linkedName = null;
              });
            } else {
              setState(() {});
            }
          },
          decoration: const InputDecoration(
            hintText: 'Search item',
            hintStyle: TextStyle(color: kTextMute, fontSize: 12.5),
            isDense: true,
            border: InputBorder.none,
            contentPadding: EdgeInsets.symmetric(vertical: 6),
          ),
        );
      },
      optionsViewBuilder: (context, onSelected, options) {
        final typed = row.itemController.text.trim();
        return Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 4,
            borderRadius: BorderRadius.circular(6),
            child: Container(
              width: 300,
              constraints: const BoxConstraints(maxHeight: 280),
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: kBorder),
                borderRadius: BorderRadius.circular(6),
              ),
              child: ListView.builder(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                itemCount: options.length,
                itemBuilder: (context, index) {
                  final p = options.elementAt(index);
                  if (p.productId == _addNewOption.productId) {
                    return InkWell(
                      onTap: () => onSelected(p),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                        decoration: const BoxDecoration(
                          color: Color(0xFFEFF4FF),
                          border: Border(bottom: BorderSide(color: kBorder)),
                        ),
                        child: Row(children: [
                          const Icon(Icons.add_circle_rounded, size: 16, color: kBlue),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              typed.isEmpty || row.newProductId != null
                                  ? 'Add new product'
                                  : 'Add new product "$typed"',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12.5, color: kBlue, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ]),
                      ),
                    );
                  }
                  return InkWell(
                    onTap: () => onSelected(p),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      child: Row(children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(p.productName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12.5, color: kTextDark, fontWeight: FontWeight.w600)),
                              Text('${p.branch}${p.productCode.isEmpty ? '' : ' · ${p.productCode}'}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 10.5, color: kTextMute)),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                          Text('Stock: ${p.quantity}',
                              style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: p.quantity <= 0 ? kRed : kGreen)),
                          Text('₹${(p.purchaseCost > 0 ? p.purchaseCost : p.salePrice).toStringAsFixed(0)}',
                              style: const TextStyle(fontSize: 11, color: kTextSub)),
                        ]),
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
  }

  // ── "ADD ROW" + TOTAL summary line ──────────────────────────────────
  Widget _buildAddRowAndTotal() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < 700;
        if (isNarrow) {
          return Container(
            decoration: BoxDecoration(border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(8)),
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                TextButton.icon(
                  onPressed: _addRow,
                  style: TextButton.styleFrom(padding: EdgeInsets.zero, alignment: Alignment.centerLeft),
                  icon: const Icon(Icons.add_rounded, size: 16, color: kBlue),
                  label: const Text('ADD ROW', style: TextStyle(color: kBlue, fontWeight: FontWeight.w700, fontSize: 12)),
                ),
                const SizedBox(width: 12),
                _addProductsButton(),
              ]),
              const SizedBox(height: 10),
              const Divider(height: 1, color: kBorder),
              const SizedBox(height: 10),
              _totalSummaryLine('Total qty', _totalQty.toStringAsFixed(0)),
              const SizedBox(height: 6),
              _totalSummaryLine('Total discount', '₹${_totalDiscountAmount.toStringAsFixed(0)}'),
              const SizedBox(height: 6),
              _totalSummaryLine('Total tax', '₹${_totalTaxAmount.toStringAsFixed(0)}'),
              const SizedBox(height: 8),
              _totalSummaryLine('Total amount', '₹${_totalAmount.toStringAsFixed(0)}', emphasize: true),
            ]),
          );
        }
        return Container(
          decoration: BoxDecoration(border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(4)),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: _tableWidth,
              child: Row(children: [
                SizedBox(
                  width: cIcon + cItem + cSerial,
                  child: Row(children: [
                    TextButton.icon(
                      onPressed: _addRow,
                      style: TextButton.styleFrom(padding: EdgeInsets.zero, alignment: Alignment.centerLeft),
                      icon: const Icon(Icons.add_rounded, size: 16, color: kBlue),
                      label: const Text('ADD ROW', style: TextStyle(color: kBlue, fontWeight: FontWeight.w700, fontSize: 12)),
                    ),
                    const SizedBox(width: 14),
                    _addProductsButton(),
                  ]),
                ),
                SizedBox(
                  width: cDesc,
                  child: const Text('TOTAL', textAlign: TextAlign.right, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: kTextDark)),
                ),
                SizedBox(width: cQty, child: Text(_totalQty.toStringAsFixed(0), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: kTextDark))),
                SizedBox(width: cUnit, child: const SizedBox()),
                SizedBox(width: cPrice, child: const SizedBox()),
                SizedBox(width: cDiscPct, child: const SizedBox()),
                SizedBox(width: cDiscAmt, child: Text('₹${_totalDiscountAmount.toStringAsFixed(0)}', textAlign: TextAlign.right, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: kTextDark))),
                SizedBox(width: cTaxPct, child: const SizedBox()),
                SizedBox(width: cTaxAmt, child: Text('₹${_totalTaxAmount.toStringAsFixed(0)}', textAlign: TextAlign.right, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: kTextDark))),
                SizedBox(width: cAmount, child: Text('₹${_totalAmount.toStringAsFixed(0)}', textAlign: TextAlign.right, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: kTextDark))),
                SizedBox(width: cDelete, child: const SizedBox()),
              ]),
            ),
          ),
        );
      },
    );
  }

  Widget _addProductsButton() => OutlinedButton.icon(
    onPressed: () => _openAddProducts(),
    style: OutlinedButton.styleFrom(
      foregroundColor: kBlue,
      side: const BorderSide(color: kBlue),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      visualDensity: VisualDensity.compact,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
    ),
    icon: const Icon(Icons.inventory_2_outlined, size: 15),
    label: const Text('ADD PRODUCTS', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
  );

  Widget _totalSummaryLine(String label, String value, {bool emphasize = false}) {
    return Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
      Text(label, style: TextStyle(fontSize: emphasize ? 13.5 : 12.5, color: emphasize ? kTextDark : kTextSub, fontWeight: emphasize ? FontWeight.w700 : FontWeight.w500)),
      Text(value, style: TextStyle(fontSize: emphasize ? 15 : 12.5, color: kTextDark, fontWeight: emphasize ? FontWeight.w800 : FontWeight.w700)),
    ]);
  }

  // ── Terms & Conditions / Payment / Shipping / Round Off / Total ─────
  Widget _buildBottomSection() {
    return LayoutBuilder(builder: (context, constraints) {
      final isNarrow = constraints.maxWidth < 760;
      final children = [
        Expanded(flex: 4, child: _termsCard()),
        const SizedBox(width: 18, height: 18),
        Expanded(flex: 3, child: _paymentAndAttachmentsCard()),
        const SizedBox(width: 18, height: 18),
        Expanded(flex: 3, child: _shippingAndTotalCard()),
      ];
      return isNarrow
          ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children)
          : IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: children));
    });
  }

  Widget _cardWrap({required Widget child}) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: kBorder),
    ),
    child: child,
  );

  Widget _termsCard() {
    return _cardWrap(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Terms & Conditions', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: kTextDark)),
        const SizedBox(height: 12),
        _label('Title'),
        DropdownButtonFormField<String>(
          initialValue: _termsTitle,
          dropdownColor: Colors.white,
          style: const TextStyle(fontSize: 13, color: kTextDark),
          decoration: _fieldDecoration(),
          items: Purchase.termsTitles.map((t) => DropdownMenuItem(value: t, child: Text(t, style: const TextStyle(fontSize: 13, color: kTextDark)))).toList(),
          onChanged: (v) => setState(() => _termsTitle = v ?? _termsTitle),
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _termsNotesController,
          maxLines: 3,
          style: const TextStyle(fontSize: 13, color: kTextDark),
          decoration: _fieldDecoration(),
        ),
      ]),
    );
  }

  Widget _paymentAndAttachmentsCard() {
    return _cardWrap(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _label('Payment Type'),
        DropdownButtonFormField<String>(
          initialValue: _paymentType,
          dropdownColor: Colors.white,
          style: const TextStyle(fontSize: 13, color: kTextDark),
          decoration: _fieldDecoration(),
          items: Purchase.paymentTypes.map((t) => DropdownMenuItem(value: t, child: Text(t, style: const TextStyle(fontSize: 13, color: kTextDark)))).toList(),
          onChanged: (v) => setState(() => _paymentType = v ?? _paymentType),
        ),
        const SizedBox(height: 10),
        InkWell(
          onTap: () {},
          child: const Row(children: [
            Icon(Icons.add_rounded, size: 15, color: kBlue),
            SizedBox(width: 4),
            Text('Add Payment type', style: TextStyle(color: kBlue, fontSize: 12.5, fontWeight: FontWeight.w600)),
          ]),
        ),
        const SizedBox(height: 18),
        OutlinedButton.icon(
          onPressed: () => setState(() => _showDescriptionField = !_showDescriptionField),
          style: OutlinedButton.styleFrom(
            foregroundColor: kTextSub,
            side: const BorderSide(color: kBorder),
            padding: const EdgeInsets.symmetric(vertical: 12),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
            minimumSize: const Size(double.infinity, 0),
          ),
          icon: const Icon(Icons.description_outlined, size: 16),
          label: const Text('ADD DESCRIPTION', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
        ),
        if (_showDescriptionField) ...[
          const SizedBox(height: 10),
          TextFormField(
            controller: _descriptionController,
            maxLines: 2,
            style: const TextStyle(fontSize: 13, color: kTextDark),
            decoration: _fieldDecoration(hint: 'Add a note about this purchase'),
          ),
        ],
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: _pickBillImage,
          style: OutlinedButton.styleFrom(
            foregroundColor: kTextSub,
            side: const BorderSide(color: kBorder),
            padding: const EdgeInsets.symmetric(vertical: 12),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
            minimumSize: const Size(double.infinity, 0),
          ),
          icon: const Icon(Icons.image_outlined, size: 16),
          label: const Text('ADD IMAGE', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
        ),
        if (_hasBillImage) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: kHeaderBg,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: kBorder),
            ),
            child: Row(children: [
              const Icon(Icons.check_circle_rounded, size: 15, color: kGreen),
              const SizedBox(width: 8),
              const Expanded(
                child: Text('Bill image attached', style: TextStyle(fontSize: 12, color: kTextDark)),
              ),
              InkWell(
                onTap: _removeBillImage,
                child: const Icon(Icons.close_rounded, size: 15, color: kTextMute),
              ),
            ]),
          ),
        ],
      ]),
    );
  }

  Widget _shippingAndTotalCard() {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        const Text('Shipping', style: TextStyle(fontSize: 12.5, color: kTextSub, fontWeight: FontWeight.w600)),
        const Spacer(),
        SizedBox(
          width: 130,
          child: TextFormField(
            controller: _shippingController,
            textAlign: TextAlign.right,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: const TextStyle(color: kTextDark, fontSize: 13),
            onChanged: (_) => setState(() {}),
            decoration: _fieldDecoration(hint: '0', padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8)),
          ),
        ),
      ]),
      const SizedBox(height: 14),
      Row(children: [
        Checkbox(value: _roundOffEnabled, activeColor: kBlue, onChanged: (v) => setState(() => _roundOffEnabled = v ?? false)),
        const Text('Round Off', style: TextStyle(fontSize: 12.5, color: kTextDark, fontWeight: FontWeight.w600)),
        const Spacer(),
        SizedBox(
          width: 90,
          child: Text(_roundOff.toStringAsFixed(2),
              textAlign: TextAlign.right, style: const TextStyle(fontSize: 13, color: kTextSub)),
        ),
      ]),
      const SizedBox(height: 14),
      Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        const Text('Total', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: kTextDark)),
        const Spacer(),
        Container(
          width: 130,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          decoration: BoxDecoration(
            color: kHeaderBg,
            border: Border.all(color: kBorder),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text('₹${_grandTotal.toStringAsFixed(2)}',
              textAlign: TextAlign.right, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: kTextDark)),
        ),
      ]),
    ]);
  }

  // ── Footer bar: Upload Bill ⟷ Print ▾  Save ───────────────────────────
  Widget _buildFooterBar() {
    return Row(children: [
      OutlinedButton.icon(
        onPressed: _pickBillImage,
        style: OutlinedButton.styleFrom(
          foregroundColor: _hasBillImage ? kGreen : kTextDark,
          side: BorderSide(color: _hasBillImage ? kGreen.withValues(alpha: 0.4) : kBorder),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        ),
        icon: Icon(_hasBillImage ? Icons.check_circle_rounded : Icons.sync_alt_rounded, size: 16),
        label: Text(_hasBillImage ? 'Bill Attached' : 'Upload Bill', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      ),
      const Spacer(),
      OutlinedButton.icon(
        onPressed: _printPreview,
        style: OutlinedButton.styleFrom(
          foregroundColor: kTextDark,
          side: const BorderSide(color: kBorder),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.horizontal(left: Radius.circular(6)),
          ),
        ),
        icon: const Icon(Icons.print_outlined, size: 16),
        label: const Text('Print', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      ),
      Container(
        padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 6),
        decoration: BoxDecoration(
          border: Border.all(color: kBorder),
          borderRadius: const BorderRadius.horizontal(right: Radius.circular(6)),
        ),
        child: const Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: kTextSub),
      ),
      const SizedBox(width: 10),
      ElevatedButton(
        onPressed: _isSaving ? null : _save,
        style: ElevatedButton.styleFrom(
          backgroundColor: kBlue,
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        ),
        child: _isSaving
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white))
            : const Text('Save', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
      ),
    ]);
  }
}