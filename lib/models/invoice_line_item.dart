// lib/models/invoice_line_item.dart
import 'new_product.dart' show parseSerialList;

class InvoiceLineItem {
  final String id;
  final String description;
  final String? hsnCode;       // HSN/SAC code for GST filing (also used for Serial No.)
  final String? skuCode;       // optional SKU / internal item code
  final int quantity;
  final String unit;           // e.g. NONE, PCS, KG, BOX...
  final double unitPrice;
  final double discountPercent;
  final double taxPercent;     // per-line GST rate, e.g. 0/5/12/18/28
  final String? newProductId;  // link to new_products doc (null = free-typed item)
  // One serial per unit (qty 4 -> up to 4 serials). hsnCode keeps the same
  // serials joined with ", " so older screens and PDFs still print them.
  final List<String> serialNumbers;

  InvoiceLineItem({
    required this.id,
    required this.description,
    this.hsnCode,
    this.skuCode,
    required this.quantity,
    this.unit = 'NONE',
    required this.unitPrice,
    this.discountPercent = 0,
    this.taxPercent = 0,
    this.newProductId,
    this.serialNumbers = const [],
  });

  double get grossAmount => quantity * unitPrice;
  double get discountAmount => grossAmount * (discountPercent / 100);
  double get taxableAmount => grossAmount - discountAmount;
  double get taxAmount => taxableAmount * (taxPercent / 100);
  double get lineTotal => taxableAmount + taxAmount;

  factory InvoiceLineItem.fromMap(Map<String, dynamic> m) => InvoiceLineItem(
    id: m['id']?.toString() ?? '',
    description: m['description']?.toString() ?? '',
    hsnCode: m['hsn_code']?.toString(),
    skuCode: m['sku_code']?.toString(),
    quantity: (m['quantity'] as num?)?.toInt() ?? 0,
    unit: m['unit']?.toString() ?? 'NONE',
    unitPrice: (m['unit_price'] as num?)?.toDouble() ?? 0.0,
    discountPercent: (m['discount_percent'] as num?)?.toDouble() ?? 0.0,
    taxPercent: (m['tax_percent'] as num?)?.toDouble() ?? 0.0,
    newProductId: m['new_product_id']?.toString(),
    // Older docs only have the single "Serial No." text in hsn_code.
    serialNumbers: m['serial_numbers'] is List
        ? parseSerialList(m['serial_numbers'])
        : parseSerialList(m['hsn_code']?.toString() ?? ''),
  );

  Map<String, dynamic> toMap() => {
    'id': id,
    'description': description,
    'hsn_code': hsnCode,
    'sku_code': skuCode,
    'quantity': quantity,
    'unit': unit,
    'unit_price': unitPrice,
    'discount_percent': discountPercent,
    'tax_percent': taxPercent,
    if (newProductId != null && newProductId!.isNotEmpty) 'new_product_id': newProductId,
    'serial_numbers': serialNumbers,
  };
}