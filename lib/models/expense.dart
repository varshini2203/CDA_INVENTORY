import 'package:cloud_firestore/cloud_firestore.dart';

/// One line of an expense (Vyapar: ITEM | DESCRIPTION | QTY | PRICE/UNIT | AMOUNT).
class ExpenseItem {
  final String name;
  final String description;
  final double qty;
  final double price;
  final double taxPercent; // used when GST is on
  const ExpenseItem({required this.name, this.description = '', this.qty = 1, this.price = 0, this.taxPercent = 0});

  double get taxable => qty * price;
  double get tax => taxable * taxPercent / 100;
  double get amount => taxable + tax;

  Map<String, dynamic> toMap() =>
      {'name': name, 'description': description, 'qty': qty, 'price': price, 'tax_percent': taxPercent};

  static ExpenseItem fromMap(Map m) => ExpenseItem(
    name: '${m['name'] ?? ''}',
    description: '${m['description'] ?? ''}',
    qty: (m['qty'] as num?)?.toDouble() ?? 1,
    price: (m['price'] as num?)?.toDouble() ?? 0,
    taxPercent: (m['tax_percent'] as num?)?.toDouble() ?? 0,
  );
}

class Expense {
  final String? id;
  final String category; // Rent, Electricity, Salary, Transport, Misc, ...
  final double amount; // final total
  final String paidTo;
  final String branch;
  final String expenseDate; // dd-MM-yyyy
  final String notes;
  final DateTime? createdAt;

  // Vyapar-style fields (older expenses simply have them empty)
  final String expenseNo;
  final bool gst;
  final List<ExpenseItem> items;
  final String paymentType;
  final double shipping;
  final double roundOff;
  final String createdBy;

  Expense({
    this.id,
    required this.category,
    required this.amount,
    required this.paidTo,
    required this.branch,
    required this.expenseDate,
    this.notes = '',
    this.createdAt,
    this.expenseNo = '',
    this.gst = false,
    this.items = const [],
    this.paymentType = 'Cash',
    this.shipping = 0,
    this.roundOff = 0,
    this.createdBy = '',
  });

  double get itemsTotal => items.fold(0.0, (s, i) => s + i.amount);

  factory Expense.fromFirestore(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data()!;
    return Expense(
      id: doc.id,
      category: d['category']?.toString() ?? '',
      amount: (d['amount'] as num?)?.toDouble() ?? 0.0,
      paidTo: d['paid_to']?.toString() ?? '',
      branch: d['branch']?.toString() ?? '',
      expenseDate: d['expense_date']?.toString() ?? '',
      notes: d['notes']?.toString() ?? '',
      createdAt: d['created_at'] is Timestamp ? (d['created_at'] as Timestamp).toDate() : null,
      expenseNo: d['expense_no']?.toString() ?? '',
      gst: d['gst'] == true,
      items: [
        for (final m in (d['items'] as List? ?? const []))
          if (m is Map) ExpenseItem.fromMap(m),
      ],
      paymentType: d['payment_type']?.toString() ?? 'Cash',
      shipping: (d['shipping'] as num?)?.toDouble() ?? 0,
      roundOff: (d['round_off'] as num?)?.toDouble() ?? 0,
      createdBy: d['created_by']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toFirestore() => {
    'category': category,
    'amount': amount,
    'paid_to': paidTo,
    'branch': branch,
    'expense_date': expenseDate,
    'notes': notes,
    'expense_no': expenseNo,
    'gst': gst,
    'items': [for (final i in items) i.toMap()],
    'payment_type': paymentType,
    'shipping': shipping,
    'round_off': roundOff,
    'created_by': createdBy,
  };
}