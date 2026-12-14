// lib/screens/purchases/purchase_add_product_dialog.dart
//
// "Add Products" popup on the Add Purchase screen — Vyapar "Add Item" style.
//
// Nothing is saved to Firestore here. The popup only collects the product
// details + purchase qty/price and hands them back to the purchase screen,
// which drops them into a bill row. When the PURCHASE is saved,
// NewProductPurchaseService creates the item in New Products with the exact
// purchased quantity (or adds the qty to an item with the same name).
//
//   Save        -> adds the row and closes
//   Save & New  -> adds the row, clears the form, stays open

import 'package:flutter/material.dart';

import 'package:cda_inventory/models/new_product.dart';
import 'package:cda_inventory/services/current_user_service.dart';

/// What the popup returns for one product.
class PurchaseProductEntry {
  final NewProduct draft; // details for New Products (qty set on save)
  final int qty; // purchased qty for this bill
  final double purchasePrice; // price/unit on the bill (without tax)
  final double taxPercent; // GST % for the bill row
  final String purchaseUnit; // unit code used by the purchase table

  const PurchaseProductEntry({
    required this.draft,
    required this.qty,
    required this.purchasePrice,
    required this.taxPercent,
    required this.purchaseUnit,
  });
}

class PurchaseAddProductDialog extends StatefulWidget {
  final String branchLabel;
  final String initialName;
  final void Function(PurchaseProductEntry entry) onAdd;

  const PurchaseAddProductDialog({
    super.key,
    required this.branchLabel,
    required this.onAdd,
    this.initialName = '',
  });

  static Future<void> show(
      BuildContext context, {
        required String branchLabel,
        required void Function(PurchaseProductEntry entry) onAdd,
        String initialName = '',
      }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      routeSettings: const RouteSettings(name: 'Purchase Add Product'),
      builder: (_) => PurchaseAddProductDialog(
        branchLabel: branchLabel,
        initialName: initialName,
        onAdd: onAdd,
      ),
    );
  }

  @override
  State<PurchaseAddProductDialog> createState() =>
      _PurchaseAddProductDialogState();
}

class _PurchaseAddProductDialogState extends State<PurchaseAddProductDialog>
    with SingleTickerProviderStateMixin {
  static const Color kBlue = Color(0xFF2F6FE4);
  static const Color kRed = Color(0xFFE94D5F);
  static const Color kBorder = Color(0xFFE3E7EE);
  static const Color kTextDark = Color(0xFF1F2937);
  static const Color kTextSub = Color(0xFF6B7280);
  static const Color kTextMute = Color(0xFF9CA3AF);
  static const Color kHeaderBg = Color(0xFFF7F9FC);

  static const List<double> _taxRates = [0, 5, 12, 18, 28];

  static const Map<String, String> _unitToPurchase = {
    'Pcs': 'PCS',
    'Set': 'SET',
    'Box': 'BOX',
    'Kg': 'KG',
    'Gram': 'GM',
    'Meter': 'METER',
    'Litre': 'LITRE',
    'Pair': 'NONE',
  };

  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _hsn = TextEditingController();
  final _code = TextEditingController();
  final _salePrice = TextEditingController();
  final _saleDisc = TextEditingController();
  final _purchasePrice = TextEditingController();
  final _qty = TextEditingController(text: '1');
  final _minStock = TextEditingController(text: '0');
  final _location = TextEditingController();
  final _desc = TextEditingController();
  final _nameFocus = FocusNode();

  late final TabController _tabs = TabController(length: 2, vsync: this);

  bool _isService = false;
  String _unit = 'Pcs';
  String _category = 'Other';
  double _taxPercent = 0;
  bool _discIsPercent = true;
  late String _branch = widget.branchLabel;
  int _addedCount = 0;
  String? _lastAdded;

  @override
  void initState() {
    super.initState();
    _name.text = widget.initialName;
  }

  @override
  void dispose() {
    for (final c in [
      _name, _hsn, _code, _salePrice, _saleDisc, _purchasePrice,
      _qty, _minStock, _location, _desc,
    ]) {
      c.dispose();
    }
    _nameFocus.dispose();
    _tabs.dispose();
    super.dispose();
  }

  String _autoCode() {
    final ts = DateTime.now().millisecondsSinceEpoch.toString();
    return 'PRD-${ts.substring(ts.length - 6)}';
  }

  double _d(TextEditingController c) => double.tryParse(c.text.trim()) ?? 0;

  bool _addOne() {
    if (!(_formKey.currentState?.validate() ?? false)) {
      // Qty / price errors live on the second tab — jump there if needed.
      if ((int.tryParse(_qty.text.trim()) ?? 0) <= 0) _tabs.animateTo(1);
      return false;
    }
    final qty = int.tryParse(_qty.text.trim()) ?? 0;
    final name = _name.text.trim();
    final draft = NewProduct(
      productId: '',
      productName: name,
      productCode: _code.text.trim().isEmpty ? _autoCode() : _code.text.trim(),
      category: _category,
      description: _desc.text.trim(),
      itemHsn: _hsn.text.trim(),
      itemType: _isService ? 'Service' : 'Product',
      saleDiscount: _d(_saleDisc),
      saleDiscountIsPercent: _discIsPercent,
      vendorName: '',
      purchaseDate: DateTime.now(),
      purchaseCost: _d(_purchasePrice),
      quantity: qty,
      unit: _unit,
      salePrice: _d(_salePrice),
      gstRate: _taxPercent,
      availableQuantityForSale: qty,
      branch: _branch,
      storageLocation: _location.text.trim(),
      minimumStockLevel: int.tryParse(_minStock.text.trim()) ?? 0,
      addedBy: CurrentUserService.nameSync,
    );
    widget.onAdd(PurchaseProductEntry(
      draft: draft,
      qty: qty,
      purchasePrice: _d(_purchasePrice),
      taxPercent: _taxPercent,
      purchaseUnit: _unitToPurchase[_unit] ?? 'NONE',
    ));
    setState(() {
      _addedCount++;
      _lastAdded = name;
    });
    return true;
  }

  void _save() {
    if (_addOne()) Navigator.pop(context);
  }

  void _saveAndNew() {
    if (!_addOne()) return;
    for (final c in [_name, _hsn, _code, _salePrice, _saleDisc, _purchasePrice, _location, _desc]) {
      c.clear();
    }
    _qty.text = '1';
    _minStock.text = '0';
    _tabs.animateTo(0);
    _nameFocus.requestFocus();
  }

  InputDecoration _dec(String label, {String? hint, Widget? suffix}) =>
      InputDecoration(
        labelText: label,
        hintText: hint,
        labelStyle: const TextStyle(color: kTextSub, fontSize: 13),
        hintStyle: const TextStyle(color: kTextMute, fontSize: 13),
        isDense: true,
        filled: true,
        fillColor: Colors.white,
        suffixIcon: suffix,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(6),
            borderSide: const BorderSide(color: kBorder)),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(6),
            borderSide: const BorderSide(color: kBorder)),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(6),
            borderSide: const BorderSide(color: kBlue, width: 1.4)),
      );

  Widget _numField(TextEditingController c, String label,
      {String? Function(String?)? validator}) =>
      TextFormField(
        controller: c,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        style: const TextStyle(fontSize: 13.5, color: kTextDark),
        decoration: _dec(label),
        validator: validator,
      );

  Widget _dropdown<T>({
    required String label,
    required T value,
    required List<T> items,
    required String Function(T) text,
    required ValueChanged<T?> onChanged,
  }) =>
      DropdownButtonFormField<T>(
        initialValue: value,
        isExpanded: true,
        dropdownColor: Colors.white,
        style: const TextStyle(fontSize: 13.5, color: kTextDark),
        decoration: _dec(label),
        items: items
            .map((v) => DropdownMenuItem<T>(
            value: v,
            child: Text(text(v),
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: kTextDark))))
            .toList(),
        onChanged: onChanged,
      );

  Widget _pair(bool narrow, Widget a, Widget b) => narrow
      ? Column(children: [a, const SizedBox(height: 12), b])
      : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Expanded(child: a),
    const SizedBox(width: 12),
    Expanded(child: b),
  ]);

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final narrow = size.width < 640;

    return Theme(
      data: Theme.of(context).copyWith(
        brightness: Brightness.light,
        colorScheme: Theme.of(context).colorScheme.copyWith(
          brightness: Brightness.light,
          primary: kBlue,
          onSurface: kTextDark,
          surface: Colors.white,
        ),
        canvasColor: Colors.white,
        textTheme: Theme.of(context)
            .textTheme
            .apply(bodyColor: kTextDark, displayColor: kTextDark),
      ),
      child: Dialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        insetPadding: EdgeInsets.symmetric(
            horizontal: narrow ? 10 : 40, vertical: narrow ? 16 : 30),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 820, maxHeight: size.height * 0.92),
          child: Form(
            key: _formKey,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              // ── Header: "Add Item  [Product | Service]   ⚙  ✕" ──────────
              Container(
                padding: const EdgeInsets.fromLTRB(20, 14, 8, 14),
                decoration: const BoxDecoration(
                  border: Border(bottom: BorderSide(color: kBorder)),
                ),
                child: Row(children: [
                  const Text('Add Item',
                      style: TextStyle(
                          fontSize: 18, fontWeight: FontWeight.w800, color: kTextDark)),
                  const SizedBox(width: 18),
                  Text('Product',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: _isService ? kTextMute : kBlue)),
                  Switch(
                    value: _isService,
                    activeThumbColor: kBlue,
                    onChanged: (v) => setState(() => _isService = v),
                  ),
                  Text('Service',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: _isService ? kBlue : kTextMute)),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close_rounded, color: kTextSub),
                    onPressed: () => Navigator.pop(context),
                  ),
                ]),
              ),

              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    if (_lastAdded != null)
                      Container(
                        margin: const EdgeInsets.only(bottom: 14),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                        decoration: BoxDecoration(
                          color: const Color(0xFFE8F8F2),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '"$_lastAdded" added to bill  ·  $_addedCount item(s) in this popup',
                          style: const TextStyle(
                              fontSize: 12.5,
                              color: Color(0xFF00896F),
                              fontWeight: FontWeight.w600),
                        ),
                      ),

                    // Row 1: Item Name | Item HSN | Unit
                    if (narrow) ...[
                      _nameField(),
                      const SizedBox(height: 12),
                      _pair(true, _hsnField(), _unitField()),
                    ] else
                      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Expanded(flex: 3, child: _nameField()),
                        const SizedBox(width: 12),
                        Expanded(flex: 2, child: _hsnField()),
                        const SizedBox(width: 12),
                        Expanded(flex: 2, child: _unitField()),
                      ]),
                    const SizedBox(height: 12),

                    // Row 2: Category | Item Code
                    _pair(
                      narrow,
                      _dropdown<String>(
                        label: 'Category',
                        value: _category,
                        items: NewProductOptions.categories,
                        text: (v) => v,
                        onChanged: (v) => setState(() => _category = v ?? _category),
                      ),
                      TextFormField(
                        controller: _code,
                        style: const TextStyle(fontSize: 13.5, color: kTextDark),
                        decoration: _dec('Item Code',
                            hint: 'Blank = auto',
                            suffix: TextButton(
                              onPressed: () => setState(() => _code.text = _autoCode()),
                              child: const Text('Assign Code',
                                  style: TextStyle(fontSize: 12, color: kBlue)),
                            )),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Row 3: Branch | Description
                    _pair(
                      narrow,
                      _dropdown<String>(
                        label: 'Branch',
                        value: NewProductOptions.branches.contains(_branch)
                            ? _branch
                            : NewProductOptions.branches.first,
                        items: NewProductOptions.branches,
                        text: (v) => v,
                        onChanged: (v) => setState(() => _branch = v ?? _branch),
                      ),
                      TextFormField(
                        controller: _desc,
                        style: const TextStyle(fontSize: 13.5, color: kTextDark),
                        decoration: _dec('Description'),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Tabs: Pricing | Stock
                    Container(
                      decoration: const BoxDecoration(
                        border: Border(bottom: BorderSide(color: kBorder)),
                      ),
                      child: TabBar(
                        controller: _tabs,
                        isScrollable: true,
                        tabAlignment: TabAlignment.start,
                        labelColor: kRed,
                        unselectedLabelColor: kTextSub,
                        indicatorColor: kRed,
                        labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                        tabs: const [Tab(text: 'Pricing'), Tab(text: 'Stock')],
                      ),
                    ),
                    const SizedBox(height: 14),
                    AnimatedBuilder(
                      animation: _tabs,
                      builder: (_, __) => IndexedStack(
                        index: _tabs.index,
                        children: [_pricingTab(narrow), _stockTab(narrow)],
                      ),
                    ),
                  ]),
                ),
              ),

              // ── Footer ────────────────────────────────────────────────
              Container(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
                decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: kBorder)),
                ),
                child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                  const Expanded(
                    child: Text(
                      'Saved to New Products with this qty when you save the purchase.',
                      style: TextStyle(fontSize: 11.5, color: kTextMute),
                    ),
                  ),
                  OutlinedButton(
                    onPressed: _saveAndNew,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: kBlue,
                      side: const BorderSide(color: kBlue),
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                    ),
                    child: const Text('Save & New', style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                  const SizedBox(width: 10),
                  ElevatedButton(
                    onPressed: _save,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: kBlue,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
                    ),
                    child: const Text('Save', style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _nameField() => TextFormField(
    controller: _name,
    focusNode: _nameFocus,
    autofocus: true,
    textCapitalization: TextCapitalization.words,
    style: const TextStyle(fontSize: 13.5, color: kTextDark),
    decoration: _dec('Item Name *'),
    validator: (v) =>
    v == null || v.trim().isEmpty ? 'Item name is required' : null,
  );

  Widget _hsnField() => TextFormField(
    controller: _hsn,
    style: const TextStyle(fontSize: 13.5, color: kTextDark),
    decoration: _dec('Item HSN'),
  );

  Widget _unitField() => _dropdown<String>(
    label: 'Unit',
    value: _unit,
    items: NewProductOptions.units,
    text: (v) => v,
    onChanged: (v) => setState(() => _unit = v ?? _unit),
  );

  Widget _sectionBox(String title, Widget child) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(14),
    margin: const EdgeInsets.only(bottom: 12),
    decoration: BoxDecoration(
      color: kHeaderBg,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: kBorder),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title,
          style: const TextStyle(
              fontSize: 13, fontWeight: FontWeight.w700, color: kTextDark)),
      const SizedBox(height: 10),
      child,
    ]),
  );

  Widget _pricingTab(bool narrow) {
    return Column(children: [
      _sectionBox(
        'Sale Price',
        _pair(
          narrow,
          _numField(_salePrice, 'Sale Price (Without Tax)'),
          Row(children: [
            Expanded(child: _numField(_saleDisc, 'Disc. On Sale Price')),
            const SizedBox(width: 8),
            SizedBox(
              width: 120,
              child: _dropdown<bool>(
                label: 'Type',
                value: _discIsPercent,
                items: const [true, false],
                text: (v) => v ? 'Percentage' : 'Amount',
                onChanged: (v) => setState(() => _discIsPercent = v ?? true),
              ),
            ),
          ]),
        ),
      ),
      _sectionBox(
        'Purchase Price',
        _pair(
          narrow,
          _numField(_purchasePrice, 'Purchase Price (Without Tax)'),
          _dropdown<double>(
            label: 'Tax Rate',
            value: _taxPercent,
            items: _taxRates,
            text: (v) => v == 0 ? 'None (No GST)' : 'GST ${v.toStringAsFixed(0)}%',
            onChanged: (v) => setState(() => _taxPercent = v ?? 0),
          ),
        ),
      ),
    ]);
  }

  Widget _stockTab(bool narrow) {
    return _sectionBox(
      'Stock (this purchase)',
      Column(children: [
        _pair(
          narrow,
          _numField(_qty, 'Purchase Quantity *', validator: (v) {
            final q = int.tryParse((v ?? '').trim()) ?? 0;
            return q <= 0 ? 'Enter quantity (1 or more)' : null;
          }),
          _numField(_minStock, 'Min Stock To Maintain'),
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _location,
          style: const TextStyle(fontSize: 13.5, color: kTextDark),
          decoration: _dec('Location (Storage)'),
        ),
      ]),
    );
  }
}
