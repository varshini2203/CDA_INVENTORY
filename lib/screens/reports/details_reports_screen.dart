// lib/screens/reports/details_reports_screen.dart
//
// REPORTS → "Details" — every Vyapar-style report in one place.
//
//   Left (desktop) / list (phone): reports grouped like Vyapar
//     Transaction · Party · GST · Item / Stock · Business Status ·
//     Expense · Sale / Purchase Order
//   Right / next page: the selected report with
//     From – To date · quick range · Firm (All / CDA Admin / CDA Ops)
//     · Party / Item picker (where needed) · search · Excel · PDF / Print
//     · summary totals · table
//
// READ-ONLY: it only reads the existing services (Invoices, Purchases,
// Payment In/Out, Returns, Orders, Estimates, Expenses, New Products,
// Inventory) and never writes anything.
//
// Access: sale data needs the 'invoices' module, purchase data needs the
// 'purchases' module — same rule as the rest of the app.
//
// Notes on the numbers
//   • Received on a sale = payments recorded on the invoice (Payment-In
//     already pushes its amount onto the invoices, so only the Payment-In
//     ADVANCE is counted separately — nothing is counted twice).
//   • Payable to a vendor = purchases − payment out − purchase returns.
//   • Item cost (for profit) = New Product purchase price (by linked id,
//     else by name), else the last purchase price of that item name.

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:excel/excel.dart' as xl;
import 'package:flutter/material.dart';
import 'package:cda_inventory/widgets/reports/simple_date_picker.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';

import 'package:cda_inventory/core/access/access_scope.dart';
import 'package:cda_inventory/core/access/restricted_modules.dart';
import 'package:cda_inventory/models/customer_details.dart';
import 'package:cda_inventory/models/estimate.dart';
import 'package:cda_inventory/models/expense.dart';
import 'package:cda_inventory/models/inventory_model.dart';
import 'package:cda_inventory/models/invoice.dart';
import 'package:cda_inventory/models/invoice_line_item.dart';
import 'package:cda_inventory/models/new_product.dart';
import 'package:cda_inventory/models/payment_in.dart';
import 'package:cda_inventory/models/payment_out.dart';
import 'package:cda_inventory/models/purchase.dart';
import 'package:cda_inventory/models/purchase_order.dart';
import 'package:cda_inventory/models/purchase_return.dart';
import 'package:cda_inventory/models/sale_order.dart';
import 'package:cda_inventory/models/sale_return.dart';
import 'package:cda_inventory/services/customer_service.dart';
import 'package:cda_inventory/services/estimate_service.dart';
import 'package:cda_inventory/services/excel_export_service.dart'
    show ExcelExportService;
import 'package:cda_inventory/screens/reports/bank_statement_panel.dart';
import 'package:cda_inventory/screens/reports/uploaded_report_panel.dart';
import 'package:cda_inventory/screens/reports/vyapar_item_reports.dart';
import 'package:cda_inventory/screens/reports/expense_report_views.dart';
import 'package:cda_inventory/screens/reports/loan_statement_view.dart';
import 'package:cda_inventory/screens/reports/order_report_views.dart';
import 'package:cda_inventory/screens/expenses/add_expense_screen.dart';
import 'package:cda_inventory/services/expense_service.dart';
import 'package:cda_inventory/screens/reports/tax_report_view.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:cda_inventory/services/inventory_service.dart';
import 'package:cda_inventory/services/invoice_service.dart';
import 'package:cda_inventory/services/new_product_service.dart';
import 'package:cda_inventory/services/payment_in_service.dart';
import 'package:cda_inventory/services/payment_out_service.dart';
import 'package:cda_inventory/services/purchase_order_service.dart';
import 'package:cda_inventory/services/purchase_return_service.dart';
import 'package:cda_inventory/services/purchase_service.dart';
import 'package:cda_inventory/services/sale_order_service.dart';
import 'package:cda_inventory/services/sale_return_service.dart';
import 'package:cda_inventory/widgets/reports/branch_filter_bar.dart';
import 'package:cda_inventory/screens/reports/sale_invoices_report_view.dart';
import 'package:cda_inventory/screens/reports/purchase_bills_report_view.dart';
import 'package:cda_inventory/screens/reports/day_book_view.dart';
import 'package:cda_inventory/screens/reports/all_transactions_view.dart';
import 'package:cda_inventory/screens/reports/bill_wise_profit_view.dart';
import 'package:cda_inventory/screens/reports/profit_loss_view.dart';
import 'package:cda_inventory/screens/reports/stock_summary_view.dart';
import 'package:cda_inventory/screens/reports/party_statement_view.dart';
import 'package:cda_inventory/screens/reports/party_wise_profit_view.dart';
import 'package:cda_inventory/screens/reports/all_parties_view.dart';
import 'package:cda_inventory/screens/reports/party_item_view.dart';
import 'package:cda_inventory/screens/reports/sale_purchase_party_view.dart';
import 'package:cda_inventory/screens/reports/gstr1_view.dart';
import 'package:cda_inventory/screens/reports/gstr3b_view.dart';
import 'package:cda_inventory/screens/reports/vyapar_sheets_view.dart';
import 'package:cda_inventory/services/vyapar_sale_import_service.dart';
import 'package:cda_inventory/services/vyapar_item_cost_service.dart';
import 'package:cda_inventory/services/vyapar_balance_sheet_service.dart';
import 'package:file_picker/file_picker.dart' as fp;
import 'package:cda_inventory/widgets/reports/vyapar_item_cost_dialog.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Report catalogue
// ═══════════════════════════════════════════════════════════════════════════
enum _Picker { none, party, item }

class _RDef {
  final String id;
  final String title;
  final String group;
  final IconData icon;
  final bool sales; // needs sale data
  final bool purchases; // needs purchase data
  final _Picker picker;
  final bool dated; // uses From–To
  final bool stockSource; // New Products / Inventory switch
  final bool asOn; // single "As on" date (Balance Sheet / Trial Balance)

  const _RDef(
      this.id,
      this.title,
      this.group,
      this.icon, {
        this.sales = false,
        this.purchases = false,
        this.picker = _Picker.none,
        this.dated = true,
        this.stockSource = false,
        this.asOn = false,
      });
}

// Same groups / names / order as the Vyapar desktop Reports menu.
const String _gTxn = 'Transaction report';
const String _gParty = 'Party report';
const String _gGst = 'GST reports';
const String _gItem = 'Item/ Stock report';
const String _gBiz = 'Business Status';
const String _gTax = 'Taxes';
const String _gExp = 'Expense report';
const String _gOrder = 'Sale/ Purchase Order report';
const String _gLoan = 'Loan Accounts';

const List<_RDef> _reports = [
  // Transaction report
  _RDef('sale', 'Sale', _gTxn, Icons.trending_up_rounded, sales: true),
  _RDef('purchase', 'Purchase', _gTxn, Icons.shopping_cart_rounded, purchases: true),
  _RDef('daybook', 'Day book', _gTxn, Icons.menu_book_rounded),
  _RDef('alltxn', 'All Transactions', _gTxn, Icons.sync_alt_rounded),
  _RDef('pnl', 'Profit & Loss', _gTxn, Icons.account_balance_rounded, sales: true, purchases: true),
  _RDef('billprofit', 'Bill Wise Profit', _gTxn, Icons.receipt_rounded, sales: true),
  _RDef('cashflow', 'Cash flow', _gTxn, Icons.payments_rounded),
  _RDef('trial', 'Trial Balance Report', _gTxn, Icons.balance_rounded, dated: false, asOn: true),
  _RDef('bs', 'Balance Sheet', _gTxn, Icons.account_balance_wallet_rounded, dated: false, asOn: true),
  _RDef('salereturn', 'Sale Return', _gTxn, Icons.assignment_return_rounded, sales: true),
  _RDef('purchasereturn', 'Purchase Return', _gTxn, Icons.keyboard_return_rounded, purchases: true),
  // Party report
  _RDef('partystatement', 'Party Statement', _gParty, Icons.person_search_rounded, picker: _Picker.party),
  _RDef('partypnl', 'Party wise Profit & Loss', _gParty, Icons.person_rounded, sales: true),
  _RDef('allparties', 'All parties', _gParty, Icons.groups_rounded, dated: false),
  _RDef('partyitem', 'Party Report By Item', _gParty, Icons.inventory_rounded, picker: _Picker.party),
  _RDef('salepurchaseparty', 'Sale Purchase By Party', _gParty, Icons.compare_arrows_rounded),
  _RDef('partygroup', 'Sale Purchase By Party Group', _gParty, Icons.group_work_rounded),
  // GST reports
  _RDef('gstr1', 'GSTR 1', _gGst, Icons.description_rounded, sales: true),
  _RDef('gstr2', 'GSTR 2', _gGst, Icons.description_outlined, purchases: true),
  _RDef('gstr3b', 'GSTR 3B', _gGst, Icons.summarize_rounded),
  _RDef('gstr9', 'GSTR 9', _gGst, Icons.event_note_rounded),
  _RDef('hsn', 'Sale Summary By HSN', _gGst, Icons.qr_code_rounded, sales: true),
  _RDef('sac', 'SAC Report', _gGst, Icons.miscellaneous_services_rounded, sales: true),
  // Item/ Stock report
  _RDef('stocksummary', 'Stock summary', _gItem, Icons.warehouse_rounded, dated: false, stockSource: true),
  _RDef('itemparty', 'Item Report By Party', _gItem, Icons.person_pin_rounded, picker: _Picker.item),
  _RDef('itempnl', 'Item Wise Profit And Loss', _gItem, Icons.stacked_line_chart_rounded, sales: true),
  _RDef('catpnl', 'Item Category Wise Profit & Loss', _gItem, Icons.pie_chart_outline_rounded, sales: true),
  _RDef('lowstock', 'Low Stock Summary', _gItem, Icons.report_problem_rounded, dated: false, stockSource: true),
  _RDef('stockdetail', 'Stock Detail', _gItem, Icons.view_list_rounded),
  _RDef('itemdetail', 'Item Detail', _gItem, Icons.manage_search_rounded, picker: _Picker.item),
  _RDef('categorysp', 'Sale/ Purchase Report By Item Category', _gItem, Icons.category_rounded),
  _RDef('categorystock', 'Stock Summary Report By Item Category', _gItem, Icons.widgets_rounded, dated: false),
  _RDef('itembatch', 'Item Batch Report', _gItem, Icons.layers_rounded, dated: false),
  _RDef('itemserial', 'Item Serial Report', _gItem, Icons.pin_rounded, dated: false),
  _RDef('itemdiscount', 'Item Wise Discount', _gItem, Icons.local_offer_rounded, sales: true),
  // Business Status
  _RDef('bank', 'Bank Statement', _gBiz, Icons.account_balance_rounded),
  _RDef('discount', 'Discount Report', _gBiz, Icons.discount_rounded),
  _RDef('receivables', 'Receivables (To Collect)', _gBiz, Icons.call_received_rounded, sales: true, dated: false),
  _RDef('payables', 'Payables (To Pay)', _gBiz, Icons.call_made_rounded, purchases: true, dated: false),
  // Taxes
  _RDef('gstreport', 'GST Report', _gTax, Icons.receipt_long_rounded),
  _RDef('taxrate', 'GST Rate Report', _gTax, Icons.percent_rounded),
  _RDef('form27eq', 'Form No. 27EQ', _gTax, Icons.article_rounded),
  _RDef('tcsrec', 'TCS Receivable', _gTax, Icons.south_west_rounded),
  _RDef('tdspay', 'TDS Payable', _gTax, Icons.north_east_rounded),
  _RDef('tdsrec', 'TDS Receivable', _gTax, Icons.south_east_rounded),
  // Expense report
  _RDef('expense', 'Expense', _gExp, Icons.money_off_rounded),
  _RDef('expensecat', 'Expense Category Report', _gExp, Icons.pie_chart_rounded),
  _RDef('expenseitem', 'Expense Item Report', _gExp, Icons.list_rounded),
  // Sale/ Purchase Order report
  _RDef('orders', 'Sale/ Purchase Orders', _gOrder, Icons.assignment_rounded),
  _RDef('orderitems', 'Sale/ Purchase Order Item', _gOrder, Icons.list_alt_rounded),
  _RDef('estimate', 'Estimate / Quotation', _gOrder, Icons.request_quote_rounded, sales: true),
  // Loan Accounts
  _RDef('loan', 'Loan Statement', _gLoan, Icons.account_balance_outlined),
];

// ═══════════════════════════════════════════════════════════════════════════
// Normalised rows used by many reports
// ═══════════════════════════════════════════════════════════════════════════
class _Entry {
  final DateTime? date;
  final String type; // Sale, Purchase, Payment-In, ...
  final String ref;
  final String party;
  final double amount;
  final double? received; // sales only
  final double? balance; // sales only
  final String mode;
  final String? branch; // normalised (kBranch1 / kBranch2)

  const _Entry({
    required this.date,
    required this.type,
    required this.ref,
    required this.party,
    required this.amount,
    required this.mode,
    required this.branch,
    this.received,
    this.balance,
  });
}

class _Line {
  final DateTime? date;
  final bool isSale;
  final String ref;
  final String party;
  final String name;
  final String? productId;
  final String hsn;
  final String unit;
  final double qty;
  final double gross;
  final double discount;
  final double taxable;
  final double taxPercent;
  final double tax;
  final double total;
  final String? branch;
  final bool interState;

  const _Line({
    required this.date,
    required this.isSale,
    required this.ref,
    required this.party,
    required this.name,
    required this.productId,
    required this.hsn,
    required this.unit,
    required this.qty,
    required this.gross,
    required this.discount,
    required this.taxable,
    required this.taxPercent,
    required this.tax,
    required this.total,
    required this.branch,
    required this.interState,
  });
}

/// One finished report: columns + rows + totals on top.
/// One line of the Balance Sheet (can be opened to show children).
class _BsNode {
  final String label;
  final double amount;
  final List<_BsNode> children;
  const _BsNode(this.label, this.amount, [this.children = const []]);
}

class _Out {
  final List<String> cols;
  final Set<int> numCols;
  final List<List<String>> rows;
  final List<MapEntry<String, String>> summary;
  final String? note;
  final Set<int> boldRows; // e.g. total lines in P&L
  // Balance Sheet only (two-column view instead of the table)
  final List<_BsNode>? bsLeft;
  final List<_BsNode>? bsRight;

  const _Out({
    required this.cols,
    required this.rows,
    this.numCols = const {},
    this.summary = const [],
    this.note,
    this.boldRows = const {},
    this.bsLeft,
    this.bsRight,
  });
}

enum _Quick {
  today,
  yesterday,
  thisWeek,
  lastWeek,
  thisMonth,
  lastMonth,
  thisQuarter,
  lastQuarter,
  thisYear,
  lastYear,
  thisFinYear,
  lastFinYear,
  all,
  custom,
}

// ═══════════════════════════════════════════════════════════════════════════
// Screen
// ═══════════════════════════════════════════════════════════════════════════
class DetailsReportsScreen extends StatefulWidget {
  final DateTimeRange? initialRange;
  final String? initialBranch;

  const DetailsReportsScreen({super.key, this.initialRange, this.initialBranch});

  @override
  State<DetailsReportsScreen> createState() => _DetailsReportsScreenState();
}

class _DetailsReportsScreenState extends State<DetailsReportsScreen> {
  // ── Theme ───────────────────────────────────────────────────────────────
  static const Color kNavy = Color(0xFF0A1628);
  static const Color kTeal = Color(0xFF00D4AA);
  static const Color kBlue = Color(0xFF2F6FE4);
  static const Color kRed = Color(0xFFE94D5F);
  static const Color kGreen = Color(0xFF00B894);
  static const Color kBorder = Color(0xFFE3E7EE);
  static const Color kHeaderBg = Color(0xFFF7F9FC);
  static const Color kBg = Color(0xFFF0F4F8);
  static const Color kText = Color(0xFF1F2937);
  static const Color kSub = Color(0xFF4B5563);
  static const Color kMute = Color(0xFF9CA3AF);

  // ── Data ────────────────────────────────────────────────────────────────
  bool _loading = true;
  String? _error;
  bool _canSales = false;
  bool _canPurchases = false;

  List<Invoice> _invoices = [];
  List<Purchase> _purchases = [];
  List<PaymentIn> _paymentIns = [];
  List<PaymentOut> _paymentOuts = [];
  List<SaleReturn> _saleReturns = [];
  List<PurchaseReturn> _purchaseReturns = [];
  List<SaleOrder> _saleOrders = [];
  List<PurchaseOrder> _purchaseOrders = [];
  List<Estimate> _estimates = [];
  List<Expense> _expenses = [];
  List<NewProduct> _newProducts = [];
  List<InventoryItem> _inventory = [];
  List<CustomerDetails> _customers = [];
  // Vyapar item cost (Stock Summary import) — used first for profit.
  Map<String, double> _vyCost = {};
  // Imported Vyapar Balance Sheet + which one the Balance Sheet shows.
  VyBsSnapshot? _vyBs;
  bool _bsVyapar = false;

  // Built once after load
  List<_Line> _lines = [];
  final Map<String, NewProduct> _npById = {};
  final Map<String, NewProduct> _npByName = {};
  final Map<String, double> _lastPurchasePrice = {};

  // ── Filters ─────────────────────────────────────────────────────────────
  _RDef? _selected;
  String _reportSearch = '';
  late DateTime _from;
  late DateTime _to;
  _Quick _quick = _Quick.thisMonth;
  String? _branch; // null = all firms
  String? _party;
  String? _item;
  bool _stockFromInventory = false;
  String _rowSearch = '';
  final TextEditingController _rowSearchCtrl = TextEditingController();
  final TextEditingController _reportSearchCtrl = TextEditingController();
  bool _exporting = false;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    if (widget.initialRange != null) {
      _from = _day(widget.initialRange!.start);
      _to = _day(widget.initialRange!.end);
      _quick = _matchQuick();
    } else {
      _from = DateTime(now.year, now.month, 1);
      _to = DateTime(now.year, now.month + 1, 0); // whole month like Vyapar
    }
    _branch = normalizeBranch(widget.initialBranch);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  @override
  void dispose() {
    _rowSearchCtrl.dispose();
    _reportSearchCtrl.dispose();
    super.dispose();
  }

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  Future<List<T>> _safe<T>(Future<List<T>> Function() f) async {
    try {
      return await f();
    } catch (e) {
      debugPrint('Details report load: $e');
      return <T>[];
    }
  }

  Future<void> _load({bool force = false}) async {
    final access = context.read<CurrentAccess>();
    _canSales = access.canAccessModule(RestrictedModules.invoices);
    _canPurchases = access.canAccessModule(RestrictedModules.purchases);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await Future.wait<List<dynamic>>([
        _canSales ? _safe(() => InvoiceService().fetchInvoices(forceRefresh: force)) : Future.value(<Invoice>[]),
        _canPurchases ? _safe(() => PurchaseService.getAllPurchases(forceRefresh: force)) : Future.value(<Purchase>[]),
        _canSales ? _safe(() => PaymentInService.getAllPaymentIns()) : Future.value(<PaymentIn>[]),
        _canPurchases ? _safe(() => PaymentOutService.getAllPaymentOuts()) : Future.value(<PaymentOut>[]),
        _canSales ? _safe(() => SaleReturnService.getAllSaleReturns()) : Future.value(<SaleReturn>[]),
        _canPurchases ? _safe(() => PurchaseReturnService.getAllPurchaseReturns()) : Future.value(<PurchaseReturn>[]),
        _canSales ? _safe(() => SaleOrderService.fetchOrders(forceRefresh: force)) : Future.value(<SaleOrder>[]),
        _canPurchases ? _safe(() => PurchaseOrderService.getAllPurchaseOrders(forceRefresh: force)) : Future.value(<PurchaseOrder>[]),
        _canSales ? _safe(() => EstimateService().fetchEstimates(forceRefresh: force)) : Future.value(<Estimate>[]),
        _safe(_loadExpenses),
        _safe(() => NewProductService.getNewProducts(forceRefresh: force)),
        _safe(() => InventoryService().getInventory(forceRefresh: force)),
        _safe(() => CustomerService().fetchCustomers(forceRefresh: force)),
      ]);
      _invoices = r[0].cast<Invoice>();
      _purchases = r[1].cast<Purchase>();
      _paymentIns = r[2].cast<PaymentIn>();
      _paymentOuts = r[3].cast<PaymentOut>();
      _saleReturns = r[4].cast<SaleReturn>();
      _purchaseReturns = r[5].cast<PurchaseReturn>();
      _saleOrders = r[6].cast<SaleOrder>();
      _purchaseOrders = r[7].cast<PurchaseOrder>();
      _estimates = r[8].cast<Estimate>();
      _expenses = r[9].cast<Expense>();
      _newProducts = r[10].cast<NewProduct>();
      _inventory = r[11].cast<InventoryItem>();
      _customers = r[12].cast<CustomerDetails>();
      try {
        _vyBs = await VyaparBalanceSheetService.load();
      } catch (e) {
        debugPrint('Vyapar balance sheet: $e');
      }
      try {
        _vyCost = await VyaparItemCostService.getCosts(forceRefresh: force);
      } catch (e) {
        debugPrint('Vyapar item costs: $e');
      }
      _buildIndexes();
      if (!mounted) return;
      setState(() => _loading = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  static Future<List<Expense>> _loadExpenses() async {
    final snap = await FirebaseFirestore.instance.collection('expenses').get();
    return snap.docs.map((d) => Expense.fromFirestore(d)).toList();
  }

  // ── Helpers ─────────────────────────────────────────────────────────────
  static String _k(String s) => s.trim().toLowerCase();

  /// Accepts dd-MM-yyyy, dd/MM/yyyy, yyyy-MM-dd, ISO strings.
  static DateTime? _parse(String? v) {
    if (v == null) return null;
    final t = v.trim();
    if (t.isEmpty) return null;
    final iso = DateTime.tryParse(t);
    if (iso != null) return iso;
    final p = t.split(RegExp(r'[-/. ]'));
    if (p.length < 3) return null;
    final a = int.tryParse(p[0]), b = int.tryParse(p[1]), c = int.tryParse(p[2]);
    if (a == null || b == null || c == null) return null;
    if (p[0].length == 4) return DateTime(a, b, c);
    if (b < 1 || b > 12) return null;
    return DateTime(c < 100 ? 2000 + c : c, b, a);
  }

  bool _inRange(DateTime? d) {
    if (d == null) return false;
    final x = _day(d);
    return !x.isBefore(_from) && !x.isAfter(_to);
  }

  bool _branchOk(String? raw) => _branch == null || normalizeBranch(raw) == _branch;

  static String _money(double v) {
    final neg = v < 0;
    final parts = v.abs().toStringAsFixed(2).split('.');
    var whole = parts[0];
    if (whole.length > 3) {
      final last3 = whole.substring(whole.length - 3);
      var rest = whole.substring(0, whole.length - 3);
      final groups = <String>[];
      while (rest.length > 2) {
        groups.insert(0, rest.substring(rest.length - 2));
        rest = rest.substring(0, rest.length - 2);
      }
      if (rest.isNotEmpty) groups.insert(0, rest);
      whole = '${groups.join(',')},$last3';
    }
    return '${neg ? '-' : ''}₹$whole.${parts[1]}';
  }

  static String _qty(double v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  static String _date(DateTime? d) => d == null
      ? '--'
      : '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';

  static String _pct(double v) => '${v.toStringAsFixed(1)}%';

  String _firm(String? raw) => raw == null || raw.isEmpty ? '--' : branchDisplayName(raw);

  double _received(Invoice i) {
    final paid = i.amountPaid;
    if (paid <= 0 && i.status == 'Paid') return i.displayAmount;
    return paid.clamp(0, i.displayAmount).toDouble();
  }

  double _invBalance(Invoice i) => (i.displayAmount - _received(i)).clamp(0, double.infinity).toDouble();

  static bool _isInter(String? pos, bool flag) {
    if (flag) return true;
    final p = (pos ?? '').trim().toLowerCase();
    return p.isNotEmpty && p != 'tamil nadu' && p != 'tn' && p != '33';
  }

  void _buildIndexes() {
    _npById.clear();
    _npByName.clear();
    _lastPurchasePrice.clear();
    for (final p in _newProducts) {
      _npById[p.productId] = p;
      _npByName.putIfAbsent(_k(p.productName), () => p);
    }

    final lines = <_Line>[];
    for (final inv in _invoices) {
      final d = inv.purchaseDateTime ?? inv.addedAt;
      final party = inv.customer?.name.isNotEmpty == true ? inv.customer!.name : inv.vendorName;
      final inter = _isInter(inv.customer?.placeOfSupply, inv.isInterState);
      if (inv.usesLineItems) {
        for (final li in inv.lineItems) {
          lines.add(_fromLineItem(li, d, true, inv.invoiceNo, party, inv.branch, inter));
        }
      } else if (inv.productName.isNotEmpty) {
        final taxable = inv.subtotal;
        lines.add(_Line(
          date: d,
          isSale: true,
          ref: inv.invoiceNo,
          party: party,
          name: inv.productName,
          productId: null,
          hsn: '',
          unit: '',
          qty: inv.quantity.toDouble(),
          gross: taxable,
          discount: 0,
          taxable: taxable,
          taxPercent: 0,
          tax: inv.totalTax,
          total: inv.displayAmount,
          branch: normalizeBranch(inv.branch),
          interState: inter,
        ));
      }
    }
    final sortedPurchases = [..._purchases]
      ..sort((a, b) => (_parse(a.purchaseDate) ?? a.createdAt ?? DateTime(2000))
          .compareTo(_parse(b.purchaseDate) ?? b.createdAt ?? DateTime(2000)));
    for (final p in sortedPurchases) {
      final d = _parse(p.purchaseDate) ?? p.createdAt;
      final party = p.displayVendorName;
      final inter = _isInter(p.stateOfSupply, false);
      if (p.usesLineItems) {
        for (final li in p.lineItems) {
          lines.add(_fromLineItem(li, d, false, p.invoiceNumber, party, p.branch, inter));
          if (li.unitPrice > 0) _lastPurchasePrice[_k(li.description)] = li.unitPrice;
        }
      } else if (p.productName.isNotEmpty) {
        final total = p.cost * p.quantity;
        lines.add(_Line(
          date: d,
          isSale: false,
          ref: p.invoiceNumber,
          party: party,
          name: p.productName,
          productId: null,
          hsn: '',
          unit: '',
          qty: p.quantity.toDouble(),
          gross: total,
          discount: 0,
          taxable: total,
          taxPercent: 0,
          tax: 0,
          total: total,
          branch: normalizeBranch(p.branch),
          interState: inter,
        ));
        if (p.cost > 0) _lastPurchasePrice[_k(p.productName)] = p.cost;
      }
    }
    _lines = lines;
  }

  _Line _fromLineItem(InvoiceLineItem li, DateTime? d, bool sale, String ref,
      String party, String? branch, bool inter) =>
      _Line(
        date: d,
        isSale: sale,
        ref: ref,
        party: party,
        name: li.description.trim().isEmpty ? '(no name)' : li.description.trim(),
        productId: li.newProductId,
        hsn: (li.hsnCode ?? '').trim(),
        unit: li.unit,
        qty: li.quantity.toDouble(),
        gross: li.grossAmount,
        discount: li.discountAmount,
        taxable: li.taxableAmount,
        taxPercent: li.taxPercent,
        tax: li.taxAmount,
        total: li.lineTotal,
        branch: normalizeBranch(branch),
        interState: inter,
      );

  NewProduct? _npFor(_Line l) =>
      (l.productId != null ? _npById[l.productId] : null) ?? _npByName[_k(l.name)];

  double _unitCost(_Line l) {
    final np = _npFor(l);
    if (np != null && np.purchaseCost > 0) return np.purchaseCost;
    return _lastPurchasePrice[_k(l.name)] ?? 0;
  }

  String _categoryOf(_Line l) {
    final np = _npFor(l);
    final c = np?.category.trim() ?? '';
    return c.isEmpty ? 'Uncategorised' : c;
  }

  // Filtered sources ─────────────────────────────────────────────────────
  Iterable<Invoice> get _sales => _invoices.where(
          (i) => _branchOk(i.branch) && _inRange(i.purchaseDateTime ?? i.addedAt));
  Iterable<Purchase> get _purch => _purchases.where(
          (p) => _branchOk(p.branch) && _inRange(_parse(p.purchaseDate) ?? p.createdAt));
  Iterable<_Line> get _rangeLines => _lines.where((l) => _branchOk(l.branch) && _inRange(l.date));

  String _partyOfInv(Invoice i) =>
      i.customer?.name.isNotEmpty == true ? i.customer!.name : i.vendorName;

  /// Every document as one row (Day Book / All Transactions).
  List<_Entry> _entries({bool ranged = true}) {
    bool ok(DateTime? d, String? b) => _branchOk(b) && (!ranged || _inRange(d));
    final out = <_Entry>[];
    for (final i in _invoices) {
      final d = i.purchaseDateTime ?? i.addedAt;
      if (!ok(d, i.branch)) continue;
      out.add(_Entry(
          date: d,
          type: 'Sale',
          ref: i.invoiceNo,
          party: _partyOfInv(i),
          amount: i.displayAmount,
          received: _received(i),
          balance: _invBalance(i),
          mode: i.paymentMode,
          branch: normalizeBranch(i.branch)));
    }
    for (final p in _purchases) {
      final d = _parse(p.purchaseDate) ?? p.createdAt;
      if (!ok(d, p.branch)) continue;
      out.add(_Entry(
          date: d,
          type: 'Purchase',
          ref: p.invoiceNumber,
          party: p.displayVendorName,
          amount: p.displayAmount,
          mode: p.paymentType,
          branch: normalizeBranch(p.branch)));
    }
    for (final x in _paymentIns) {
      final d = _parse(x.paymentDate) ?? x.createdAt;
      if (!ok(d, x.branch)) continue;
      out.add(_Entry(
          date: d,
          type: 'Payment-In',
          ref: x.referenceNumber,
          party: x.customerName,
          amount: x.amount,
          mode: x.paymentMode,
          branch: normalizeBranch(x.branch)));
    }
    for (final x in _paymentOuts) {
      final d = _parse(x.paymentDate) ?? x.createdAt;
      if (!ok(d, x.branch)) continue;
      out.add(_Entry(
          date: d,
          type: 'Payment-Out',
          ref: x.referenceNumber,
          party: x.vendorName,
          amount: x.amount,
          mode: x.paymentMode,
          branch: normalizeBranch(x.branch)));
    }
    for (final x in _saleReturns) {
      final d = _parse(x.returnDate) ?? x.createdAt;
      if (!ok(d, x.branch)) continue;
      out.add(_Entry(
          date: d,
          type: 'Sale Return',
          ref: x.referenceInvoice,
          party: x.customerName,
          amount: x.amount,
          mode: '',
          branch: normalizeBranch(x.branch)));
    }
    for (final x in _purchaseReturns) {
      final d = _parse(x.returnDate) ?? x.createdAt;
      if (!ok(d, x.branch)) continue;
      out.add(_Entry(
          date: d,
          type: 'Purchase Return',
          ref: x.referenceInvoice,
          party: x.vendorName,
          amount: x.amount,
          mode: '',
          branch: normalizeBranch(x.branch)));
    }
    for (final x in _expenses) {
      final d = _parse(x.expenseDate) ?? x.createdAt;
      if (!ok(d, x.branch)) continue;
      out.add(_Entry(
          date: d,
          type: 'Expense',
          ref: x.category,
          party: x.paidTo,
          amount: x.amount,
          mode: '',
          branch: normalizeBranch(x.branch)));
    }
    out.sort((a, b) {
      final da = a.date, db = b.date;
      if (da == null && db == null) return 0;
      if (da == null) return 1;
      if (db == null) return -1;
      return db.compareTo(da);
    });
    return out;
  }

  /// All party names seen anywhere (for the Party picker).
  List<String> get _partyNames {
    final seen = <String, String>{};
    void add(String? n) {
      final t = (n ?? '').trim();
      if (t.isEmpty) return;
      seen.putIfAbsent(_k(t), () => t);
    }

    for (final c in _customers) {
      add(c.name);
    }
    for (final i in _invoices) {
      add(_partyOfInv(i));
    }
    for (final p in _purchases) {
      add(p.displayVendorName);
    }
    for (final x in _paymentIns) {
      add(x.customerName);
    }
    for (final x in _paymentOuts) {
      add(x.vendorName);
    }
    final list = seen.values.toList()..sort((a, b) => _k(a).compareTo(_k(b)));
    return list;
  }

  List<String> get _itemNames {
    final seen = <String, String>{};
    for (final p in _newProducts) {
      seen.putIfAbsent(_k(p.productName), () => p.productName);
    }
    for (final l in _lines) {
      seen.putIfAbsent(_k(l.name), () => l.name);
    }
    final list = seen.values.toList()..sort((a, b) => _k(a).compareTo(_k(b)));
    return list;
  }

  // ═══════════════════════════════════════════════════════════════════════
  // REPORT BUILDERS
  // ═══════════════════════════════════════════════════════════════════════
  _Out _build(_RDef r) {
    switch (r.id) {
      case 'sale':
        return _rSale();
      case 'purchase':
        return _rPurchase();
      case 'daybook':
      case 'alltxn':
        return _rAllTxn();
      case 'pnl':
        return _rPnl();
      case 'billprofit':
        return _rBillProfit();
      case 'cashflow':
        return _rCashFlow();
      case 'trial':
        return _rTrialBalance();
      case 'bs':
        return _rBalanceSheet();
      case 'partygroup':
        return _rPartyGroup();
      case 'gstr9':
        return _rGstr9();
      case 'sac':
        return _rSac();
      case 'itembatch':
        return _rEmpty(['Item', 'Batch No', 'Mfg Date', 'Exp Date', 'Qty'],
            'Batch numbers are not saved for items in this app, so there is nothing to show yet.');
      case 'itemserial':
        return _rItemSerial();
      case 'bank':
        return _rBank();
      case 'gstreport':
        return _rGstReport();
      case 'form27eq':
        return _rEmpty(['Date', 'Party', 'PAN', 'Collection Code', 'Amount', 'TCS Rate', 'TCS Collected'],
            'TCS is not recorded on sales in this app, so Form 27EQ has no entries.');
      case 'tcsrec':
        return _rEmpty(['Date', 'Ref No', 'Party', 'Amount', 'TCS Rate', 'TCS Receivable'],
            'TCS is not recorded on purchases in this app.');
      case 'tdspay':
        return _rEmpty(['Date', 'Ref No', 'Party', 'Section', 'Amount', 'TDS Rate', 'TDS Payable'],
            'TDS is not recorded on purchases / payments in this app.');
      case 'tdsrec':
        return _rEmpty(['Date', 'Ref No', 'Party', 'Section', 'Amount', 'TDS Rate', 'TDS Receivable'],
            'TDS is not recorded on sales in this app.');
      case 'expenseitem':
        return _rExpenseItem();
      case 'orders':
        return _rOrders();
      case 'orderitems':
        return _rOrderItems();
      case 'loan':
        return _rEmpty(['Date', 'Type', 'Ref No', 'Principal', 'Interest', 'Balance'],
            'No loan accounts are kept in this app yet.');
      case 'salereturn':
        return _rSaleReturn();
      case 'purchasereturn':
        return _rPurchaseReturn();
      case 'partystatement':
        return _rPartyStatement();
      case 'partypnl':
        return _rPartyPnl();
      case 'allparties':
        return _rAllParties();
      case 'partyitem':
        return _rPartyItem();
      case 'salepurchaseparty':
        return _rSalePurchaseParty();
      case 'gstr1':
        return _rGstr(sales: true);
      case 'gstr2':
        return _rGstr(sales: false);
      case 'gstr3b':
        return _rGstr3b();
      case 'hsn':
        return _rHsn();
      case 'taxrate':
        return _rTaxRate();
      case 'stocksummary':
        return _rStockSummary();
      case 'itemparty':
        return _rItemParty();
      case 'itempnl':
        return _rItemPnl();
      case 'catpnl':
        return _rCategoryPnl();
      case 'lowstock':
        return _rLowStock();
      case 'stockdetail':
        return _rStockDetail();
      case 'itemdetail':
        return _rItemDetail();
      case 'categorysp':
        return _rCategorySp();
      case 'categorystock':
        return _rCategoryStock();
      case 'itemdiscount':
        return _rItemDiscount();
      case 'discount':
        return _rDiscount();
      case 'receivables':
        return _rReceivables();
      case 'payables':
        return _rPayables();
      case 'expense':
        return _rExpense();
      case 'expensecat':
        return _rExpenseCat();
      case 'estimate':
        return _rEstimate();
    }
    return const _Out(cols: ['Info'], rows: [['Report not available']]);
  }

  // ── Transaction ─────────────────────────────────────────────────────────
  _Out _rSale() {
    final list = _sales.toList()
      ..sort((a, b) => (b.purchaseDateTime ?? DateTime(2000)).compareTo(a.purchaseDateTime ?? DateTime(2000)));
    double t = 0, rc = 0, bal = 0, tax = 0;
    final rows = <List<String>>[];
    for (final i in list) {
      final total = i.displayAmount, r = _received(i), b = _invBalance(i);
      t += total;
      rc += r;
      bal += b;
      tax += i.totalTax;
      rows.add([
        _date(i.purchaseDateTime ?? i.addedAt),
        i.invoiceNo,
        _partyOfInv(i),
        _firm(i.branch),
        i.paymentMode,
        _money(total),
        _money(r),
        _money(b),
        b <= 0.01 ? 'Paid' : (r > 0 ? 'Partial' : 'Unpaid'),
      ]);
    }
    return _Out(
      cols: ['Date', 'Invoice No', 'Party', 'Firm', 'Payment Type', 'Total', 'Received', 'Balance', 'Status'],
      numCols: {5, 6, 7},
      rows: rows,
      summary: [
        MapEntry('Invoices', '${list.length}'),
        MapEntry('Total Sale', _money(t)),
        MapEntry('Received', _money(rc)),
        MapEntry('Balance Due', _money(bal)),
        MapEntry('Tax', _money(tax)),
      ],
    );
  }

  _Out _rPurchase() {
    final list = _purch.toList()
      ..sort((a, b) => (_parse(b.purchaseDate) ?? DateTime(2000)).compareTo(_parse(a.purchaseDate) ?? DateTime(2000)));
    double t = 0, tax = 0;
    int q = 0;
    final rows = <List<String>>[];
    for (final p in list) {
      t += p.displayAmount;
      tax += p.totalTax;
      q += p.displayQuantity;
      rows.add([
        _date(_parse(p.purchaseDate) ?? p.createdAt),
        p.invoiceNumber,
        p.displayVendorName,
        _firm(p.branch),
        p.paymentType,
        p.displayProductName,
        '${p.displayQuantity}',
        _money(p.totalTax),
        _money(p.displayAmount),
      ]);
    }
    return _Out(
      cols: ['Date', 'Bill No', 'Party', 'Firm', 'Payment Type', 'Items', 'Qty', 'Tax', 'Total'],
      numCols: {6, 7, 8},
      rows: rows,
      summary: [
        MapEntry('Bills', '${list.length}'),
        MapEntry('Total Purchase', _money(t)),
        MapEntry('Tax (ITC)', _money(tax)),
        MapEntry('Total Qty', '$q'),
      ],
    );
  }

  /// Money that really came in / went out in the range.
  ({double inn, double out}) _cashTotals() {
    double inn = 0, out = 0;
    for (final i in _invoices) {
      if (!_branchOk(i.branch)) continue;
      if (i.payments.isEmpty) {
        if (i.status == 'Paid' && _inRange(i.purchaseDateTime ?? i.addedAt)) inn += i.displayAmount;
        continue;
      }
      for (final p in i.payments) {
        if (_inRange(p.date)) inn += p.amount;
      }
    }
    for (final x in _paymentIns) {
      if (_branchOk(x.branch) && _inRange(_parse(x.paymentDate) ?? x.createdAt)) inn += x.advanceAmount;
    }
    for (final x in _paymentOuts) {
      if (_branchOk(x.branch) && _inRange(_parse(x.paymentDate) ?? x.createdAt)) out += x.amount;
    }
    for (final x in _expenses) {
      if (_branchOk(x.branch) && _inRange(_parse(x.expenseDate) ?? x.createdAt)) out += x.amount;
    }
    return (inn: inn, out: out);
  }

  _Out _rAllTxn() {
    final list = _entries();
    final rows = <List<String>>[];
    final byType = <String, double>{};
    for (final e in list) {
      byType[e.type] = (byType[e.type] ?? 0.0) + e.amount;
      rows.add([
        _date(e.date),
        e.type,
        e.ref.isEmpty ? '--' : e.ref,
        e.party,
        _firm(e.branch),
        e.mode.isEmpty ? '--' : e.mode,
        _money(e.amount),
        e.received == null ? '' : _money(e.received!),
        e.balance == null ? '' : _money(e.balance!),
      ]);
    }
    final cash = _cashTotals();
    return _Out(
      cols: ['Date', 'Type', 'Ref No', 'Party', 'Firm', 'Payment Type', 'Total', 'Received', 'Balance'],
      numCols: {6, 7, 8},
      rows: rows,
      summary: [
        MapEntry('Transactions', '${list.length}'),
        MapEntry('Money In', _money(cash.inn)),
        MapEntry('Money Out', _money(cash.out)),
        for (final e in byType.entries) MapEntry(e.key, _money(e.value)),
      ],
      note: _selected?.id == 'daybook' ? 'Day Book: set From and To to the same day to see one day.' : null,
    );
  }

  _Out _rPnl() {
    double saleTaxable = 0, saleTax = 0, purTaxable = 0, purTax = 0, shippingIn = 0;
    for (final i in _sales) {
      saleTaxable += i.subtotal;
      saleTax += i.totalTax + i.shippingTaxAmount;
      shippingIn += i.shipping;
    }
    for (final p in _purch) {
      purTaxable += p.subtotal;
      purTax += p.totalTax;
    }
    double sr = 0, pr = 0, exp = 0;
    for (final x in _saleReturns) {
      if (_branchOk(x.branch) && _inRange(_parse(x.returnDate) ?? x.createdAt)) sr += x.amount;
    }
    for (final x in _purchaseReturns) {
      if (_branchOk(x.branch) && _inRange(_parse(x.returnDate) ?? x.createdAt)) pr += x.amount;
    }
    final expByCat = <String, double>{};
    for (final x in _expenses) {
      if (_branchOk(x.branch) && _inRange(_parse(x.expenseDate) ?? x.createdAt)) {
        exp += x.amount;
        final c = x.category.trim().isEmpty ? 'Other' : x.category.trim();
        expByCat[c] = (expByCat[c] ?? 0.0) + x.amount;
      }
    }
    double costSold = 0, saleLinesTaxable = 0;
    for (final l in _rangeLines.where((l) => l.isSale)) {
      costSold += l.qty * _unitCost(l);
      saleLinesTaxable += l.taxable;
    }
    final netSales = saleTaxable + shippingIn - sr;
    final netPurch = purTaxable - pr;
    final gross = netSales - netPurch;
    final net = gross - exp;
    final itemProfit = saleLinesTaxable - costSold;

    final rows = <List<String>>[];
    final bold = <int>{};
    void row(String a, double v, {bool b = false}) {
      if (b) bold.add(rows.length);
      rows.add([a, _money(v)]);
    }

    row('Sale (+) (without tax)', saleTaxable);
    row('Shipping charged on sales (+)', shippingIn);
    row('Sale Return (−)', -sr);
    row('Net Sales', netSales, b: true);
    row('Purchase (−) (without tax)', -purTaxable);
    row('Purchase Return (+)', pr);
    row('Net Purchase', -netPurch, b: true);
    row('Gross Profit (Net Sales − Net Purchase)', gross, b: true);
    for (final e in expByCat.entries) {
      row('Expense: ${e.key} (−)', -e.value);
    }
    row('Total Expenses (−)', -exp, b: true);
    row('NET PROFIT / LOSS', net, b: true);
    rows.add(['', '']);
    row('Profit on items sold (sale − purchase cost)', itemProfit, b: true);
    row('GST collected on sales (payable)', saleTax);
    row('GST paid on purchases (ITC)', purTax);
    row('Net GST payable', saleTax - purTax);

    return _Out(
      cols: ['Particulars', 'Amount'],
      numCols: {1},
      rows: rows,
      boldRows: bold,
      summary: [
        MapEntry('Net Sales', _money(netSales)),
        MapEntry('Net Purchase', _money(netPurch)),
        MapEntry('Expenses', _money(exp)),
        MapEntry(net >= 0 ? 'Net Profit' : 'Net Loss', _money(net)),
      ],
      note: 'Amounts are without GST. Opening / closing stock is not part of this '
          'report; "Profit on items sold" uses each item\'s purchase price.',
    );
  }

  _Out _rBillProfit() {
    final byRef = <String, List<_Line>>{};
    for (final l in _rangeLines.where((l) => l.isSale)) {
      byRef.putIfAbsent(l.ref, () => []).add(l);
    }
    final rows = <List<String>>[];
    double ts = 0, tc = 0;
    final refs = byRef.keys.toList()
      ..sort((a, b) => (byRef[b]!.first.date ?? DateTime(2000)).compareTo(byRef[a]!.first.date ?? DateTime(2000)));
    for (final ref in refs) {
      final ls = byRef[ref]!;
      final sale = ls.fold(0.0, (s, l) => s + l.taxable);
      final cost = ls.fold(0.0, (s, l) => s + l.qty * _unitCost(l));
      ts += sale;
      tc += cost;
      final profit = sale - cost;
      rows.add([
        _date(ls.first.date),
        ref,
        ls.first.party,
        _money(sale),
        _money(cost),
        _money(profit),
        sale == 0 ? '--' : _pct(profit / sale * 100),
      ]);
    }
    return _Out(
      cols: ['Date', 'Invoice No', 'Party', 'Sale (w/o tax)', 'Purchase Cost', 'Profit', 'Profit %'],
      numCols: {3, 4, 5, 6},
      rows: rows,
      summary: [
        MapEntry('Bills', '${refs.length}'),
        MapEntry('Sale', _money(ts)),
        MapEntry('Cost', _money(tc)),
        MapEntry('Profit', _money(ts - tc)),
      ],
      note: 'Cost = item purchase price from New Products / last purchase. Items with no purchase price count as 0 cost.',
    );
  }

  _Out _rCashFlow() {
    final ev = <({DateTime d, String type, String ref, String party, String mode, double inn, double out})>[];
    for (final i in _invoices) {
      if (!_branchOk(i.branch)) continue;
      if (i.payments.isEmpty) {
        final d = i.purchaseDateTime ?? i.addedAt;
        if (i.status == 'Paid' && _inRange(d) && d != null) {
          ev.add((d: d, type: 'Sale (paid)', ref: i.invoiceNo, party: _partyOfInv(i), mode: i.paymentMode, inn: i.displayAmount, out: 0.0));
        }
        continue;
      }
      for (final p in i.payments) {
        if (_inRange(p.date)) {
          ev.add((d: p.date, type: 'Sale payment', ref: i.invoiceNo, party: _partyOfInv(i), mode: p.method, inn: p.amount, out: 0.0));
        }
      }
    }
    for (final x in _paymentIns) {
      final d = _parse(x.paymentDate) ?? x.createdAt;
      if (_branchOk(x.branch) && _inRange(d) && d != null && x.advanceAmount > 0) {
        ev.add((d: d, type: 'Payment-In (advance)', ref: x.referenceNumber, party: x.customerName, mode: x.paymentMode, inn: x.advanceAmount, out: 0.0));
      }
    }
    for (final x in _paymentOuts) {
      final d = _parse(x.paymentDate) ?? x.createdAt;
      if (_branchOk(x.branch) && _inRange(d) && d != null) {
        ev.add((d: d, type: 'Payment-Out', ref: x.referenceNumber, party: x.vendorName, mode: x.paymentMode, inn: 0.0, out: x.amount));
      }
    }
    for (final x in _expenses) {
      final d = _parse(x.expenseDate) ?? x.createdAt;
      if (_branchOk(x.branch) && _inRange(d) && d != null) {
        ev.add((d: d, type: 'Expense', ref: x.category, party: x.paidTo, mode: '', inn: 0.0, out: x.amount));
      }
    }
    ev.sort((a, b) => a.d.compareTo(b.d));
    double run = 0, ti = 0, to = 0;
    final byMode = <String, double>{};
    final rows = <List<String>>[];
    for (final e in ev) {
      run += e.inn - e.out;
      ti += e.inn;
      to += e.out;
      final m = e.mode.isEmpty ? 'Other' : e.mode;
      byMode[m] = (byMode[m] ?? 0.0) + e.inn - e.out;
      rows.add([
        _date(e.d),
        e.type,
        e.ref.isEmpty ? '--' : e.ref,
        e.party,
        e.mode.isEmpty ? '--' : e.mode,
        e.inn == 0 ? '' : _money(e.inn),
        e.out == 0 ? '' : _money(e.out),
        _money(run),
      ]);
    }
    return _Out(
      cols: ['Date', 'Type', 'Ref', 'Party', 'Mode', 'Cash In', 'Cash Out', 'Running Total'],
      numCols: {5, 6, 7},
      rows: rows,
      summary: [
        MapEntry('Cash In', _money(ti)),
        MapEntry('Cash Out', _money(to)),
        MapEntry('Net Cash Flow', _money(ti - to)),
        for (final e in byMode.entries) MapEntry('Net · ${e.key}', _money(e.value)),
      ],
    );
  }

  _Out _rSaleReturn() {
    final list = _saleReturns.where((x) => _branchOk(x.branch) && _inRange(_parse(x.returnDate) ?? x.createdAt)).toList();
    double t = 0;
    int q = 0;
    final rows = list.map((x) {
      t += x.amount;
      q += x.quantity;
      return [_date(_parse(x.returnDate) ?? x.createdAt), x.referenceInvoice, x.customerName, x.productName, '${x.quantity}', x.reason, _firm(x.branch), _money(x.amount)];
    }).toList();
    return _Out(
      cols: ['Date', 'Ref Invoice', 'Party', 'Item', 'Qty', 'Reason', 'Firm', 'Amount'],
      numCols: {4, 7},
      rows: rows,
      summary: [MapEntry('Returns', '${list.length}'), MapEntry('Qty', '$q'), MapEntry('Amount', _money(t))],
    );
  }

  _Out _rPurchaseReturn() {
    final list = _purchaseReturns.where((x) => _branchOk(x.branch) && _inRange(_parse(x.returnDate) ?? x.createdAt)).toList();
    double t = 0;
    int q = 0;
    final rows = list.map((x) {
      t += x.amount;
      q += x.quantity;
      return [_date(_parse(x.returnDate) ?? x.createdAt), x.referenceInvoice, x.vendorName, x.productName, '${x.quantity}', x.reason, _firm(x.branch), _money(x.amount)];
    }).toList();
    return _Out(
      cols: ['Date', 'Ref Bill', 'Party', 'Item', 'Qty', 'Reason', 'Firm', 'Amount'],
      numCols: {4, 7},
      rows: rows,
      summary: [MapEntry('Returns', '${list.length}'), MapEntry('Qty', '$q'), MapEntry('Amount', _money(t))],
    );
  }

  // ── Party ───────────────────────────────────────────────────────────────
  /// Ledger moves for one party. +ve = they owe us, −ve = we owe them.
  List<({DateTime? d, String type, String ref, double debit, double credit})> _ledger(String party) {
    final k = _k(party);
    final out = <({DateTime? d, String type, String ref, double debit, double credit})>[];
    for (final i in _invoices) {
      if (_k(_partyOfInv(i)) != k || !_branchOk(i.branch)) continue;
      final d = i.purchaseDateTime ?? i.addedAt;
      out.add((d: d, type: 'Sale', ref: i.invoiceNo, debit: i.displayAmount, credit: 0.0));
      if (i.payments.isEmpty && i.status == 'Paid') {
        out.add((d: d, type: 'Payment received', ref: i.invoiceNo, debit: 0.0, credit: i.displayAmount));
      }
      for (final p in i.payments) {
        out.add((d: p.date, type: 'Payment received (${p.method})', ref: i.invoiceNo, debit: 0.0, credit: p.amount));
      }
    }
    for (final x in _paymentIns) {
      if (_k(x.customerName) != k || !_branchOk(x.branch) || x.advanceAmount <= 0) continue;
      out.add((d: _parse(x.paymentDate) ?? x.createdAt, type: 'Payment-In advance', ref: x.referenceNumber, debit: 0.0, credit: x.advanceAmount));
    }
    for (final x in _saleReturns) {
      if (_k(x.customerName) != k || !_branchOk(x.branch)) continue;
      out.add((d: _parse(x.returnDate) ?? x.createdAt, type: 'Sale Return', ref: x.referenceInvoice, debit: 0.0, credit: x.amount));
    }
    for (final p in _purchases) {
      if (_k(p.displayVendorName) != k || !_branchOk(p.branch)) continue;
      out.add((d: _parse(p.purchaseDate) ?? p.createdAt, type: 'Purchase', ref: p.invoiceNumber, debit: 0.0, credit: p.displayAmount));
    }
    for (final x in _paymentOuts) {
      if (_k(x.vendorName) != k || !_branchOk(x.branch)) continue;
      out.add((d: _parse(x.paymentDate) ?? x.createdAt, type: 'Payment-Out (${x.paymentMode})', ref: x.referenceNumber, debit: x.amount, credit: 0.0));
    }
    for (final x in _purchaseReturns) {
      if (_k(x.vendorName) != k || !_branchOk(x.branch)) continue;
      out.add((d: _parse(x.returnDate) ?? x.createdAt, type: 'Purchase Return', ref: x.referenceInvoice, debit: x.amount, credit: 0.0));
    }
    out.sort((a, b) => (a.d ?? DateTime(2000)).compareTo(b.d ?? DateTime(2000)));
    return out;
  }

  _Out _needPick(String what) => _Out(
    cols: const ['Info'],
    rows: [
      ['Select a $what above to see this report.']
    ],
  );

  _Out _rPartyStatement() {
    final party = _party;
    if (party == null) return _needPick('party');
    final all = _ledger(party);
    double opening = 0, td = 0, tc = 0;
    final rows = <List<String>>[];
    for (final m in all) {
      final d = m.d == null ? null : _day(m.d!);
      if (d != null && d.isBefore(_from)) {
        opening += m.debit - m.credit;
      }
    }
    double run = opening;
    rows.add(['', 'Opening Balance', '', '', '', _balLabel(opening)]);
    for (final m in all) {
      if (!_inRange(m.d)) continue;
      run += m.debit - m.credit;
      td += m.debit;
      tc += m.credit;
      rows.add([
        _date(m.d),
        m.type,
        m.ref.isEmpty ? '--' : m.ref,
        m.debit == 0 ? '' : _money(m.debit),
        m.credit == 0 ? '' : _money(m.credit),
        _balLabel(run),
      ]);
    }
    rows.add(['', 'Closing Balance', '', _money(td), _money(tc), _balLabel(run)]);
    return _Out(
      cols: ['Date', 'Type', 'Ref No', 'Debit (+)', 'Credit (−)', 'Balance'],
      numCols: {3, 4, 5},
      rows: rows,
      boldRows: {0, rows.length - 1},
      summary: [
        MapEntry('Opening', _balLabel(opening)),
        MapEntry('Total Debit', _money(td)),
        MapEntry('Total Credit', _money(tc)),
        MapEntry('Closing', _balLabel(run)),
      ],
      note: 'Receivable = party owes you. Payable = you owe the party.',
    );
  }

  String _balLabel(double v) {
    if (v.abs() < 0.005) return _money(0);
    return v > 0 ? '${_money(v)} Receivable' : '${_money(-v)} Payable';
  }

  _Out _rPartyPnl() {
    final m = <String, ({String name, double sale, double cost, int bills})>{};
    final refsSeen = <String, Set<String>>{};
    for (final l in _rangeLines.where((l) => l.isSale)) {
      final k = _k(l.party);
      final cur = m[k] ?? (name: l.party, sale: 0.0, cost: 0.0, bills: 0);
      final refs = refsSeen.putIfAbsent(k, () => <String>{});
      final newBill = refs.add(l.ref);
      m[k] = (name: cur.name, sale: cur.sale + l.taxable, cost: cur.cost + l.qty * _unitCost(l), bills: cur.bills + (newBill ? 1 : 0));
    }
    final list = m.values.toList()..sort((a, b) => (b.sale - b.cost).compareTo(a.sale - a.cost));
    double ts = 0, tc = 0;
    final rows = list.map((e) {
      ts += e.sale;
      tc += e.cost;
      final p = e.sale - e.cost;
      return [e.name, '${e.bills}', _money(e.sale), _money(e.cost), _money(p), e.sale == 0 ? '--' : _pct(p / e.sale * 100)];
    }).toList();
    return _Out(
      cols: ['Party', 'Bills', 'Sale (w/o tax)', 'Purchase Cost', 'Profit', 'Profit %'],
      numCols: {1, 2, 3, 4, 5},
      rows: rows,
      summary: [MapEntry('Parties', '${list.length}'), MapEntry('Sale', _money(ts)), MapEntry('Profit', _money(ts - tc))],
    );
  }

  /// All-time balance per party: (+) receivable, (−) payable.
  Map<String, ({String name, String phone, double receivable, double payable, bool customer, bool vendor})> _partyBalances() {
    final m = <String, ({String name, String phone, double receivable, double payable, bool customer, bool vendor})>{};
    void touch(String name, {String phone = '', double rec = 0, double pay = 0, bool cust = false, bool vend = false}) {
      final t = name.trim();
      if (t.isEmpty) return;
      final k = _k(t);
      final c = m[k] ?? (name: t, phone: '', receivable: 0.0, payable: 0.0, customer: false, vendor: false);
      m[k] = (
      name: c.name,
      phone: c.phone.isNotEmpty ? c.phone : phone,
      receivable: c.receivable + rec,
      payable: c.payable + pay,
      customer: c.customer || cust,
      vendor: c.vendor || vend,
      );
    }

    for (final c in _customers) {
      touch(c.name, phone: c.phone ?? '', cust: true);
    }
    for (final i in _invoices) {
      if (!_branchOk(i.branch)) continue;
      touch(_partyOfInv(i), phone: i.customer?.phone ?? '', rec: _invBalance(i), cust: true);
    }
    for (final x in _paymentIns) {
      if (!_branchOk(x.branch)) continue;
      touch(x.customerName, phone: x.phone, rec: -x.advanceAmount, cust: true);
    }
    for (final x in _saleReturns) {
      if (!_branchOk(x.branch)) continue;
      // Like Vyapar: only the part not yet refunded is owed to the party.
      final m = RegExp(r'Balance to pay:\s*([0-9.]+)').firstMatch(x.reason);
      final due = m == null ? 0.0 : (double.tryParse(m.group(1)!) ?? 0.0);
      touch(x.customerName, rec: -due, cust: true);
    }
    for (final p in _purchases) {
      if (!_branchOk(p.branch)) continue;
      // Like Vyapar: a purchase is paid when saved — only an imported
      // "Balance due in Vyapar: X" stays payable.
      final m = RegExp(r'Balance due in Vyapar:\s*([0-9.]+)').firstMatch(p.description ?? '');
      final due = m == null ? 0.0 : (double.tryParse(m.group(1)!) ?? 0.0);
      touch(p.displayVendorName, phone: p.partyPhone ?? p.party?.phone ?? '', pay: due, vend: true);
    }
    for (final x in _paymentOuts) {
      if (!_branchOk(x.branch)) continue;
      touch(x.vendorName, pay: -x.amount, vend: true);
    }
    for (final x in _purchaseReturns) {
      if (!_branchOk(x.branch)) continue;
      // Purchase return money is taken back at once (paid purchases).
      touch(x.vendorName, vend: true);
    }
    return m;
  }

  _Out _rAllParties() {
    final list = _partyBalances().values.toList()..sort((a, b) => _k(a.name).compareTo(_k(b.name)));
    double tr = 0, tp = 0;
    final rows = list.map((e) {
      final net = e.receivable - e.payable;
      if (net > 0) tr += net;
      if (net < 0) tp += -net;
      return [
        e.name,
        e.phone.isEmpty ? '--' : e.phone,
        e.customer && e.vendor ? 'Customer & Vendor' : (e.vendor ? 'Vendor' : 'Customer'),
        net > 0.005 ? _money(net) : '',
        net < -0.005 ? _money(-net) : '',
      ];
    }).toList();
    return _Out(
      cols: ['Party', 'Phone', 'Type', 'Receivable', 'Payable'],
      numCols: {3, 4},
      rows: rows,
      summary: [MapEntry('Parties', '${list.length}'), MapEntry('Total Receivable', _money(tr)), MapEntry('Total Payable', _money(tp))],
      note: 'Balances as on today (all dates).',
    );
  }

  _Out _rPartyItem() {
    final party = _party;
    if (party == null) return _needPick('party');
    final k = _k(party);
    final m = <String, List<double>>{}; // [saleQty, saleAmt, purQty, purAmt]
    final names = <String, String>{};
    for (final l in _rangeLines.where((l) => _k(l.party) == k)) {
      final ik = _k(l.name);
      names.putIfAbsent(ik, () => l.name);
      final v = m.putIfAbsent(ik, () => [0, 0, 0, 0]);
      if (l.isSale) {
        v[0] += l.qty;
        v[1] += l.total;
      } else {
        v[2] += l.qty;
        v[3] += l.total;
      }
    }
    final keys = m.keys.toList()..sort();
    final rows = keys.map((ik) {
      final v = m[ik]!;
      return [names[ik]!, _qty(v[0]), _money(v[1]), _qty(v[2]), _money(v[3])];
    }).toList();
    return _Out(
      cols: ['Item', 'Sale Qty', 'Sale Amount', 'Purchase Qty', 'Purchase Amount'],
      numCols: {1, 2, 3, 4},
      rows: rows,
      summary: [
        MapEntry('Items', '${keys.length}'),
        MapEntry('Sale', _money(m.values.fold(0.0, (s, v) => s + v[1]))),
        MapEntry('Purchase', _money(m.values.fold(0.0, (s, v) => s + v[3]))),
      ],
    );
  }

  _Out _rSalePurchaseParty() {
    final m = <String, List<double>>{};
    final names = <String, String>{};
    for (final i in _sales) {
      final k = _k(_partyOfInv(i));
      names.putIfAbsent(k, () => _partyOfInv(i));
      m.putIfAbsent(k, () => [0, 0])[0] += i.displayAmount;
    }
    for (final p in _purch) {
      final k = _k(p.displayVendorName);
      names.putIfAbsent(k, () => p.displayVendorName);
      m.putIfAbsent(k, () => [0, 0])[1] += p.displayAmount;
    }
    final keys = m.keys.toList()..sort();
    double ts = 0, tp = 0;
    final rows = keys.map((k) {
      final v = m[k]!;
      ts += v[0];
      tp += v[1];
      return [names[k]!, v[0] == 0 ? '' : _money(v[0]), v[1] == 0 ? '' : _money(v[1])];
    }).toList();
    return _Out(
      cols: ['Party', 'Sale Amount', 'Purchase Amount'],
      numCols: {1, 2},
      rows: rows,
      summary: [MapEntry('Parties', '${keys.length}'), MapEntry('Sale', _money(ts)), MapEntry('Purchase', _money(tp))],
    );
  }

  // ── GST ─────────────────────────────────────────────────────────────────
  _Out _rGstr({required bool sales}) {
    // invoice/bill + rate → taxable/tax
    final groups = <String, ({DateTime? d, String ref, String party, String gstin, String pos, double rate, double taxable, double tax, bool inter})>{};
    final gstinOf = <String, String>{};
    final posOf = <String, String>{};
    if (sales) {
      for (final i in _sales) {
        gstinOf[i.invoiceNo] = i.customer?.gstin ?? '';
        posOf[i.invoiceNo] = i.customer?.placeOfSupply ?? '';
      }
    } else {
      for (final p in _purch) {
        gstinOf[p.invoiceNumber] = p.party?.gstin ?? '';
        posOf[p.invoiceNumber] = p.stateOfSupply;
      }
    }
    for (final l in _rangeLines.where((l) => l.isSale == sales)) {
      final key = '${l.ref}|${l.taxPercent}';
      final c = groups[key] ??
          (d: l.date, ref: l.ref, party: l.party, gstin: gstinOf[l.ref] ?? '', pos: posOf[l.ref] ?? '', rate: l.taxPercent, taxable: 0.0, tax: 0.0, inter: l.interState);
      groups[key] = (d: c.d, ref: c.ref, party: c.party, gstin: c.gstin, pos: c.pos, rate: c.rate, taxable: c.taxable + l.taxable, tax: c.tax + l.tax, inter: c.inter);
    }
    final list = groups.values.toList()..sort((a, b) => (a.d ?? DateTime(2000)).compareTo(b.d ?? DateTime(2000)));
    double tt = 0, tc = 0, ts = 0, ti = 0;
    final rows = list.map((g) {
      final cg = g.inter ? 0.0 : g.tax / 2, sg = g.inter ? 0.0 : g.tax / 2, ig = g.inter ? g.tax : 0.0;
      tt += g.taxable;
      tc += cg;
      ts += sg;
      ti += ig;
      return [
        _date(g.d),
        g.ref,
        g.party,
        g.gstin.isEmpty ? '--' : g.gstin.toUpperCase(),
        g.pos.isEmpty ? '--' : g.pos,
        '${_qty(g.rate)}%',
        _money(g.taxable),
        _money(cg),
        _money(sg),
        _money(ig),
        _money(g.taxable + g.tax),
      ];
    }).toList();
    return _Out(
      cols: ['Date', sales ? 'Invoice No' : 'Bill No', 'Party', 'GSTIN', 'Place of Supply', 'Rate', 'Taxable Value', 'CGST', 'SGST', 'IGST', 'Total'],
      numCols: {5, 6, 7, 8, 9, 10},
      rows: rows,
      summary: [
        MapEntry('Taxable', _money(tt)),
        MapEntry('CGST', _money(tc)),
        MapEntry('SGST', _money(ts)),
        MapEntry('IGST', _money(ti)),
        MapEntry('Total Tax', _money(tc + ts + ti)),
      ],
      note: 'Outside Tamil Nadu = IGST, inside = CGST + SGST (half each).',
    );
  }

  _Out _rGstr3b() {
    double st = 0, sc = 0, ss = 0, si = 0, pt = 0, pc = 0, ps = 0, pi = 0;
    for (final l in _rangeLines) {
      final cg = l.interState ? 0.0 : l.tax / 2, ig = l.interState ? l.tax : 0.0;
      if (l.isSale) {
        st += l.taxable;
        sc += cg;
        ss += cg;
        si += ig;
      } else {
        pt += l.taxable;
        pc += cg;
        ps += cg;
        pi += ig;
      }
    }
    final rows = [
      ['3.1 (a) Outward taxable supplies', _money(st), _money(si), _money(sc), _money(ss)],
      ['4 (A) Eligible ITC – inward supplies', _money(pt), _money(pi), _money(pc), _money(ps)],
      ['Net tax payable (Output − ITC)', '', _money(si - pi), _money(sc - pc), _money(ss - ps)],
    ];
    return _Out(
      cols: ['Nature of Supplies', 'Taxable Value', 'IGST', 'CGST', 'SGST'],
      numCols: {1, 2, 3, 4},
      rows: rows,
      boldRows: {2},
      summary: [
        MapEntry('Output Tax', _money(sc + ss + si)),
        MapEntry('Input Tax (ITC)', _money(pc + ps + pi)),
        MapEntry('Net Payable', _money((sc + ss + si) - (pc + ps + pi))),
      ],
    );
  }

  _Out _rHsn() {
    final m = <String, ({String desc, String unit, double qty, double taxable, double tax, double total})>{};
    for (final l in _rangeLines.where((l) => l.isSale)) {
      final hsn = l.hsn.isEmpty ? (_npFor(l)?.itemHsn ?? '') : l.hsn;
      final key = hsn.isEmpty ? 'NA' : hsn;
      final c = m[key] ?? (desc: l.name, unit: l.unit, qty: 0.0, taxable: 0.0, tax: 0.0, total: 0.0);
      m[key] = (desc: c.desc, unit: c.unit, qty: c.qty + l.qty, taxable: c.taxable + l.taxable, tax: c.tax + l.tax, total: c.total + l.total);
    }
    final keys = m.keys.toList()..sort();
    final rows = keys.map((k) {
      final v = m[k]!;
      return [k, v.desc, v.unit.isEmpty ? '--' : v.unit, _qty(v.qty), _money(v.taxable), _money(v.tax), _money(v.total)];
    }).toList();
    return _Out(
      cols: ['HSN', 'Description', 'UQC', 'Total Qty', 'Taxable Value', 'Tax', 'Total Value'],
      numCols: {3, 4, 5, 6},
      rows: rows,
      summary: [
        MapEntry('HSN codes', '${keys.length}'),
        MapEntry('Taxable', _money(m.values.fold(0.0, (s, v) => s + v.taxable))),
        MapEntry('Tax', _money(m.values.fold(0.0, (s, v) => s + v.tax))),
      ],
      note: 'HSN comes from the Serial No./HSN column of the bill, else the New Product HSN. NA = not entered.',
    );
  }

  _Out _rTaxRate() {
    final m = <double, List<double>>{}; // [saleTaxable, saleTax, purTaxable, purTax]
    for (final l in _rangeLines) {
      final v = m.putIfAbsent(l.taxPercent, () => [0, 0, 0, 0]);
      if (l.isSale) {
        v[0] += l.taxable;
        v[1] += l.tax;
      } else {
        v[2] += l.taxable;
        v[3] += l.tax;
      }
    }
    final keys = m.keys.toList()..sort();
    final rows = keys.map((k) {
      final v = m[k]!;
      return [k == 0 ? 'No GST (0%)' : 'GST ${_qty(k)}%', _money(v[0]), _money(v[1]), _money(v[2]), _money(v[3])];
    }).toList();
    return _Out(
      cols: ['Tax Rate', 'Sale Taxable', 'Sale Tax', 'Purchase Taxable', 'Purchase Tax'],
      numCols: {1, 2, 3, 4},
      rows: rows,
      summary: [
        MapEntry('Sale Tax', _money(m.values.fold(0.0, (s, v) => s + v[1]))),
        MapEntry('Purchase Tax', _money(m.values.fold(0.0, (s, v) => s + v[3]))),
      ],
    );
  }

  // ── Item / Stock ────────────────────────────────────────────────────────
  Iterable<NewProduct> get _npFiltered => _newProducts.where((p) => _branchOk(p.branch));
  Iterable<InventoryItem> get _invFiltered => _inventory.where((i) {
    if (_branch == null) return true;
    return (i.branch == 1 && _branch == kBranch1) || (i.branch == 2 && _branch == kBranch2);
  });

  String _invFirm(int b) => b == 1 ? branchDisplayName(kBranch1) : (b == 2 ? branchDisplayName(kBranch2) : '--');

  _Out _rStockSummary() {
    if (_stockFromInventory) {
      final list = _invFiltered.toList()..sort((a, b) => _k(a.name).compareTo(_k(b.name)));
      int q = 0;
      final rows = list.map((i) {
        q += i.quantity;
        return [i.name, i.category, i.location.isEmpty ? '--' : i.location, _invFirm(i.branch), '${i.quantity}', i.stockLabel];
      }).toList();
      return _Out(
        cols: ['Item', 'Category', 'Location', 'Firm', 'Stock Qty', 'Status'],
        numCols: {4},
        rows: rows,
        summary: [MapEntry('Items', '${list.length}'), MapEntry('Total Qty', '$q')],
      );
    }
    final list = _npFiltered.toList()..sort((a, b) => _k(a.productName).compareTo(_k(b.productName)));
    double val = 0;
    int q = 0;
    final rows = list.map((p) {
      final v = p.quantity * p.purchaseCost;
      val += v;
      q += p.quantity;
      return [p.productName, p.productCode.isEmpty ? '--' : p.productCode, p.category, _firm(p.branch), _money(p.salePrice), _money(p.purchaseCost), '${p.quantity}', _money(v)];
    }).toList();
    return _Out(
      cols: ['Item', 'Code', 'Category', 'Firm', 'Sale Price', 'Purchase Price', 'Stock Qty', 'Stock Value'],
      numCols: {4, 5, 6, 7},
      rows: rows,
      summary: [MapEntry('Items', '${list.length}'), MapEntry('Total Qty', '$q'), MapEntry('Stock Value', _money(val))],
      note: 'Stock value = qty × purchase price.',
    );
  }

  _Out _rItemParty() {
    final item = _item;
    if (item == null) return _needPick('item');
    final k = _k(item);
    final m = <String, List<double>>{};
    final names = <String, String>{};
    for (final l in _rangeLines.where((l) => _k(l.name) == k)) {
      final pk = _k(l.party);
      names.putIfAbsent(pk, () => l.party);
      final v = m.putIfAbsent(pk, () => [0, 0, 0, 0]);
      if (l.isSale) {
        v[0] += l.qty;
        v[1] += l.total;
      } else {
        v[2] += l.qty;
        v[3] += l.total;
      }
    }
    final keys = m.keys.toList()..sort();
    final rows = keys.map((pk) {
      final v = m[pk]!;
      return [names[pk]!, _qty(v[0]), _money(v[1]), _qty(v[2]), _money(v[3])];
    }).toList();
    return _Out(
      cols: ['Party', 'Sale Qty', 'Sale Amount', 'Purchase Qty', 'Purchase Amount'],
      numCols: {1, 2, 3, 4},
      rows: rows,
      summary: [
        MapEntry('Parties', '${keys.length}'),
        MapEntry('Sold', _qty(m.values.fold(0.0, (s, v) => s + v[0]))),
        MapEntry('Purchased', _qty(m.values.fold(0.0, (s, v) => s + v[2]))),
      ],
    );
  }

  _Out _rItemPnl() {
    final m = <String, List<double>>{}; // saleQty, saleTaxable, cost, purQty, purTaxable
    final names = <String, String>{};
    for (final l in _rangeLines) {
      final k = _k(l.name);
      names.putIfAbsent(k, () => l.name);
      final v = m.putIfAbsent(k, () => [0, 0, 0, 0, 0]);
      if (l.isSale) {
        v[0] += l.qty;
        v[1] += l.taxable;
        v[2] += l.qty * _unitCost(l);
      } else {
        v[3] += l.qty;
        v[4] += l.taxable;
      }
    }
    final keys = m.keys.toList()..sort((a, b) => (m[b]![1] - m[b]![2]).compareTo(m[a]![1] - m[a]![2]));
    double tp = 0;
    final rows = keys.map((k) {
      final v = m[k]!;
      final p = v[1] - v[2];
      tp += p;
      return [names[k]!, _qty(v[0]), _money(v[1]), _money(v[2]), _money(p), _qty(v[3]), _money(v[4])];
    }).toList();
    return _Out(
      cols: ['Item', 'Sale Qty', 'Sale (w/o tax)', 'Cost of Sold', 'Profit', 'Purchase Qty', 'Purchase (w/o tax)'],
      numCols: {1, 2, 3, 4, 5, 6},
      rows: rows,
      summary: [MapEntry('Items', '${keys.length}'), MapEntry('Profit', _money(tp))],
    );
  }

  /// Item Category Wise Profit & Loss: sale (without tax) minus the cost of
  /// the sold items, grouped by the item's category from New Products.
  _Out _rCategoryPnl() {
    final m = <String, List<double>>{}; // saleQty, saleTaxable, cost, purQty, purTaxable
    final items = <String, Set<String>>{};
    for (final l in _rangeLines) {
      final c = _categoryOf(l);
      items.putIfAbsent(c, () => <String>{}).add(_k(l.name));
      final v = m.putIfAbsent(c, () => [0, 0, 0, 0, 0]);
      if (l.isSale) {
        v[0] += l.qty;
        v[1] += l.taxable;
        v[2] += l.qty * _unitCost(l);
      } else {
        v[3] += l.qty;
        v[4] += l.taxable;
      }
    }
    final keys = m.keys.toList()..sort((a, b) => (m[b]![1] - m[b]![2]).compareTo(m[a]![1] - m[a]![2]));
    double ts = 0, tc = 0, tp = 0;
    final rows = keys.map((k) {
      final v = m[k]!;
      final p = v[1] - v[2];
      final margin = v[1] > 0 ? p / v[1] * 100 : 0.0;
      ts += v[1];
      tc += v[2];
      tp += p;
      return [
        k,
        '${items[k]!.length}',
        _qty(v[0]),
        _money(v[1]),
        _money(v[2]),
        _money(p),
        '${margin.toStringAsFixed(1)}%',
        _qty(v[3]),
        _money(v[4]),
      ];
    }).toList();
    return _Out(
      cols: [
        'Item Category', 'Items', 'Sale Qty', 'Sale (w/o tax)', 'Cost of Sold', 'Profit / Loss', 'Margin',
        'Purchase Qty', 'Purchase (w/o tax)',
      ],
      numCols: {1, 2, 3, 4, 5, 6, 7, 8},
      rows: rows,
      summary: [
        MapEntry('Categories', '${keys.length}'),
        MapEntry('Sale', _money(ts)),
        MapEntry('Cost', _money(tc)),
        MapEntry(tp < 0 ? 'Loss' : 'Profit', _money(tp)),
      ],
      note: 'Category comes from New Products. Items not in New Products show as Uncategorised.',
    );
  }

  _Out _rLowStock() {
    if (_stockFromInventory) {
      final list = _invFiltered.where((i) => i.isLowStock || i.isOutOfStock).toList()
        ..sort((a, b) => a.quantity.compareTo(b.quantity));
      final rows = list.map((i) => [i.name, i.category, i.location.isEmpty ? '--' : i.location, _invFirm(i.branch), '${i.quantity}', i.stockLabel]).toList();
      return _Out(
        cols: ['Item', 'Category', 'Location', 'Firm', 'Stock Qty', 'Status'],
        numCols: {4},
        rows: rows,
        summary: [
          MapEntry('Low / Empty items', '${list.length}'),
          MapEntry('Out of stock', '${list.where((i) => i.isOutOfStock).length}'),
        ],
      );
    }
    final list = _npFiltered.where((p) {
      final min = p.minimumStockLevel > 0 ? p.minimumStockLevel : 2;
      return p.quantity <= min;
    }).toList()
      ..sort((a, b) => a.quantity.compareTo(b.quantity));
    final rows = list.map((p) {
      final min = p.minimumStockLevel > 0 ? p.minimumStockLevel : 2;
      return [p.productName, p.category, _firm(p.branch), '$min', '${p.quantity}', _money(p.quantity * p.purchaseCost)];
    }).toList();
    return _Out(
      cols: ['Item', 'Category', 'Firm', 'Min Stock', 'Stock Qty', 'Stock Value'],
      numCols: {3, 4, 5},
      rows: rows,
      summary: [MapEntry('Low items', '${list.length}')],
      note: 'Low = qty at or below the item\'s Min Stock (2 when not set).',
    );
  }

  String _lineKey(_Line l) {
    final np = _npFor(l);
    return np != null ? 'np:${np.productId}' : 'nm:${_k(l.name)}';
  }

  _Out _rStockDetail() {
    // Per New Product: opening = closing − in + out within range;
    // closing at To = current − in after To + out after To.
    final inRange = <String, double>{}, outRange = <String, double>{};
    final inAfter = <String, double>{}, outAfter = <String, double>{};
    for (final l in _lines.where((l) => _branchOk(l.branch))) {
      final d = l.date == null ? null : _day(l.date!);
      if (d == null) continue;
      final k = _lineKey(l);
      if (d.isAfter(_to)) {
        (l.isSale ? outAfter : inAfter)[k] = ((l.isSale ? outAfter : inAfter)[k] ?? 0.0) + l.qty;
      } else if (!d.isBefore(_from)) {
        (l.isSale ? outRange : inRange)[k] = ((l.isSale ? outRange : inRange)[k] ?? 0.0) + l.qty;
      }
    }
    final list = _npFiltered.toList()..sort((a, b) => _k(a.productName).compareTo(_k(b.productName)));
    final rows = <List<String>>[];
    double ti = 0, to = 0;
    for (final p in list) {
      final k = 'np:${p.productId}';
      final double closing = p.quantity - (inAfter[k] ?? 0.0) + (outAfter[k] ?? 0.0);
      final double i = inRange[k] ?? 0.0, o = outRange[k] ?? 0.0;
      final opening = closing - i + o;
      ti += i;
      to += o;
      rows.add([p.productName, _firm(p.branch), _qty(opening), _qty(i), _qty(o), _qty(closing), '${p.quantity}']);
    }
    return _Out(
      cols: ['Item', 'Firm', 'Opening Qty', 'Purchased (In)', 'Sold (Out)', 'Closing Qty', 'Current Qty'],
      numCols: {2, 3, 4, 5, 6},
      rows: rows,
      summary: [MapEntry('Items', '${list.length}'), MapEntry('Qty In', _qty(ti)), MapEntry('Qty Out', _qty(to))],
      note: 'Items in New Products. Sold-out items are removed from New Products, so they are not listed here.',
    );
  }

  _Out _rItemDetail() {
    final item = _item;
    if (item == null) return _needPick('item');
    final k = _k(item);
    final list = _rangeLines.where((l) => _k(l.name) == k).toList()
      ..sort((a, b) => (a.date ?? DateTime(2000)).compareTo(b.date ?? DateTime(2000)));
    double qi = 0, qo = 0;
    final rows = list.map((l) {
      if (l.isSale) {
        qo += l.qty;
      } else {
        qi += l.qty;
      }
      return [
        _date(l.date),
        l.isSale ? 'Sale' : 'Purchase',
        l.ref,
        l.party,
        l.isSale ? '' : _qty(l.qty),
        l.isSale ? _qty(l.qty) : '',
        _money(l.qty == 0 ? 0 : l.gross / l.qty),
        _money(l.total),
      ];
    }).toList();
    final np = _npByName[k];
    return _Out(
      cols: ['Date', 'Type', 'Ref No', 'Party', 'Qty In', 'Qty Out', 'Price/Unit', 'Amount'],
      numCols: {4, 5, 6, 7},
      rows: rows,
      summary: [
        MapEntry('Qty In', _qty(qi)),
        MapEntry('Qty Out', _qty(qo)),
        if (np != null) MapEntry('Current Stock', '${np.quantity}'),
      ],
    );
  }

  _Out _rCategorySp() {
    final m = <String, List<double>>{};
    for (final l in _rangeLines) {
      final v = m.putIfAbsent(_categoryOf(l), () => [0, 0, 0, 0]);
      if (l.isSale) {
        v[0] += l.qty;
        v[1] += l.total;
      } else {
        v[2] += l.qty;
        v[3] += l.total;
      }
    }
    final keys = m.keys.toList()..sort();
    final rows = keys.map((k) {
      final v = m[k]!;
      return [k, _qty(v[0]), _money(v[1]), _qty(v[2]), _money(v[3])];
    }).toList();
    return _Out(
      cols: ['Category', 'Sale Qty', 'Sale Amount', 'Purchase Qty', 'Purchase Amount'],
      numCols: {1, 2, 3, 4},
      rows: rows,
      summary: [MapEntry('Categories', '${keys.length}')],
      note: 'Category comes from New Products. Items not in New Products show as Uncategorised.',
    );
  }

  _Out _rCategoryStock() {
    final m = <String, List<double>>{}; // items, qty, value
    for (final p in _npFiltered) {
      final c = p.category.trim().isEmpty ? 'Uncategorised' : p.category.trim();
      final v = m.putIfAbsent(c, () => [0, 0, 0]);
      v[0] += 1;
      v[1] += p.quantity;
      v[2] += p.quantity * p.purchaseCost;
    }
    final keys = m.keys.toList()..sort();
    final rows = keys.map((k) {
      final v = m[k]!;
      return [k, _qty(v[0]), _qty(v[1]), _money(v[2])];
    }).toList();
    return _Out(
      cols: ['Category', 'Items', 'Stock Qty', 'Stock Value'],
      numCols: {1, 2, 3},
      rows: rows,
      summary: [
        MapEntry('Categories', '${keys.length}'),
        MapEntry('Stock Value', _money(m.values.fold(0.0, (s, v) => s + v[2]))),
      ],
    );
  }

  _Out _rItemDiscount() {
    final m = <String, List<double>>{}; // qty, gross, disc
    final names = <String, String>{};
    for (final l in _rangeLines.where((l) => l.isSale)) {
      final k = _k(l.name);
      names.putIfAbsent(k, () => l.name);
      final v = m.putIfAbsent(k, () => [0, 0, 0]);
      v[0] += l.qty;
      v[1] += l.gross;
      v[2] += l.discount;
    }
    final keys = m.keys.where((k) => m[k]![2] > 0).toList()..sort((a, b) => m[b]![2].compareTo(m[a]![2]));
    final rows = keys.map((k) {
      final v = m[k]!;
      return [names[k]!, _qty(v[0]), _money(v[1]), _money(v[2]), v[1] == 0 ? '--' : _pct(v[2] / v[1] * 100)];
    }).toList();
    return _Out(
      cols: ['Item', 'Sale Qty', 'Sale Amount (gross)', 'Discount', 'Avg Discount %'],
      numCols: {1, 2, 3, 4},
      rows: rows,
      summary: [MapEntry('Total Discount', _money(keys.fold(0.0, (s, k) => s + m[k]![2])))],
    );
  }

  // ── Business status ─────────────────────────────────────────────────────
  _Out _rDiscount() {
    final m = <String, List<double>>{}; // sale disc, purchase disc
    final names = <String, String>{};
    for (final l in _rangeLines) {
      if (l.discount <= 0) continue;
      final k = _k(l.party);
      names.putIfAbsent(k, () => l.party);
      m.putIfAbsent(k, () => [0, 0])[l.isSale ? 0 : 1] += l.discount;
    }
    final keys = m.keys.toList()..sort();
    final rows = keys.map((k) {
      final v = m[k]!;
      return [names[k]!, _money(v[0]), _money(v[1])];
    }).toList();
    return _Out(
      cols: ['Party', 'Discount Given (Sale)', 'Discount Received (Purchase)'],
      numCols: {1, 2},
      rows: rows,
      summary: [
        MapEntry('Given', _money(m.values.fold(0.0, (s, v) => s + v[0]))),
        MapEntry('Received', _money(m.values.fold(0.0, (s, v) => s + v[1]))),
      ],
    );
  }

  _Out _rReceivables() {
    final list = _invoices.where((i) => _branchOk(i.branch) && _invBalance(i) > 0.01).toList()
      ..sort((a, b) => (a.purchaseDateTime ?? DateTime(2000)).compareTo(b.purchaseDateTime ?? DateTime(2000)));
    final today = _day(DateTime.now());
    double t = 0;
    final rows = list.map((i) {
      final b = _invBalance(i);
      t += b;
      final d = i.purchaseDateTime ?? i.addedAt;
      final due = i.dueDateTime;
      final age = d == null ? 0 : today.difference(_day(d)).inDays;
      return [
        _date(d),
        i.invoiceNo,
        _partyOfInv(i),
        i.customer?.phone ?? '--',
        _date(due),
        '$age days',
        _money(i.displayAmount),
        _money(b),
      ];
    }).toList();
    return _Out(
      cols: ['Date', 'Invoice No', 'Party', 'Phone', 'Due Date', 'Age', 'Total', 'Balance Due'],
      numCols: {6, 7},
      rows: rows,
      summary: [MapEntry('Unpaid invoices', '${list.length}'), MapEntry('To Collect', _money(t))],
    );
  }

  _Out _rPayables() {
    final list = _partyBalances().values.where((e) => e.payable > 0.01).toList()
      ..sort((a, b) => b.payable.compareTo(a.payable));
    double t = 0;
    final rows = list.map((e) {
      t += e.payable;
      return [e.name, e.phone.isEmpty ? '--' : e.phone, _money(e.payable)];
    }).toList();
    return _Out(
      cols: ['Vendor', 'Phone', 'To Pay'],
      numCols: {2},
      rows: rows,
      summary: [MapEntry('Vendors', '${list.length}'), MapEntry('To Pay', _money(t))],
      note: 'To Pay = purchases − payment out − purchase returns (all dates).',
    );
  }

  // ── Expense ─────────────────────────────────────────────────────────────
  Iterable<Expense> get _exp =>
      _expenses.where((x) => _branchOk(x.branch) && _inRange(_parse(x.expenseDate) ?? x.createdAt));

  _Out _rExpense() {
    final list = _exp.toList()
      ..sort((a, b) => (_parse(b.expenseDate) ?? DateTime(2000)).compareTo(_parse(a.expenseDate) ?? DateTime(2000)));
    double t = 0;
    final rows = list.map((x) {
      t += x.amount;
      return [_date(_parse(x.expenseDate) ?? x.createdAt), x.category, x.paidTo, _firm(x.branch), x.notes, _money(x.amount)];
    }).toList();
    return _Out(
      cols: ['Date', 'Category', 'Paid To', 'Firm', 'Notes', 'Amount'],
      numCols: {5},
      rows: rows,
      summary: [MapEntry('Expenses', '${list.length}'), MapEntry('Total', _money(t))],
      note: _expenses.isEmpty ? 'No expenses saved yet.' : null,
    );
  }

  _Out _rExpenseCat() {
    final m = <String, List<double>>{};
    for (final x in _exp) {
      final c = x.category.trim().isEmpty ? 'Other' : x.category.trim();
      final v = m.putIfAbsent(c, () => [0, 0]);
      v[0] += 1;
      v[1] += x.amount;
    }
    final keys = m.keys.toList()..sort((a, b) => m[b]![1].compareTo(m[a]![1]));
    final total = m.values.fold(0.0, (s, v) => s + v[1]);
    final rows = keys.map((k) {
      final v = m[k]!;
      return [k, _qty(v[0]), _money(v[1]), total == 0 ? '--' : _pct(v[1] / total * 100)];
    }).toList();
    return _Out(
      cols: ['Category', 'Count', 'Amount', 'Share'],
      numCols: {1, 2, 3},
      rows: rows,
      summary: [MapEntry('Total', _money(total))],
    );
  }

  // ── Orders ──────────────────────────────────────────────────────────────
  Iterable<SaleOrder> get _so =>
      _saleOrders.where((o) => _branchOk(o.branch) && _inRange(_parse(o.orderDate) ?? o.createdAt));
  Iterable<PurchaseOrder> get _po =>
      _purchaseOrders.where((o) => _branchOk(o.branch) && _inRange(_parse(o.orderDate) ?? o.createdAt));

  double _poAmount(PurchaseOrder o) => o.lineItems.isNotEmpty
      ? o.lineItems.fold(0.0, (s, li) => s + li.lineTotal)
      : o.quantity * o.expectedCost;

  _Out _rOrders() {
    final ev = <({DateTime? d, String type, String no, String party, String due, String status, String firm, double amt})>[];
    for (final o in _so) {
      ev.add((
      d: _parse(o.orderDate) ?? o.createdAt,
      type: 'Sale Order',
      no: o.orderNo,
      party: o.customer?.name ?? '--',
      due: _date(_parse(o.deliveryDate)),
      status: o.status,
      firm: _firm(o.branch),
      amt: o.grandTotal,
      ));
    }
    for (final o in _po) {
      ev.add((
      d: _parse(o.orderDate) ?? o.createdAt,
      type: 'Purchase Order',
      no: o.poNumber ?? '--',
      party: o.vendorName,
      due: _date(_parse(o.expectedDeliveryDate)),
      status: o.status,
      firm: _firm(o.branch),
      amt: _poAmount(o),
      ));
    }
    ev.sort((a, b) => (b.d ?? DateTime(2000)).compareTo(a.d ?? DateTime(2000)));
    double ts = 0, tp = 0;
    final rows = ev.map((e) {
      if (e.type == 'Sale Order') {
        ts += e.amt;
      } else {
        tp += e.amt;
      }
      return [_date(e.d), e.type, e.no, e.party, e.due, e.status, e.firm, _money(e.amt)];
    }).toList();
    return _Out(
      cols: ['Date', 'Type', 'Order No', 'Party', 'Due / Delivery', 'Status', 'Firm', 'Amount'],
      numCols: {7},
      rows: rows,
      summary: [
        MapEntry('Orders', '${ev.length}'),
        MapEntry('Sale Orders', _money(ts)),
        MapEntry('Purchase Orders', _money(tp)),
      ],
    );
  }

  _Out _rOrderItems() {
    final m = <String, List<double>>{}; // soQty, soAmt, poQty, poAmt
    final names = <String, String>{};
    void add(String name, double q, double a, bool sale) {
      final k = _k(name);
      if (k.isEmpty) return;
      names.putIfAbsent(k, () => name.trim());
      final v = m.putIfAbsent(k, () => [0, 0, 0, 0]);
      v[sale ? 0 : 2] += q;
      v[sale ? 1 : 3] += a;
    }

    for (final o in _so) {
      for (final li in o.lineItems) {
        add(li.description, li.quantity.toDouble(), li.lineTotal, true);
      }
    }
    for (final o in _po) {
      if (o.lineItems.isNotEmpty) {
        for (final li in o.lineItems) {
          add(li.description, li.quantity.toDouble(), li.lineTotal, false);
        }
      } else {
        add(o.productName, o.quantity.toDouble(), o.quantity * o.expectedCost, false);
      }
    }
    final keys = m.keys.toList()..sort();
    final rows = keys.map((k) {
      final v = m[k]!;
      return [names[k]!, _qty(v[0]), _money(v[1]), _qty(v[2]), _money(v[3])];
    }).toList();
    return _Out(
      cols: ['Item', 'Sale Order Qty', 'Sale Order Amount', 'Purchase Order Qty', 'Purchase Order Amount'],
      numCols: {1, 2, 3, 4},
      rows: rows,
      summary: [MapEntry('Items', '${keys.length}')],
    );
  }

  // ── Accounts (Balance Sheet / Trial Balance / Bank) ─────────────────────
  static bool _isCash(String mode) => mode.toLowerCase().contains('cash');

  bool _upTo(DateTime? d) => d != null && !_day(d).isAfter(_to);

  ({
  double salesTaxable, double shippingIn, double outputTax, double debtors,
  double saleReturns, double purchTaxable, double inputTax, double creditors,
  double purchaseReturns, double expenses, double cash, double bank, double stock,
  Map<String, double> debtorsByParty, Map<String, double> bankByAccount,
  double outCgst, double outSgst, double outIgst, double inCgst, double inSgst, double inIgst
  }) _accounts() {
    // Like Vyapar: a purchase is PAID when it is saved (its payment type is
    // cash or a bank), except a "Balance due in Vyapar: X" from the import.
    // A credit note's refunded part is paid out in cash.
    final debtorsByParty = <String, double>{};
    final bankByAccount = <String, double>{};
    double outCgst = 0, outSgst = 0, outIgst = 0, inCgst = 0, inSgst = 0, inIgst = 0;
    void bankMove(String mode, double v) {
      final k = mode.trim().isEmpty ? 'Bank' : mode.trim();
      bankByAccount[k] = (bankByAccount[k] ?? 0) + v;
    }
    void owe(String party, double v) {
      final k = party.trim().isEmpty ? '-' : party.trim();
      debtorsByParty[k] = (debtorsByParty[k] ?? 0) + v;
    }
    double salesTaxable = 0, shippingIn = 0, outputTax = 0, salesTotal = 0, received = 0;
    double saleReturns = 0, purchTaxable = 0, inputTax = 0, purchTotal = 0, paid = 0;
    double purchaseReturns = 0, expenses = 0, cashIn = 0, cashOut = 0, bankIn = 0, bankOut = 0;

    for (final i in _invoices) {
      if (!_branchOk(i.branch) || !_upTo(i.purchaseDateTime ?? i.addedAt)) continue;
      if (i.status == 'Cancelled') continue;
      salesTaxable += i.subtotal;
      final gst = i.totalTax + i.shippingTaxAmount;
      outputTax += gst;
      if (i.isInterState) {
        outIgst += gst;
      } else {
        outCgst += gst / 2;
        outSgst += gst / 2;
      }
      shippingIn += i.shipping;
      salesTotal += i.displayAmount;
      var got = 0.0;
      if (i.payments.isEmpty) {
        if (i.status == 'Paid') {
          got = i.displayAmount;
          received += i.displayAmount;
          if (_isCash(i.paymentMode)) {
            cashIn += i.displayAmount;
          } else {
            bankIn += i.displayAmount;
            bankMove(i.paymentMode, i.displayAmount);
          }
        }
      } else {
        for (final p in i.payments) {
          if (!_upTo(p.date)) continue;
          got += p.amount;
          received += p.amount;
          if (_isCash(p.method)) {
            cashIn += p.amount;
          } else {
            bankIn += p.amount;
            bankMove(p.method, p.amount);
          }
        }
      }
      owe(_partyOfInv(i), i.displayAmount - got);
    }
    for (final x in _paymentIns) {
      if (!_branchOk(x.branch) || !_upTo(_parse(x.paymentDate) ?? x.createdAt)) continue;
      received += x.advanceAmount;
      owe(x.customerName, -x.advanceAmount);
      if (_isCash(x.paymentMode)) {
        cashIn += x.advanceAmount;
      } else {
        bankIn += x.advanceAmount;
        bankMove(x.paymentMode, x.advanceAmount);
      }
    }
    for (final x in _saleReturns) {
      if (!_branchOk(x.branch) || !_upTo(_parse(x.returnDate) ?? x.createdAt)) continue;
      saleReturns += x.amount;
      final m = RegExp(r'Balance to pay:\s*([0-9.]+)').firstMatch(x.reason);
      final due = m == null ? 0.0 : (double.tryParse(m.group(1)!) ?? 0.0);
      final refunded = (x.amount - due).clamp(0, double.infinity).toDouble();
      // The return lowers what the party owes; the refunded part is paid back.
      owe(x.customerName, -x.amount + refunded);
      received -= refunded;
      cashOut += refunded;
    }
    double purchDue = 0;
    for (final p in _purchases) {
      if (!_branchOk(p.branch) || !_upTo(_parse(p.purchaseDate) ?? p.createdAt)) continue;
      purchTaxable += p.subtotal;
      inputTax += p.totalTax;
      inCgst += p.totalTax / 2;
      inSgst += p.totalTax / 2;
      purchTotal += p.displayAmount;
      final m = RegExp(r'Balance due in Vyapar:\s*([0-9.]+)').firstMatch(p.description ?? '');
      final due = m == null ? 0.0 : (double.tryParse(m.group(1)!) ?? 0.0);
      final payNow = (p.displayAmount - due).clamp(0, double.infinity).toDouble();
      purchDue += due;
      paid += payNow;
      if (_isCash(p.paymentType)) {
        cashOut += payNow;
      } else {
        bankOut += payNow;
        bankMove(p.paymentType, -payNow);
      }
    }
    for (final x in _paymentOuts) {
      if (!_branchOk(x.branch) || !_upTo(_parse(x.paymentDate) ?? x.createdAt)) continue;
      paid += x.amount;
      if (_isCash(x.paymentMode)) {
        cashOut += x.amount;
      } else {
        bankOut += x.amount;
        bankMove(x.paymentMode, -x.amount);
      }
    }
    for (final x in _purchaseReturns) {
      if (_branchOk(x.branch) && _upTo(_parse(x.returnDate) ?? x.createdAt)) purchaseReturns += x.amount;
    }
    for (final x in _expenses) {
      if (_branchOk(x.branch) && _upTo(_parse(x.expenseDate) ?? x.createdAt)) {
        expenses += x.amount;
        cashOut += x.amount;
      }
    }
    final stock = _npFiltered.fold(0.0, (s, p) => s + p.quantity * p.purchaseCost);
    return (
    salesTaxable: salesTaxable,
    shippingIn: shippingIn,
    outputTax: outputTax,
    debtors: debtorsByParty.values.fold(0.0, (s, v) => s + v),
    saleReturns: saleReturns,
    purchTaxable: purchTaxable,
    inputTax: inputTax,
    creditors: purchTotal - paid - purchaseReturns, // = Vyapar balances due − payment-outs − returns
    purchaseReturns: purchaseReturns,
    expenses: expenses,
    cash: cashIn - cashOut,
    bank: bankIn - bankOut,
    stock: stock,
    debtorsByParty: debtorsByParty,
    bankByAccount: bankByAccount,
    outCgst: outCgst,
    outSgst: outSgst,
    outIgst: outIgst,
    inCgst: inCgst,
    inSgst: inSgst,
    inIgst: inIgst,
    );
  }

  _BsNode _fromVy(VyBsNode n) => _BsNode(n.label, n.amount, [for (final c in n.children) _fromVy(c)]);

  /// The imported Vyapar Balance Sheet, exactly as Vyapar shows it.
  _Out _vyBalanceSheet(VyBsSnapshot v) {
    final left = [for (final n in v.left) _fromVy(n)];
    final right = [for (final n in v.right) _fromVy(n)];
    final rows = <List<String>>[];
    void flat(String side, List<_BsNode> nodes, int depth) {
      for (final n in nodes) {
        rows.add([side, '${'    ' * depth}${n.label}', _money(n.amount)]);
        flat(side, n.children, depth + 1);
      }
    }

    flat('Equities & Liabilities', left, 0);
    rows.add(['Equities & Liabilities', 'Total Equities & Liabilities', _money(v.totalLeft)]);
    flat('Assets', right, 0);
    rows.add(['Assets', 'Total Assets', _money(v.totalRight)]);
    final at = v.importedAt;
    return _Out(
      cols: ['Side', 'Account', 'Amount'],
      numCols: {2},
      rows: rows,
      bsLeft: left,
      bsRight: right,
      summary: [
        MapEntry('Total Assets', _money(v.totalRight)),
        MapEntry('Total Equities & Liabilities', _money(v.totalLeft)),
      ],
      note: 'Imported from Vyapar${v.fileName.isEmpty ? '' : ' (${v.fileName})'}'
          '${at == null ? '' : ' on ${_d2(at.day)}-${_d2(at.month)}-${at.year} ${_d2(at.hour)}:${_d2(at.minute)}'}'
          ' — shown exactly as in Vyapar. Switch to "App data" for the figures from this app.',
    );
  }

  static String _d2(int n) => n.toString().padLeft(2, '0');

  Future<void> _importVyaparBalanceSheet() async {
    final res = await fp.FilePicker.pickFiles(type: fp.FileType.custom, allowedExtensions: ['xlsx'], withData: true);
    if (res == null || res.files.isEmpty || res.files.single.bytes == null) return;
    VyBsSnapshot snap;
    try {
      snap = VyaparBalanceSheetService.parse(res.files.single.bytes!, fileName: res.files.single.name);
    } catch (e) {
      _snack(e is FormatException ? e.message : 'Could not read the file: $e', error: true);
      return;
    }
    if (!mounted) return;
    int count(List<VyBsNode> l) => l.fold(0, (s, n) => s + 1 + count(n.children));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        title: const Text('Import Vyapar Balance Sheet?', style: TextStyle(color: kText, fontSize: 17)),
        content: Text(
          '${snap.title}\n'
              '${count(snap.left) + count(snap.right)} accounts\n'
              'Total Equities & Liabilities: ${_money(snap.totalLeft)}\n'
              'Total Assets: ${_money(snap.totalRight)}\n\n'
              'This replaces the last imported Vyapar Balance Sheet. App data is not changed.',
          style: const TextStyle(color: kText, height: 1.5),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Import')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await VyaparBalanceSheetService.save(snap);
      final saved = await VyaparBalanceSheetService.load();
      if (!mounted) return;
      setState(() {
        _vyBs = saved ?? snap;
        _bsVyapar = true;
      });
      _snack('Vyapar Balance Sheet imported');
    } catch (e) {
      _snack('Import failed: $e', error: true);
    }
  }

  _Out _rBalanceSheet() {
    if (_bsVyapar && _vyBs != null) return _vyBalanceSheet(_vyBs!);
    final a = _accounts();
    // Net Income = this year's Net Profit (1 Jan → As on), as in Vyapar.
    final netIncome = _pnl(DateTime(_to.year, 1, 1), _to, _branch).netProfit;
    final debtors = a.debtorsByParty.entries.where((e) => e.value.abs() > 0.009).toList()
      ..sort((x, y) => x.key.toLowerCase().compareTo(y.key.toLowerCase()));
    final banks = a.bankByAccount.entries.where((e) => e.value.abs() > 0.009).toList()
      ..sort((x, y) => x.key.toLowerCase().compareTo(y.key.toLowerCase()));
    final bankTotal = banks.fold(0.0, (s, e) => s + e.value);
    final debtorTotal = debtors.fold(0.0, (s, e) => s + e.value);
    final creditors = a.creditors < 0 ? 0.0 : a.creditors;
    final advances = a.creditors < 0 ? -a.creditors : 0.0; // paid more than due → asset

    const fixedAssets = 0.0;
    final currentAssets = debtorTotal + a.inputTax + bankTotal + a.cash + a.stock + advances;
    final totalAssets = fixedAssets + currentAssets;
    final outDuties = a.outputTax;
    final currentLiab = creditors + outDuties;
    final capital = netIncome;
    // Whatever does not balance is shown like Vyapar's "Difference in
    // Opening Balance" (opening stock / balances that were never entered).
    final difference = totalAssets - capital - currentLiab;

    final left = <_BsNode>[
      _BsNode('Capital Account', capital, [
        const _BsNode("Owner's Equity", 0, [
          _BsNode("Owner's Equity [Default]", 0),
          _BsNode('Adjustments', 0),
        ]),
        _BsNode('Reserves & Surplus', netIncome, [
          const _BsNode('Reserves & Surplus [Default]', 0),
          _BsNode('Net Income (Profit)', netIncome),
          const _BsNode('Retained Earnings', 0),
        ]),
      ]),
      const _BsNode('Long-term Liabilities', 0),
      _BsNode('Current Liabilities', currentLiab, [
        _BsNode('Sundry Creditors', creditors),
        _BsNode('Outward Duties & Taxes', outDuties, [
          _BsNode('Output GST', outDuties, [
            _BsNode('Output CGST', a.outCgst),
            _BsNode('Output SGST', a.outSgst),
            _BsNode('Output IGST', a.outIgst),
          ]),
        ]),
        const _BsNode('Other Current Liabilities', 0),
      ]),
      const _BsNode('Other Liabilities', 0),
      _BsNode('Difference in Opening Balance', difference, [
        _BsNode('Opening Stock Balance', difference),
      ]),
    ];
    final right = <_BsNode>[
      const _BsNode('Fixed Assets', fixedAssets),
      const _BsNode('Non Current Assets', 0),
      _BsNode('Current Assets', currentAssets, [
        _BsNode('Sundry Debtors', debtorTotal, [for (final e in debtors) _BsNode(e.key, e.value)]),
        _BsNode('Input Duties & Taxes', a.inputTax, [
          _BsNode('Input GST', a.inputTax, [
            _BsNode('Input CGST', a.inCgst),
            _BsNode('Input SGST', a.inSgst),
            _BsNode('Input IGST', a.inIgst),
          ]),
        ]),
        _BsNode('Bank Accounts', bankTotal, [for (final e in banks) _BsNode(e.key, e.value)]),
        _BsNode('Cash Accounts', a.cash, [_BsNode('Cash', a.cash)]),
        _BsNode('Other Current Assets', advances, [
          if (advances > 0) _BsNode('Advance paid to suppliers', advances),
        ]),
        _BsNode('Stock-in-hand', a.stock),
      ]),
      const _BsNode('Other Assets', 0),
    ];

    // Flat rows for Excel / PDF
    final rows = <List<String>>[];
    void flat(String side, List<_BsNode> nodes, int depth) {
      for (final n in nodes) {
        rows.add([side, '${'    ' * depth}${n.label}', _money(n.amount)]);
        flat(side, n.children, depth + 1);
      }
    }

    flat('Equities & Liabilities', left, 0);
    rows.add(['Equities & Liabilities', 'Total Equities & Liabilities', _money(totalAssets)]);
    flat('Assets', right, 0);
    rows.add(['Assets', 'Total Assets', _money(totalAssets)]);

    return _Out(
      cols: ['Side', 'Account', 'Amount'],
      numCols: {2},
      rows: rows,
      bsLeft: left,
      bsRight: right,
      summary: [
        MapEntry('Total Assets', _money(totalAssets)),
        MapEntry('Total Liabilities', _money(currentLiab)),
        MapEntry('Net Income', _money(netIncome)),
      ],
      note: 'Like Vyapar: purchases are paid when saved (by their payment type); Net Income = this '
          "year's Net Profit; Stock-in-hand = New Products stock × purchase price; Cash = 'Cash' payments "
          '(expenses and credit-note refunds as cash); other modes = Bank accounts. '
          '"Difference in Opening Balance" is the balancing figure (opening balances never entered).',
    );
  }

  _Out _rTrialBalance() {
    final a = _accounts();
    final rows = <List<String>>[];
    double td = 0, tc = 0;
    void line(String acc, double v, {required bool debitWhenPositive}) {
      final isDebit = debitWhenPositive ? v >= 0 : v < 0;
      final amt = v.abs();
      if (isDebit) {
        td += amt;
      } else {
        tc += amt;
      }
      rows.add([acc, isDebit && amt > 0 ? _money(amt) : '', !isDebit && amt > 0 ? _money(amt) : '']);
    }

    line('Sales', a.salesTaxable + a.shippingIn, debitWhenPositive: false);
    line('Sale Return', a.saleReturns, debitWhenPositive: true);
    line('Purchases', a.purchTaxable, debitWhenPositive: true);
    line('Purchase Return', a.purchaseReturns, debitWhenPositive: false);
    line('Expenses', a.expenses, debitWhenPositive: true);
    line('Sundry Debtors', a.debtors, debitWhenPositive: true);
    line('Sundry Creditors', a.creditors, debitWhenPositive: false);
    line('GST Payable (Output)', a.outputTax, debitWhenPositive: false);
    line('GST Input Credit', a.inputTax, debitWhenPositive: true);
    line('Cash Accounts', a.cash, debitWhenPositive: true);
    line('Bank Accounts', a.bank, debitWhenPositive: true);
    final diff = td - tc;
    if (diff.abs() > 0.005) {
      line('Opening Capital / Difference', diff, debitWhenPositive: false);
    }
    rows.add(['Total', _money(td), _money(tc)]);
    return _Out(
      cols: ['Account', 'Debit', 'Credit'],
      numCols: {1, 2},
      rows: rows,
      boldRows: {rows.length - 1},
      summary: [MapEntry('Total Debit', _money(td)), MapEntry('Total Credit', _money(tc))],
      note: 'All transactions up to the "As on" date. Opening Capital / Difference balances the two sides.',
    );
  }

  _Out _rBank() {
    final ev = <({DateTime d, String type, String ref, String party, String mode, double dep, double wd})>[];
    void addEv(DateTime? d, String type, String ref, String party, String mode, double dep, double wd) {
      if (d == null || _isCash(mode)) return;
      ev.add((d: d, type: type, ref: ref, party: party, mode: mode.isEmpty ? 'Bank' : mode, dep: dep, wd: wd));
    }

    for (final i in _invoices) {
      if (!_branchOk(i.branch)) continue;
      if (i.payments.isEmpty) {
        if (i.status == 'Paid') addEv(i.purchaseDateTime ?? i.addedAt, 'Sale', i.invoiceNo, _partyOfInv(i), i.paymentMode, i.displayAmount, 0.0);
      } else {
        for (final p in i.payments) {
          addEv(p.date, 'Sale payment', i.invoiceNo, _partyOfInv(i), p.method, p.amount, 0.0);
        }
      }
    }
    for (final x in _paymentIns) {
      if (_branchOk(x.branch) && x.advanceAmount > 0) {
        addEv(_parse(x.paymentDate) ?? x.createdAt, 'Payment-In (advance)', x.referenceNumber, x.customerName, x.paymentMode, x.advanceAmount, 0.0);
      }
    }
    for (final x in _paymentOuts) {
      if (_branchOk(x.branch)) {
        addEv(_parse(x.paymentDate) ?? x.createdAt, 'Payment-Out', x.referenceNumber, x.vendorName, x.paymentMode, 0.0, x.amount);
      }
    }
    ev.sort((a, b) => a.d.compareTo(b.d));
    double opening = 0;
    for (final e in ev) {
      if (_day(e.d).isBefore(_from)) opening += e.dep - e.wd;
    }
    double run = opening, td = 0, tw = 0;
    final rows = <List<String>>[
      ['', 'Opening Balance', '', '', '', '', '', _money(opening)]
    ];
    for (final e in ev.where((e) => _inRange(e.d))) {
      run += e.dep - e.wd;
      td += e.dep;
      tw += e.wd;
      rows.add([
        _date(e.d),
        e.type,
        e.ref.isEmpty ? '--' : e.ref,
        e.party,
        e.mode,
        e.dep == 0 ? '' : _money(e.dep),
        e.wd == 0 ? '' : _money(e.wd),
        _money(run),
      ]);
    }
    return _Out(
      cols: ['Date', 'Type', 'Ref No', 'Party', 'Mode', 'Deposit', 'Withdrawal', 'Balance'],
      numCols: {5, 6, 7},
      rows: rows,
      boldRows: {0},
      summary: [
        MapEntry('Opening', _money(opening)),
        MapEntry('Deposits', _money(td)),
        MapEntry('Withdrawals', _money(tw)),
        MapEntry('Closing', _money(run)),
      ],
      note: "All payments whose mode is not 'Cash' (UPI, card, bank transfer, cheque …).",
    );
  }

  _Out _rGstReport() {
    final m = <String, ({DateTime? d, String type, String ref, String party, double taxable, double cgst, double sgst, double igst})>{};
    for (final l in _rangeLines) {
      final key = '${l.isSale ? 'S' : 'P'}|${l.ref}';
      final c = m[key] ??
          (d: l.date, type: l.isSale ? 'Sale' : 'Purchase', ref: l.ref, party: l.party, taxable: 0.0, cgst: 0.0, sgst: 0.0, igst: 0.0);
      final half = l.interState ? 0.0 : l.tax / 2;
      m[key] = (
      d: c.d,
      type: c.type,
      ref: c.ref,
      party: c.party,
      taxable: c.taxable + l.taxable,
      cgst: c.cgst + half,
      sgst: c.sgst + half,
      igst: c.igst + (l.interState ? l.tax : 0.0),
      );
    }
    final list = m.values.toList()..sort((a, b) => (b.d ?? DateTime(2000)).compareTo(a.d ?? DateTime(2000)));
    double outTax = 0, inTax = 0;
    final rows = list.map((e) {
      final t = e.cgst + e.sgst + e.igst;
      if (e.type == 'Sale') {
        outTax += t;
      } else {
        inTax += t;
      }
      return [_date(e.d), e.type, e.ref, e.party, _money(e.taxable), _money(e.cgst), _money(e.sgst), _money(e.igst), _money(t)];
    }).toList();
    return _Out(
      cols: ['Date', 'Type', 'Ref No', 'Party', 'Taxable Value', 'CGST', 'SGST', 'IGST', 'Total Tax'],
      numCols: {4, 5, 6, 7, 8},
      rows: rows,
      summary: [
        MapEntry('Tax on Sales', _money(outTax)),
        MapEntry('Tax on Purchases', _money(inTax)),
        MapEntry('Net Payable', _money(outTax - inTax)),
      ],
    );
  }

  _Out _rGstr9() {
    final m = <double, List<double>>{}; // sale taxable, sale igst, sale cgst, purchase taxable, pur igst, pur cgst
    for (final l in _rangeLines) {
      final v = m.putIfAbsent(l.taxPercent, () => [0, 0, 0, 0, 0, 0]);
      final o = l.isSale ? 0 : 3;
      v[o] += l.taxable;
      if (l.interState) {
        v[o + 1] += l.tax;
      } else {
        v[o + 2] += l.tax / 2;
      }
    }
    final keys = m.keys.toList()..sort();
    final rows = <List<String>>[];
    for (final k in keys) {
      final v = m[k]!;
      rows.add(['Outward supplies @ ${_qty(k)}%', _money(v[0]), _money(v[1]), _money(v[2]), _money(v[2])]);
    }
    for (final k in keys) {
      final v = m[k]!;
      rows.add(['Inward supplies (ITC) @ ${_qty(k)}%', _money(v[3]), _money(v[4]), _money(v[5]), _money(v[5])]);
    }
    final st = m.values.fold(0.0, (s, v) => s + v[1] + v[2] * 2);
    final pt = m.values.fold(0.0, (s, v) => s + v[4] + v[5] * 2);
    return _Out(
      cols: ['Details', 'Taxable Value', 'IGST', 'CGST', 'SGST'],
      numCols: {1, 2, 3, 4},
      rows: rows,
      summary: [MapEntry('Output Tax', _money(st)), MapEntry('ITC', _money(pt)), MapEntry('Net', _money(st - pt))],
      note: 'GSTR 9 is yearly — choose "This Financial Year" (1 Apr – 31 Mar) in the date filter.',
    );
  }

  _Out _rSac() {
    final m = <String, ({String desc, double qty, double taxable, double tax, double total})>{};
    for (final l in _rangeLines.where((l) => l.isSale && (_npFor(l)?.itemType == 'Service'))) {
      final code = l.hsn.isEmpty ? (_npFor(l)?.itemHsn ?? '') : l.hsn;
      final key = code.isEmpty ? 'NA' : code;
      final c = m[key] ?? (desc: l.name, qty: 0.0, taxable: 0.0, tax: 0.0, total: 0.0);
      m[key] = (desc: c.desc, qty: c.qty + l.qty, taxable: c.taxable + l.taxable, tax: c.tax + l.tax, total: c.total + l.total);
    }
    final keys = m.keys.toList()..sort();
    final rows = keys.map((k) {
      final v = m[k]!;
      return [k, v.desc, _qty(v.qty), _money(v.taxable), _money(v.tax), _money(v.total)];
    }).toList();
    return _Out(
      cols: ['SAC', 'Description', 'Qty', 'Taxable Value', 'Tax', 'Total Value'],
      numCols: {2, 3, 4, 5},
      rows: rows,
      summary: [MapEntry('SAC codes', '${keys.length}')],
      note: 'Only items saved as "Service" in New Products are counted here.',
    );
  }

  _Out _rPartyGroup() {
    final cust = <String>{}, vend = <String>{};
    for (final c in _customers) {
      cust.add(_k(c.name));
    }
    for (final i in _invoices) {
      cust.add(_k(_partyOfInv(i)));
    }
    for (final p in _purchases) {
      vend.add(_k(p.displayVendorName));
    }
    String groupOf(String party) {
      final k = _k(party);
      final c = cust.contains(k), v = vend.contains(k);
      if (c && v) return 'Customer & Vendor';
      if (v) return 'Vendors';
      return 'Customers';
    }

    final m = <String, List<double>>{}; // count parties, sale, purchase
    final partiesIn = <String, Set<String>>{};
    for (final i in _sales) {
      final g = groupOf(_partyOfInv(i));
      m.putIfAbsent(g, () => [0, 0, 0])[1] += i.displayAmount;
      partiesIn.putIfAbsent(g, () => <String>{}).add(_k(_partyOfInv(i)));
    }
    for (final p in _purch) {
      final g = groupOf(p.displayVendorName);
      m.putIfAbsent(g, () => [0, 0, 0])[2] += p.displayAmount;
      partiesIn.putIfAbsent(g, () => <String>{}).add(_k(p.displayVendorName));
    }
    final keys = m.keys.toList()..sort();
    final rows = keys.map((g) {
      final v = m[g]!;
      return [g, '${partiesIn[g]?.length ?? 0}', _money(v[1]), _money(v[2])];
    }).toList();
    return _Out(
      cols: ['Party Group', 'Parties', 'Sale Amount', 'Purchase Amount'],
      numCols: {1, 2, 3},
      rows: rows,
      note: 'Party groups are not saved in this app, so parties are grouped as Customers / Vendors.',
    );
  }

  _Out _rItemSerial() {
    final rows = <List<String>>[];
    for (final i in _invFiltered) {
      for (final sn in i.serialNumbers) {
        if (sn.trim().isEmpty) continue;
        rows.add([i.name, sn.trim(), i.category, i.location.isEmpty ? '--' : i.location, _invFirm(i.branch)]);
      }
    }
    rows.sort((a, b) => _k(a[0]).compareTo(_k(b[0])));
    return _Out(
      cols: ['Item', 'Serial No', 'Category', 'Location', 'Firm'],
      rows: rows,
      summary: [MapEntry('Serial numbers', '${rows.length}')],
      note: 'Serial numbers saved on Inventory items.',
    );
  }

  _Out _rExpenseItem() {
    final m = <String, List<double>>{};
    final names = <String, String>{};
    for (final x in _exp) {
      final label = x.paidTo.trim().isNotEmpty ? x.paidTo.trim() : (x.notes.trim().isEmpty ? x.category : x.notes.trim());
      final k = _k(label);
      names.putIfAbsent(k, () => label);
      final v = m.putIfAbsent(k, () => [0, 0]);
      v[0] += 1;
      v[1] += x.amount;
    }
    final keys = m.keys.toList()..sort((a, b) => m[b]![1].compareTo(m[a]![1]));
    final rows = keys.map((k) => [names[k]!, _qty(m[k]![0]), _money(m[k]![1])]).toList();
    return _Out(
      cols: ['Expense Item / Paid To', 'Count', 'Amount'],
      numCols: {1, 2},
      rows: rows,
      summary: [MapEntry('Total', _money(m.values.fold(0.0, (s, v) => s + v[1])))],
      note: _expenses.isEmpty ? 'No expenses saved yet.' : null,
    );
  }

  _Out _rEmpty(List<String> cols, String note) => _Out(cols: cols, rows: const [], note: note);

  _Out _rEstimate() {
    final list = _estimates.where((e) => _branchOk(e.branch) && _inRange(e.estimateDateTime ?? e.addedAt)).toList();
    double t = 0;
    final rows = list.map((e) {
      t += e.grandTotal;
      return [_date(e.estimateDateTime ?? e.addedAt), e.referenceNo, e.partyName, e.effectiveStatus, _firm(e.branch), _money(e.grandTotal)];
    }).toList();
    return _Out(
      cols: ['Date', 'Ref No', 'Party', 'Status', 'Firm', 'Total'],
      numCols: {5},
      rows: rows,
      summary: [
        MapEntry('Estimates', '${list.length}'),
        MapEntry('Converted', '${list.where((e) => e.isConverted).length}'),
        MapEntry('Total', _money(t)),
      ],
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // EXPORT
  // ═══════════════════════════════════════════════════════════════════════
  String get _rangeText => '${_date(_from)} to ${_date(_to)}';

  String _fileStem(_RDef r) => '${r.title.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')}_${_date(_from)}_${_date(_to)}';

  Future<void> _exportExcel(_RDef r, _Out o, List<List<String>> rows) async {
    setState(() => _exporting = true);
    try {
      final excel = xl.Excel.createExcel();
      final name = r.title.length > 28 ? r.title.substring(0, 28) : r.title;
      final sheet = excel[name.replaceAll(RegExp(r'[\\/*?:\[\]]'), ' ')];
      sheet.appendRow([xl.TextCellValue('${r.title} — ${r.dated ? _rangeText : 'as on ${_date(DateTime.now())}'}'
          '${_branch == null ? '' : ' — ${branchDisplayName(_branch)}'}')]);
      for (final s in o.summary) {
        sheet.appendRow([xl.TextCellValue(s.key), xl.TextCellValue(s.value)]);
      }
      sheet.appendRow([xl.TextCellValue('')]);
      sheet.appendRow(o.cols.map((c) => xl.TextCellValue(c)).toList());
      for (final row in rows) {
        sheet.appendRow(row.map((c) => xl.TextCellValue(c)).toList());
      }
      if (excel.sheets.containsKey('Sheet1') && name != 'Sheet1') excel.delete('Sheet1');
      final bytes = excel.encode() ?? <int>[];
      await ExcelExportService.download(bytes, '${_fileStem(r)}.xlsx');
    } catch (e) {
      _snack('Excel export failed: $e', error: true);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _printPdf(_RDef r, _Out o, List<List<String>> rows) async {
    setState(() => _exporting = true);
    try {
      final doc = pw.Document();
      final wide = o.cols.length > 6;
      doc.addPage(pw.MultiPage(
        pageFormat: wide ? PdfPageFormat.a4.landscape : PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(24),
        build: (_) => [
          pw.Text('Chennai Drone Academy', style: pw.TextStyle(fontSize: 10, color: PdfColors.grey700)),
          pw.SizedBox(height: 2),
          pw.Text(r.title, style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
          pw.Text(
            '${r.dated ? _rangeText : 'As on ${_date(DateTime.now())}'}'
                '${_branch == null ? '  ·  All firms' : '  ·  ${branchDisplayName(_branch)}'}'
                '${_party != null && r.picker == _Picker.party ? '  ·  Party: $_party' : ''}'
                '${_item != null && r.picker == _Picker.item ? '  ·  Item: $_item' : ''}',
            style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
          ),
          pw.SizedBox(height: 8),
          if (o.summary.isNotEmpty)
            pw.Wrap(spacing: 14, runSpacing: 4, children: [
              for (final s in o.summary)
                pw.Text('${s.key}: ${s.value.replaceAll('₹', 'Rs.')}', style: const pw.TextStyle(fontSize: 9)),
            ]),
          pw.SizedBox(height: 8),
          pw.TableHelper.fromTextArray(
            headers: o.cols,
            data: rows.map((row) => row.map((c) => c.replaceAll('₹', 'Rs.').replaceAll('−', '-')).toList()).toList(),
            headerStyle: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
            headerDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFF0A1628)),
            cellStyle: const pw.TextStyle(fontSize: 7.5),
            cellAlignments: {for (final i in o.numCols) i: pw.Alignment.centerRight},
            oddRowDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFFF5F7FA)),
            cellPadding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
          ),
          if (o.note != null) ...[
            pw.SizedBox(height: 8),
            pw.Text(o.note!.replaceAll('−', '-'), style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
          ],
        ],
      ));
      final bytes = await doc.save();
      await Printing.layoutPdf(name: '${_fileStem(r)}.pdf', onLayout: (_) async => bytes);
    } catch (e) {
      _snack('PDF failed: $e', error: true);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  void _snack(String m, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(m),
      backgroundColor: error ? kRed : kGreen,
      behavior: SnackBarBehavior.floating,
    ));
  }

  // ═══════════════════════════════════════════════════════════════════════
  // FILTER ACTIONS
  // ═══════════════════════════════════════════════════════════════════════
  /// Vyapar-style periods. Month / quarter / year always run from their
  /// first day to their LAST day (e.g. This Month = 01/12/2026 – 31/12/2026).
  ({DateTime from, DateTime to}) _rangeOf(_Quick q) {
    final now = DateTime.now();
    final today = _day(now);
    final qs = ((now.month - 1) ~/ 3) * 3 + 1; // first month of this quarter
    final fy = now.month >= 4 ? now.year : now.year - 1; // financial year start (1 Apr)
    final monday = today.subtract(Duration(days: today.weekday - 1));
    switch (q) {
      case _Quick.today:
        return (from: today, to: today);
      case _Quick.yesterday:
        final y = today.subtract(const Duration(days: 1));
        return (from: y, to: y);
      case _Quick.thisWeek:
        return (from: monday, to: monday.add(const Duration(days: 6)));
      case _Quick.lastWeek:
        final lm = monday.subtract(const Duration(days: 7));
        return (from: lm, to: lm.add(const Duration(days: 6)));
      case _Quick.thisMonth:
        return (from: DateTime(now.year, now.month, 1), to: DateTime(now.year, now.month + 1, 0));
      case _Quick.lastMonth:
        return (from: DateTime(now.year, now.month - 1, 1), to: DateTime(now.year, now.month, 0));
      case _Quick.thisQuarter:
        return (from: DateTime(now.year, qs, 1), to: DateTime(now.year, qs + 3, 0));
      case _Quick.lastQuarter:
        return (from: DateTime(now.year, qs - 3, 1), to: DateTime(now.year, qs, 0));
      case _Quick.thisYear:
        return (from: DateTime(now.year, 1, 1), to: DateTime(now.year, 12, 31));
      case _Quick.lastYear:
        return (from: DateTime(now.year - 1, 1, 1), to: DateTime(now.year - 1, 12, 31));
      case _Quick.thisFinYear:
        return (from: DateTime(fy, 4, 1), to: DateTime(fy + 1, 3, 31));
      case _Quick.lastFinYear:
        return (from: DateTime(fy - 1, 4, 1), to: DateTime(fy, 3, 31));
      case _Quick.all:
        return (from: DateTime(2000, 1, 1), to: DateTime(now.year + 1, 12, 31));
      case _Quick.custom:
        return (from: _from, to: _to);
    }
  }

  void _setQuick(_Quick q) {
    final r = _rangeOf(q);
    setState(() {
      _quick = q;
      _from = _day(r.from);
      _to = _day(r.to);
    });
  }

  String _quickLabel(_Quick q) {
    switch (q) {
      case _Quick.today:
        return 'Today';
      case _Quick.yesterday:
        return 'Yesterday';
      case _Quick.thisWeek:
        return 'This Week';
      case _Quick.lastWeek:
        return 'Last Week';
      case _Quick.thisMonth:
        return 'This Month';
      case _Quick.lastMonth:
        return 'Last Month';
      case _Quick.thisQuarter:
        return 'This Quarter';
      case _Quick.lastQuarter:
        return 'Last Quarter';
      case _Quick.thisYear:
        return 'This Year';
      case _Quick.lastYear:
        return 'Last Year';
      case _Quick.thisFinYear:
        return 'This Financial Year';
      case _Quick.lastFinYear:
        return 'Last Financial Year';
      case _Quick.all:
        return 'All Dates';
      case _Quick.custom:
        return 'Custom';
    }
  }

  /// After the dates are picked by hand: show the matching period name
  /// (e.g. 01/12 – 31/12 → "This Month"), otherwise "Custom".
  _Quick _matchQuick() {
    for (final q in _Quick.values) {
      if (q == _Quick.custom || q == _Quick.all) continue;
      final r = _rangeOf(q);
      if (_day(r.from) == _from && _day(r.to) == _to) return q;
    }
    return _Quick.custom;
  }

  Future<void> _pickDate(bool isFrom) async {
    final now = DateTime.now();
    final picked = await pickReportDate(
      context,
      initial: isFrom ? (_from.year < 2020 ? _day(now) : _from) : (_to.year > now.year + 1 ? _day(now) : _to),
      first: DateTime(2000),
      last: DateTime(now.year + 2, 12, 31),
      title: isFrom ? 'FROM DATE' : 'TO DATE',
    );
    if (picked == null) return;
    setState(() {
      if (isFrom) {
        _from = _day(picked);
        if (_to.isBefore(_from)) _to = _from;
      } else {
        _to = _day(picked);
        if (_from.isAfter(_to)) _from = _to;
      }
      _quick = _matchQuick();
    });
  }

  Future<void> _pickFromList(String title, List<String> options, ValueChanged<String> onPick) async {
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => _SearchPickDialog(title: title, options: options),
    );
    if (res != null) onPick(res);
  }

  ({DateTime from, DateTime to, _Quick quick})? _beforeDaybook;

  void _select(_RDef r) {
    final wasDaybook = _selected?.id == 'daybook';
    setState(() {
      _selected = r;
      _rowSearch = '';
      _rowSearchCtrl.clear();
    });
    // Day Book opens on Today (like Vyapar); leaving it brings back the dates you had.
    if (r.id == 'daybook' && !wasDaybook) {
      _beforeDaybook = (from: _from, to: _to, quick: _quick);
      _setQuick(_Quick.today);
    } else if (r.id != 'daybook' && wasDaybook && _beforeDaybook != null) {
      final b = _beforeDaybook!;
      setState(() {
        _from = b.from;
        _to = b.to;
        _quick = b.quick;
      });
      _beforeDaybook = null;
    }
  }

  // ═══════════════════════════════════════════════════════════════════════
  // UI
  // ═══════════════════════════════════════════════════════════════════════
  List<_RDef> get _visibleReports => _reports.where((r) {
    if (r.sales && !_canSales) return false;
    if (r.purchases && !_canPurchases) return false;
    if (_reportSearch.trim().isEmpty) return true;
    return r.title.toLowerCase().contains(_reportSearch.trim().toLowerCase());
  }).toList();

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 900;
    final sel = _selected;
    return PopScope(
      canPop: wide || sel == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && sel != null) setState(() => _selected = null);
      },
      child: Scaffold(
        backgroundColor: kBg,
        appBar: AppBar(
          backgroundColor: kNavy,
          foregroundColor: Colors.white,
          elevation: 0,
          title: Text(
            !wide && sel != null ? sel.title : 'Reports · Details',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          actions: [
            IconButton(
              tooltip: 'Refresh data',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: _loading ? null : () => _load(force: true),
            ),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator(color: kTeal))
            : _error != null
            ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('Could not load: $_error')))
            : wide
            ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(width: 240, child: _reportList()),
          const VerticalDivider(width: 1, color: kBorder),
          Expanded(
            child: sel == null ? _pickHint() : _reportPanel(sel),
          ),
        ])
            : (sel == null ? _reportList() : _reportPanel(sel)),
      ),
    );
  }

  Widget _pickHint() => const Center(
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.insert_chart_outlined_rounded, size: 56, color: kMute),
      SizedBox(height: 10),
      Text('Select a report from the left', style: TextStyle(color: kSub, fontSize: 14, fontWeight: FontWeight.w600)),
    ]),
  );

  // ── Left menu (Vyapar style: tinted group bars, plain report names) ─────
  static const Color kGroupBg = Color(0xFFE8F5F3);
  static const Color kMenuText = Color(0xFF111827);

  Widget _reportList() {
    final list = _visibleReports;
    final groups = <String, List<_RDef>>{};
    for (final r in list) {
      groups.putIfAbsent(r.group, () => []).add(r);
    }
    return Container(
      color: Colors.white,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
          child: TextField(
            controller: _reportSearchCtrl,
            onChanged: (v) => setState(() => _reportSearch = v),
            style: const TextStyle(fontSize: 13, color: kText),
            decoration: InputDecoration(
              hintText: 'Search reports',
              hintStyle: const TextStyle(color: kMute, fontSize: 12.5),
              prefixIcon: const Icon(Icons.search_rounded, size: 19, color: kMute),
              isDense: true,
              filled: true,
              fillColor: kHeaderBg,
              contentPadding: const EdgeInsets.symmetric(vertical: 9),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: const BorderSide(color: kBorder)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: const BorderSide(color: kBorder)),
            ),
          ),
        ),
        Expanded(
          child: list.isEmpty
              ? const Center(child: Text('No report found', style: TextStyle(color: kSub)))
              : ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              for (final g in groups.entries) ...[
                Container(
                  width: double.infinity,
                  color: kGroupBg,
                  margin: const EdgeInsets.only(top: 6),
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                  child: Text(g.key,
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF374151))),
                ),
                for (final r in g.value) _reportTile(r),
              ],
            ],
          ),
        ),
      ]),
    );
  }

  Widget _reportTile(_RDef r) {
    final sel = _selected?.id == r.id;
    return InkWell(
      onTap: () => _select(r),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(20, 10, 12, 10),
        decoration: BoxDecoration(
          color: sel ? const Color(0xFFFFEEF0) : null,
          border: Border(left: BorderSide(color: sel ? kRed : Colors.transparent, width: 3)),
        ),
        child: Text(r.title,
            style: TextStyle(
                fontSize: 13.5,
                fontWeight: sel ? FontWeight.w700 : FontWeight.w600,
                color: sel ? kRed : kMenuText)),
      ),
    );
  }

  Widget _fileIcon(String text, Color color, String tooltip, VoidCallback? onTap) => Tooltip(
    message: tooltip,
    child: InkWell(
      borderRadius: BorderRadius.circular(4),
      onTap: onTap,
      child: Container(
        width: 30,
        height: 30,
        margin: const EdgeInsets.only(left: 12),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: onTap == null ? kMute : color,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(text,
            style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800)),
      ),
    ),
  );

  /// Reload only the sale data, without the full-page spinner, so the
  /// Sale report keeps its filters (used after import / edit / new sale).
  Future<void> _reloadSales() async {
    try {
      final r = await Future.wait<List<dynamic>>([
        InvoiceService().fetchInvoices(forceRefresh: true),
        SaleReturnService.getAllSaleReturns(forceRefresh: true),
      ]);
      _invoices = r[0].cast<Invoice>();
      _saleReturns = r[1].cast<SaleReturn>();
      _buildIndexes();
      if (mounted) setState(() {});
    } catch (e) {
      _snack('Could not reload sales: $e', error: true);
    }
  }

  Future<void> _reloadPurchases() async {
    try {
      _purchases = await PurchaseService.getAllPurchases(forceRefresh: true);
      _buildIndexes();
      if (mounted) setState(() {});
    } catch (e) {
      _snack('Could not reload purchases: $e', error: true);
    }
  }

  /// Every transaction as a Day Book line (all dates; the view picks one).
  ///  • Sale: Money In = payments taken with the sale on that day (or the
  ///    full amount for a "Paid" sale with no payment lines). Later
  ///    payments recorded on the invoice show as "Sale Payment" lines.
  ///    Payments that came from a Payment-In are shown on the Payment-In.
  ///  • Purchase / Payment-Out / Expense / Credit Note → Money Out.
  ///  • Payment-In / Purchase Return → Money In.  Estimate → no money.
  List<DayBookRow> _dayBookRows() {
    final out = <DayBookRow>[];
    final piIds = {for (final x in _paymentIns) if (x.id != null) x.id!};
    bool fromPaymentIn(String payId) => piIds.contains(payId.split('_').first);
    bool same(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

    for (final i in _invoices) {
      final d = i.purchaseDateTime ?? i.addedAt;
      if (d == null) continue;
      final cancelled = i.status == 'Cancelled';
      final own = i.payments.where((p) => !fromPaymentIn(p.id)).toList();
      double inToday;
      if (cancelled) {
        inToday = 0;
      } else if (i.payments.isEmpty) {
        inToday = i.status == 'Paid' ? i.displayAmount : 0;
      } else {
        inToday = own.where((p) => same(p.date, d)).fold(0.0, (s, p) => s + p.amount);
      }
      out.add(DayBookRow(
        date: d,
        name: _partyOfInv(i),
        ref: i.invoiceNo,
        type: cancelled ? 'Sale [Cancelled]' : 'Sale',
        paymentType: i.payments.isNotEmpty ? i.payments.last.method : i.paymentMode,
        total: cancelled ? 0 : i.displayAmount,
        moneyIn: inToday.clamp(0, double.infinity).toDouble(),
        branch: i.branch,
        invoice: i,
      ));
      if (cancelled) continue;
      for (final p in own.where((p) => !same(p.date, d))) {
        out.add(DayBookRow(
          date: p.date,
          name: _partyOfInv(i),
          ref: i.invoiceNo,
          type: 'Sale Payment',
          paymentType: p.method,
          total: p.amount,
          moneyIn: p.amount,
          branch: i.branch,
          invoice: i,
        ));
      }
    }
    for (final x in _paymentIns) {
      final d = _parse(x.paymentDate) ?? x.createdAt;
      if (d == null) continue;
      out.add(DayBookRow(
          date: d, name: x.customerName, ref: x.referenceNumber, type: 'Payment-In',
          paymentType: x.paymentMode, total: x.amount, moneyIn: x.amount, branch: x.branch));
    }
    for (final p in _purchases) {
      final d = _parse(p.purchaseDate) ?? p.createdAt;
      if (d == null) continue;
      final m = RegExp(r'Balance due in Vyapar:\s*([0-9.]+)').firstMatch(p.description ?? '');
      final due = m == null ? 0.0 : (double.tryParse(m.group(1)!) ?? 0.0);
      out.add(DayBookRow(
          date: d, name: p.displayVendorName, ref: p.invoiceNumber, type: 'Purchase',
          paymentType: p.paymentType, total: p.displayAmount,
          moneyOut: (p.displayAmount - due).clamp(0, double.infinity).toDouble(), branch: p.branch, purchase: p));
    }
    for (final x in _paymentOuts) {
      final d = _parse(x.paymentDate) ?? x.createdAt;
      if (d == null) continue;
      out.add(DayBookRow(
          date: d, name: x.vendorName, ref: x.referenceNumber, type: 'Payment-Out',
          paymentType: x.paymentMode, total: x.amount, moneyOut: x.amount, branch: x.branch));
    }
    for (final x in _saleReturns) {
      final d = _parse(x.returnDate) ?? x.createdAt;
      if (d == null) continue;
      final m = RegExp(r'Balance to pay:\s*([0-9.]+)').firstMatch(x.reason);
      final due = m == null ? 0.0 : (double.tryParse(m.group(1)!) ?? 0.0);
      out.add(DayBookRow(
          date: d, name: x.customerName, ref: x.referenceInvoice,
          type: x.referenceInvoice.startsWith('CN-') ? 'Credit Note' : 'Sale Return',
          paymentType: '', total: x.amount,
          moneyOut: (x.amount - due).clamp(0, double.infinity).toDouble(), branch: x.branch));
    }
    for (final x in _purchaseReturns) {
      final d = _parse(x.returnDate) ?? x.createdAt;
      if (d == null) continue;
      out.add(DayBookRow(
          date: d, name: x.vendorName, ref: x.referenceInvoice, type: 'Purchase Return',
          paymentType: '', total: x.amount, moneyIn: x.amount, branch: x.branch));
    }
    for (final x in _expenses) {
      final d = _parse(x.expenseDate) ?? x.createdAt;
      if (d == null) continue;
      out.add(DayBookRow(
          date: d, name: x.paidTo, ref: x.category, type: 'Expense',
          paymentType: '', total: x.amount, moneyOut: x.amount, branch: x.branch));
    }
    for (final e in _estimates) {
      final d = e.estimateDateTime ?? e.addedAt;
      if (d == null) continue;
      out.add(DayBookRow(
          date: d, name: e.partyName, ref: e.referenceNo, type: 'Estimate',
          paymentType: '', total: e.grandTotal, branch: e.branch));
    }
    return out;
  }

  /// Every document as one All Transactions line (all dates).
  List<TxnRow> _allTxnRows() {
    final out = <TxnRow>[];
    String st(double total, double done, double bal) =>
        bal <= 0.01 ? 'Paid' : (done > 0.009 ? 'Partial' : 'Unpaid');
    double due(String text, String label) {
      final m = RegExp('$label:\\s*([0-9.]+)').firstMatch(text);
      return m == null ? 0.0 : (double.tryParse(m.group(1)!) ?? 0.0);
    }

    for (final i in _invoices) {
      final d = i.purchaseDateTime ?? i.addedAt;
      if (d == null) continue;
      if (i.status == 'Cancelled') {
        out.add(TxnRow(
            date: d, ref: i.invoiceNo, party: _partyOfInv(i), type: 'Sale [Cancelled]', total: 0,
            paymentType: i.paymentMode, status: 'Cancelled', description: i.notes ?? '', branch: i.branch,
            items: i.lineItems, invoice: i));
        continue;
      }
      final rec = _received(i);
      final bal = _invBalance(i);
      out.add(TxnRow(
        date: d,
        ref: i.invoiceNo,
        party: _partyOfInv(i),
        type: 'Sale',
        total: i.displayAmount,
        paymentType: i.payments.isNotEmpty ? i.payments.last.method : i.paymentMode,
        received: rec,
        balance: bal,
        status: i.effectiveStatus == 'Overdue' ? 'Overdue' : st(i.displayAmount, rec, bal),
        description: i.notes ?? '',
        branch: i.branch,
        cashIn: rec,
        items: i.lineItems,
        invoice: i,
      ));
    }
    for (final x in _paymentIns) {
      final d = _parse(x.paymentDate) ?? x.createdAt;
      if (d == null) continue;
      out.add(TxnRow(
          date: d, ref: x.referenceNumber, party: x.customerName, type: 'Payment-In', total: x.amount,
          paymentType: x.paymentMode, received: x.amount, status: 'Paid', description: x.notes,
          branch: x.branch, cashIn: x.advanceAmount));
    }
    for (final p in _purchases) {
      final d = _parse(p.purchaseDate) ?? p.createdAt;
      if (d == null) continue;
      final b = due(p.description ?? '', 'Balance due in Vyapar');
      final paid = (p.displayAmount - b).clamp(0, double.infinity).toDouble();
      out.add(TxnRow(
          date: d, ref: p.invoiceNumber, party: p.displayVendorName, type: 'Purchase', total: p.displayAmount,
          paymentType: p.paymentType, paid: paid, balance: b, status: st(p.displayAmount, paid, b),
          description: p.description ?? '', branch: p.branch, cashOut: paid, items: p.lineItems, purchase: p));
    }
    for (final x in _paymentOuts) {
      final d = _parse(x.paymentDate) ?? x.createdAt;
      if (d == null) continue;
      out.add(TxnRow(
          date: d, ref: x.referenceNumber, party: x.vendorName, type: 'Payment-Out', total: x.amount,
          paymentType: x.paymentMode, paid: x.amount, status: 'Paid', branch: x.branch, cashOut: x.amount));
    }
    for (final x in _saleReturns) {
      final d = _parse(x.returnDate) ?? x.createdAt;
      if (d == null) continue;
      final b = due(x.reason, 'Balance to pay');
      final paid = (x.amount - b).clamp(0, double.infinity).toDouble();
      out.add(TxnRow(
          date: d, ref: x.referenceInvoice, party: x.customerName,
          type: x.referenceInvoice.startsWith('CN-') ? 'Credit Note' : 'Sale Return', total: x.amount,
          paid: paid, balance: b, status: st(x.amount, paid, b), description: x.reason, branch: x.branch,
          cashOut: paid));
    }
    for (final x in _purchaseReturns) {
      final d = _parse(x.returnDate) ?? x.createdAt;
      if (d == null) continue;
      out.add(TxnRow(
          date: d, ref: x.referenceInvoice, party: x.vendorName, type: 'Purchase Return', total: x.amount,
          received: x.amount, status: 'Paid', branch: x.branch, cashIn: x.amount));
    }
    for (final x in _expenses) {
      final d = _parse(x.expenseDate) ?? x.createdAt;
      if (d == null) continue;
      out.add(TxnRow(
          date: d, ref: '', party: x.paidTo, category: x.category, type: 'Expense', total: x.amount,
          paid: x.amount, status: 'Paid', branch: x.branch, cashOut: x.amount));
    }
    for (final e in _estimates) {
      final d = e.estimateDateTime ?? e.addedAt;
      if (d == null) continue;
      out.add(TxnRow(
          date: d, ref: e.referenceNo, party: e.partyName, type: 'Estimate', total: e.grandTotal,
          status: e.status, description: e.notes ?? '', branch: e.branch, items: e.lineItems));
    }
    return out;
  }

  /// Purchase price of an item: New Product (by id, else name), else the
  /// last purchase price of that item name. (0, false) when unknown.
  (double, bool) _costOf(String? productId, String name) {
    final np = (productId != null ? _npById[productId] : null) ?? _npByName[_k(name)];
    // 1. Vyapar's own cost (Stock Summary import), like Vyapar's profit.
    if (_vyCost.isNotEmpty) {
      for (final n in [name, name.split(' - ').first, np?.productName ?? '']) {
        final c = _vyCost[VyaparItemCostService.key(n)];
        if (n.trim().isNotEmpty && c != null) return (c, true);
      }
    }
    if (np != null && np.purchaseCost > 0) return (np.purchaseCost, true);
    final last = _lastPurchasePrice[_k(name)];
    if (last != null && last > 0) return (last, true);
    return (0.0, false);
  }

  Future<void> _importVyaparCosts() async {
    final saved = await VyaparItemCostDialog.show(context);
    if (!saved) return;
    try {
      _vyCost = await VyaparItemCostService.getCosts(forceRefresh: true);
      if (mounted) setState(() {});
    } catch (e) {
      _snack('Could not reload item costs: $e', error: true);
    }
  }

  /// One Bill Wise Profit row per sale invoice (cancelled ones left out).
  List<BillProfitRow> _billProfitRows() {
    final out = <BillProfitRow>[];
    for (final i in _invoices) {
      if (i.status == 'Cancelled') continue;
      final d = i.purchaseDateTime ?? i.addedAt;
      if (d == null) continue;
      final total = i.displayAmount;
      // Same as Vyapar: only the items' GST is taken out — the GST on
      // shipping stays in the profit.
      final tax = i.totalTax;
      final lines = <BillProfitLine>[];
      if (i.lineItems.isNotEmpty) {
        for (final li in i.lineItems) {
          final (c, known) = _costOf(li.newProductId, li.description);
          lines.add(BillProfitLine(
            name: li.description,
            qty: li.quantity,
            saleAmount: li.taxableAmount,
            tax: li.taxAmount,
            unitCost: li.unitPrice < 0 ? 0 : c, // "Discount / Round off" lines have no cost
            costKnown: li.unitPrice < 0 || known,
          ));
        }
      } else {
        final qty = i.quantity <= 0 ? 1 : i.quantity;
        final (c, known) = _costOf(null, i.productName);
        lines.add(BillProfitLine(
          name: i.productName.isEmpty ? 'Sale' : i.productName,
          qty: qty,
          saleAmount: total - tax,
          tax: tax,
          unitCost: c,
          costKnown: known,
        ));
      }
      final itemsNet = lines.fold(0.0, (s, l) => s + l.saleAmount);
      out.add(BillProfitRow(
        date: d,
        invoiceNo: i.invoiceNo,
        party: _partyOfInv(i),
        total: total,
        tax: tax,
        otherCharges: total - tax - itemsNet,
        lines: lines,
        branch: i.branch,
      ));
    }
    return out;
  }

  /// Profit & Loss figures for any period / firm (Vyapar layout).
  PnlData _pnl(DateTime from, DateTime to, String? branch) {
    final f = DateTime(from.year, from.month, from.day);
    final t = DateTime(to.year, to.month, to.day);
    bool firm(String? b) => branch == null || normalizeBranch(b) == branch;
    int where(DateTime? d) {
      if (d == null) return -2;
      final x = DateTime(d.year, d.month, d.day);
      return x.isBefore(f) ? -1 : (x.isAfter(t) ? 1 : 0); // -1 before, 0 in, 1 after
    }

    double sale = 0, gstPay = 0, cogsIn = 0, cogsAfter = 0;
    for (final i in _invoices) {
      if (i.status == 'Cancelled' || !firm(i.branch)) continue;
      final w = where(i.purchaseDateTime ?? i.addedAt);
      if (w < 0 && w != -1) continue;
      double cogs = 0;
      if (i.lineItems.isNotEmpty) {
        for (final li in i.lineItems) {
          if (li.unitPrice < 0) continue;
          cogs += _costOf(li.newProductId, li.description).$1 * li.quantity;
        }
      } else {
        cogs += _costOf(null, i.productName).$1 * (i.quantity <= 0 ? 1 : i.quantity);
      }
      if (w == 0) {
        sale += i.displayAmount;
        gstPay += i.totalTax + i.shippingTaxAmount;
        cogsIn += cogs;
      } else if (w == 1) {
        cogsAfter += cogs;
      }
    }
    double purchase = 0, gstRec = 0, purNetIn = 0, purNetAfter = 0;
    for (final p in _purchases) {
      if (!firm(p.branch)) continue;
      final w = where(_parse(p.purchaseDate) ?? p.createdAt);
      if (w == 0) {
        purchase += p.displayAmount;
        gstRec += p.totalTax;
        purNetIn += p.subtotal;
      } else if (w == 1) {
        purNetAfter += p.subtotal;
      }
    }
    double credit = 0, debit = 0, exp = 0;
    for (final x in _saleReturns) {
      if (firm(x.branch) && where(_parse(x.returnDate) ?? x.createdAt) == 0) credit += x.amount;
    }
    for (final x in _purchaseReturns) {
      if (firm(x.branch) && where(_parse(x.returnDate) ?? x.createdAt) == 0) debit += x.amount;
    }
    for (final x in _expenses) {
      if (firm(x.branch) && where(_parse(x.expenseDate) ?? x.createdAt) == 0) exp += x.amount;
    }
    // Stock value today, worked back to the "To" and "From" dates.
    double now = 0;
    for (final np in _newProducts) {
      if (!firm(np.branch) || np.quantity <= 0) continue;
      now += np.quantity * np.purchaseCost;
    }
    final closing = (now - purNetAfter + cogsAfter).clamp(0, double.infinity).toDouble();
    final opening = (closing - purNetIn + cogsIn).clamp(0, double.infinity).toDouble();
    return PnlData(
      sale: sale,
      creditNote: credit,
      purchase: purchase,
      debitNote: debit,
      gstPayable: gstPay,
      gstReceivable: gstRec,
      openingStock: opening,
      closingStock: closing,
      indirectExpenses: exp,
    );
  }

  /// Every party with its details (Customers) and balance — All parties /
  /// Parties page.
  List<PartyListRow> _partyListRows() {
    final cust = <String, CustomerDetails>{for (final c in _customers) _k(c.name): c};
    final rows = <PartyListRow>[];
    for (final e in _partyBalances().entries) {
      final c = cust[e.key];
      final net = e.value.receivable - e.value.payable;
      rows.add(PartyListRow(
        name: e.value.name,
        email: c?.email ?? '',
        phone: e.value.phone.isNotEmpty ? e.value.phone : (c?.phone ?? ''),
        address: c?.billingAddress ?? '',
        gstin: c?.gstin ?? '',
        receivable: net > 0 ? net : 0,
        payable: net < 0 ? -net : 0,
      ));
    }
    return rows;
  }

  /// Item lines for Party Report By Item (sale / purchase / returns).
  List<PartyItemLine> _partyItemLines() {
    String cat(String? id, String name) {
      final np = (id != null ? _npById[id] : null) ?? _npByName[_k(name)];
      final c = np?.category.trim() ?? '';
      return c.isEmpty ? 'Uncategorised' : c;
    }

    final out = <PartyItemLine>[];
    for (final i in _invoices) {
      if (i.status == 'Cancelled') continue;
      final d = i.purchaseDateTime ?? i.addedAt;
      if (d == null) continue;
      final party = _partyOfInv(i);
      if (i.lineItems.isNotEmpty) {
        for (final li in i.lineItems) {
          if (li.description == 'Discount / Round off') continue;
          out.add(PartyItemLine(
              date: d, party: party, item: li.description, category: cat(li.newProductId, li.description),
              isSale: true, qty: li.quantity.toDouble(), amount: li.lineTotal, branch: i.branch));
        }
      } else if (i.productName.trim().isNotEmpty) {
        out.add(PartyItemLine(
            date: d, party: party, item: i.productName, category: cat(null, i.productName),
            isSale: true, qty: i.quantity.toDouble(), amount: i.displayAmount, branch: i.branch));
      }
    }
    for (final p in _purchases) {
      final d = _parse(p.purchaseDate) ?? p.createdAt;
      if (d == null) continue;
      if (p.lineItems.isNotEmpty) {
        for (final li in p.lineItems) {
          if (li.description == 'Discount / Round off') continue;
          out.add(PartyItemLine(
              date: d, party: p.displayVendorName, item: li.description, category: cat(li.newProductId, li.description),
              isSale: false, qty: li.quantity.toDouble(), amount: li.lineTotal, branch: p.branch));
        }
      } else {
        out.add(PartyItemLine(
            date: d, party: p.displayVendorName, item: p.productName, category: cat(null, p.productName),
            isSale: false, qty: p.quantity.toDouble(), amount: p.displayAmount, branch: p.branch));
      }
    }
    for (final x in _saleReturns) {
      final d = _parse(x.returnDate) ?? x.createdAt;
      if (d == null) continue;
      out.add(PartyItemLine(
          date: d, party: x.customerName, item: x.productName, category: cat(null, x.productName),
          isSale: true, qty: -x.quantity.toDouble(), amount: -x.amount, branch: x.branch));
    }
    for (final x in _purchaseReturns) {
      final d = _parse(x.returnDate) ?? x.createdAt;
      if (d == null) continue;
      out.add(PartyItemLine(
          date: d, party: x.vendorName, item: x.productName, category: cat(null, x.productName),
          isSale: false, qty: -x.quantity.toDouble(), amount: -x.amount, branch: x.branch));
    }
    return out;
  }

  final DiscFilter _discFilter = DiscFilter();
  final SerialFilter _serialFilter = SerialFilter();

  List<DiscLine> get _discLines => [
    for (final l in _rangeLines.where((l) => l.isSale))
      DiscLine(
        date: l.date,
        ref: l.ref,
        party: l.party,
        item: l.name,
        category: _categoryOf(l),
        qty: l.qty,
        gross: l.gross,
        discount: l.discount,
      ),
  ];

  /// All categories: New Products + the ones used on sales.
  List<String> get _discCategories {
    final s = <String>{
      for (final p in _newProducts)
        if (p.category.trim().isNotEmpty) p.category.trim(),
      for (final l in _rangeLines.where((l) => l.isSale)) _categoryOf(l),
    };
    return s.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  String _categoryOfName(String item) {
    final np = _npByName[_k(item)];
    final c = np?.category.trim() ?? '';
    return c.isEmpty ? 'Uncategorised' : c;
  }

  /// Serial numbers from Purchases / Sales (the "Serial No." column) and
  /// Inventory items. Sold on a sale = "Sold", otherwise "In Stock".
  List<SerialLine> get _serialApp {
    final map = <String, SerialLine>{};
    List<String> split(String s) =>
        s.split(RegExp(r'[,;\n/]+')).map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    final sorted = _lines.where((l) => _branchOk(l.branch) && l.hsn.isNotEmpty).toList()
      ..sort((a, b) => (a.date ?? DateTime(2000)).compareTo(b.date ?? DateTime(2000)));
    for (final i in _invFiltered) {
      for (final sn in i.serialNumbers) {
        if (sn.trim().isEmpty) continue;
        map['${_k(i.name)}|${sn.trim().toLowerCase()}'] =
            SerialLine(item: i.name, serial: sn.trim(), status: 'In Stock', party: i.location);
      }
    }
    for (final l in sorted.where((l) => !l.isSale)) {
      for (final sn in split(l.hsn)) {
        map['${_k(l.name)}|${sn.toLowerCase()}'] =
            SerialLine(item: l.name, serial: sn, status: 'In Stock', date: l.date, ref: l.ref, party: l.party);
      }
    }
    for (final l in sorted.where((l) => l.isSale)) {
      for (final sn in split(l.hsn)) {
        map['${_k(l.name)}|${sn.toLowerCase()}'] =
            SerialLine(item: l.name, serial: sn, status: 'Sold', date: l.date, ref: l.ref, party: l.party);
      }
    }
    return map.values.toList();
  }

  /// Bank-Statement style "From [date] To [date]" box.
  Widget _bankDates() {
    final df = DateFormat('dd/MM/yyyy');
    Widget box(String label, DateTime d, bool isFrom) => InkWell(
      onTap: () => _pickDate(isFrom),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(label, style: const TextStyle(fontSize: 13, color: kSub)),
        const SizedBox(width: 6),
        Container(
          padding: const EdgeInsets.only(bottom: 2),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: kMute))),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(df.format(d), style: const TextStyle(fontSize: 13.5, color: kText)),
            const SizedBox(width: 6),
            const Icon(Icons.calendar_month_outlined, size: 18, color: kSub),
          ]),
        ),
      ]),
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      color: const Color(0xFFF4F5F7),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        box('From', _from, true),
        const SizedBox(width: 18),
        box('To', _to, false),
      ]),
    );
  }

  /// "This Month ▾" period picker (Today / This Month / Last Month /
  /// This Quarter / This Year / All / Custom) — sets the From–To dates.
  Widget _periodBox() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10),
    decoration: BoxDecoration(border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(8)),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<_Quick>(
        value: _quick,
        isDense: true,
        dropdownColor: Colors.white,
        style: const TextStyle(fontSize: 13, color: kText, fontWeight: FontWeight.w700),
        items: [for (final q in _Quick.values) DropdownMenuItem(value: q, child: Text(_quickLabel(q)))],
        onChanged: (q) {
          if (q == null || q == _Quick.custom) return; // custom = pick the dates
          _setQuick(q);
        },
      ),
    ),
  );

  /// Toolbar start for the upload pages: period + From–To dates + firm filter.
  Widget _uploadLeading(_RDef r) => Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
    _periodBox(),
    _bankDates(),
    _filterBar(
        _RDef(r.id, r.title, r.group, r.icon,
            dated: false, sales: r.sales, purchases: r.purchases, picker: r.picker, stockSource: r.stockSource),
        false),
  ]);

  final Map<String, TaxFilter> _taxFilters = {};
  final Map<String, ExpFilter> _expFilters = {};

  /// Expenses for the selected firm and From – To dates.
  List<Expense> get _expInRange => _expenses
      .where((x) => _branchOk(x.branch) && _inRange(_parse(x.expenseDate) ?? x.createdAt))
      .toList();

  Future<void> _openExpense([Expense? e]) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        settings: const RouteSettings(name: 'Add Expense'),
        builder: (_) => AddExpenseScreen(existing: e),
      ),
    );
    if (saved == true && mounted) await _load(force: true);
  }

  Future<void> _deleteExpense(Expense e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        title: const Text('Delete expense?', style: TextStyle(color: kText, fontWeight: FontWeight.w700, fontSize: 17)),
        content: Text('${e.category}  •  ₹${e.amount.toStringAsFixed(2)}  •  ${e.expenseDate}',
            style: const TextStyle(color: kText)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE94D5F), foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || e.id == null) return;
    try {
      await ExpenseService.delete(e.id!);
      if (mounted) await _load(force: true);
    } catch (err) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not delete: $err')));
      }
    }
  }

  final LoanFilter _loanFilter = LoanFilter();
  final Map<String, OrderFilter> _orderFilters = {};

  /// Sale + purchase orders for the firm and From – To dates.
  List<OrderRec> get _orderRecs => [
    for (final o in _so)
      OrderRec(
        date: _parse(o.orderDate) ?? o.createdAt,
        no: o.orderNo,
        party: o.customer?.name ?? '',
        due: _parse(o.deliveryDate),
        status: orderStatus(o.status),
        type: 'Sale Order',
        total: o.grandTotal,
        user: o.addedBy ?? '',
        items: [for (final li in o.lineItems) (name: li.description, qty: li.quantity.toDouble(), amount: li.lineTotal)],
      ),
    for (final o in _po)
      OrderRec(
        date: _parse(o.orderDate) ?? o.createdAt,
        no: o.poNumber ?? '',
        party: o.vendorName,
        due: _parse(o.expectedDeliveryDate),
        status: orderStatus(o.status),
        type: 'Purchase Order',
        total: _poAmount(o),
        items: o.lineItems.isNotEmpty
            ? [for (final li in o.lineItems) (name: li.description, qty: li.quantity.toDouble(), amount: li.lineTotal)]
            : [(name: o.productName, qty: o.quantity.toDouble(), amount: o.quantity * o.expectedCost)],
      ),
  ];

  /// Every party name the app knows (sales, purchases, orders) for the Party filter.
  List<String> get _allParties {
    final s = <String>{
      for (final l in _lines)
        if (l.party.trim().isNotEmpty && l.party.trim() != '--') l.party.trim(),
      for (final o in _saleOrders)
        if ((o.customer?.name ?? '').trim().isNotEmpty) o.customer!.name.trim(),
      for (final o in _purchaseOrders)
        if (o.vendorName.trim().isNotEmpty) o.vendorName.trim(),
    };
    return s.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  Widget _reportPanel(_RDef r) {
    // Sale/ Purchase Orders & Order Item: Vyapar filters + toolbar.
    if (r.id == 'orders' || r.id == 'orderitems') {
      final items = r.id == 'orderitems';
      final recs = _orderRecs;
      final parties = _allParties;
      final f = _orderFilters.putIfAbsent(r.id, () => OrderFilter());
      return Container(
        color: Colors.white,
        child: UploadedReportPanel(
          key: ValueKey('ord-${r.id}'),
          reportId: r.id,
          title: r.title,
          leading: _uploadLeading(r),
          from: _from,
          to: _to,
          defaultHeaders: items ? OrderReportView.itemHeaders : OrderReportView.orderHeaders,
          bodyBuilder: (ctx, body) =>
              OrderReportView(items: items, orders: recs, parties: parties, filter: f, body: body),
          exportRows: (body) => OrderReportView.export(items, recs, f, body),
        ),
      );
    }

    // Loan Statement: Vyapar layout (accounts, EMI, summary) + toolbar.
    if (r.id == 'loan') {
      return Container(
        color: Colors.white,
        child: UploadedReportPanel(
          key: const ValueKey('loan'),
          reportId: r.id,
          title: r.title,
          leading: _uploadLeading(r),
          from: _from,
          to: _to,
          defaultHeaders: LoanStatementView.headers,
          ensureColumns: const [],
          bodyBuilder: (ctx, body) => LoanStatementView(from: _from, to: _to, filter: _loanFilter, body: body),
          exportRows: (body) => LoanStatementView.export(_loanFilter),
        ),
      );
    }
    // Expense / Expense Category / Expense Item: Vyapar layout + toolbar.
    if (r.id == 'expense' || r.id == 'expensecat' || r.id == 'expenseitem') {
      final list = _expInRange;
      final f = _expFilters.putIfAbsent(r.id, () => ExpFilter());
      final actions = ExpActions(add: () => _openExpense(), edit: _openExpense, delete: _deleteExpense);
      return Container(
        color: Colors.white,
        child: UploadedReportPanel(
          key: ValueKey('exp-${r.id}'),
          reportId: r.id,
          title: r.title,
          leading: _uploadLeading(r),
          from: _from,
          to: _to,
          defaultHeaders: r.id == 'expense'
              ? ExpenseListView.headers
              : r.id == 'expensecat'
              ? ExpenseCategoryView.headers
              : ExpenseItemView.headers,
          bodyBuilder: (ctx, body) => r.id == 'expense'
              ? ExpenseListView(expenses: list, filter: f, body: body, actions: actions)
              : r.id == 'expensecat'
              ? ExpenseCategoryView(expenses: list, filter: f, body: body, actions: actions)
              : ExpenseItemView(expenses: list, filter: f, body: body, actions: actions),
          exportRows: (body) => r.id == 'expense'
              ? ExpenseListView.export(list, f, body)
              : r.id == 'expensecat'
              ? ExpenseCategoryView.export(list, f, body)
              : ExpenseItemView.export(list, f, body),
        ),
      );
    }

    // Form 27EQ / TCS Receivable / TDS Payable / TDS Receivable: Vyapar columns + toolbar.
    if (const {'form27eq', 'tcsrec', 'tdspay', 'tdsrec'}.contains(r.id)) {
      final kind = TaxReportKind.of(r.id);
      final tf = _taxFilters.putIfAbsent(r.id, () => TaxFilter());
      return Container(
        color: Colors.white,
        child: UploadedReportPanel(
          key: ValueKey('tax-${r.id}'),
          reportId: r.id,
          title: r.title,
          leading: _uploadLeading(r),
          from: _from,
          to: _to,
          defaultHeaders: kind.headers,
          ensureColumns: const [],
          bodyBuilder: (ctx, body) => TaxReportView(kind: kind, filter: tf, body: body),
          exportRows: (body) => TaxReportView.export(kind, tf, body),
        ),
      );
    }
    // Item Wise Discount / Item Serial Report: Vyapar layout + toolbar.
    if (r.id == 'itemdiscount' || r.id == 'itemserial') {
      _serialFilter
        ..from = _from
        ..to = _to;
      final isDisc = r.id == 'itemdiscount';
      final disc = isDisc ? _discLines : const <DiscLine>[];
      final cats = isDisc ? _discCategories : const <String>[];
      final serials = isDisc ? const <SerialLine>[] : _serialApp;
      return Container(
        color: Colors.white,
        child: UploadedReportPanel(
          key: ValueKey('vy-${r.id}'),
          reportId: r.id,
          title: r.title,
          leading: _uploadLeading(r),
          from: _from,
          to: _to,
          defaultHeaders: isDisc ? ItemDiscountView.headers : ItemSerialView.headers,
          ensureColumns: isDisc ? const ['Date'] : const ['Quantity', 'Date'],
          bodyBuilder: (ctx, body) => isDisc
              ? ItemDiscountView(
              lines: disc, categories: cats, filter: _discFilter, body: body, categoryOf: _categoryOfName)
              : ItemSerialView(app: serials, filter: _serialFilter, body: body),
          exportRows: (body) => isDisc
              ? ItemDiscountView.export(disc, _discFilter, body, _categoryOfName)
              : ItemSerialView.export(serials, _serialFilter, body),
        ),
      );
    }
    // Bank Statement: bank-wise statements with each bank's own Excel / PDF.
    if (r.id == 'bank') {
      return BankStatementPanel(initialFrom: _from, initialTo: _to);
    }
    // "Sale Purchase By Party Group" → same screen, grouped (all "General").
    if (r.id == 'partygroup') {
      return SalePurchasePartyView(
        key: const ValueKey('sale-purchase-group'),
        byGroup: true,
        txns: _allTxnRows(),
        initialFrom: _from,
        initialTo: _to,
        initialBranch: _branch,
      );
    }
    // "Sale Purchase By Party" → Vyapar-style, with Import from Vyapar.
    if (r.id == 'salepurchaseparty') {
      return SalePurchasePartyView(
        key: const ValueKey('sale-purchase-party'),
        txns: _allTxnRows(),
        parties: _partyListRows(),
        initialFrom: _from,
        initialTo: _to,
        initialBranch: _branch,
      );
    }
    // "Party Report By Item" → Vyapar-style, with Import from Vyapar.
    if (r.id == 'partyitem') {
      return PartyItemView(
        key: const ValueKey('party-item'),
        lines: _partyItemLines(),
        initialFrom: _from,
        initialTo: _to,
        initialBranch: _branch,
      );
    }
    // "All parties" → Vyapar-style list, with Import from Vyapar.
    if (r.id == 'allparties') {
      final rows = _partyListRows();
      return AllPartiesView(
        key: const ValueKey('all-parties'),
        rows: rows,
        txns: _allTxnRows(),
        onCustomersChanged: () => _load(force: true),
        firmPicker: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(4)),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: _branch ?? '',
              dropdownColor: Colors.white,
              style: const TextStyle(color: kText, fontSize: 13),
              iconEnabledColor: kText,
              items: [
                const DropdownMenuItem(value: '', child: Text('All Firms', style: TextStyle(color: kText))),
                for (final e in kBranchOptions.entries)
                  if (e.key != null)
                    DropdownMenuItem(value: e.key!, child: Text(e.value, style: const TextStyle(color: kText))),
              ],
              onChanged: (v) => setState(() => _branch = (v == null || v.isEmpty) ? null : v),
            ),
          ),
        ),
      );
    }
    // "Party wise Profit & Loss" → Vyapar-style, with Import from Vyapar.
    if (r.id == 'partypnl') {
      final phones = <String, String>{};
      String k(String s) => s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
      for (final c in _customers) {
        if ((c.phone ?? '').trim().isNotEmpty) phones.putIfAbsent(k(c.name), () => c.phone!.trim());
      }
      for (final i in _invoices) {
        final ph = (i.customer?.phone ?? '').trim();
        if (ph.isNotEmpty) phones.putIfAbsent(k(_partyOfInv(i)), () => ph);
      }
      return PartyWiseProfitView(
        key: const ValueKey('party-wise-profit'),
        bills: _billProfitRows(),
        phones: phones,
        initialFrom: _from,
        initialTo: _to,
        initialBranch: _branch,
      );
    }
    // "Party Statement" → Vyapar-style statement (Vyapar / Accounting view).
    if (r.id == 'partystatement') {
      return PartyStatementView(
        key: const ValueKey('party-statement'),
        rows: _allTxnRows(),
        initialFrom: _from,
        initialTo: _to,
        initialBranch: _branch,
        initialParty: _party,
      );
    }
    // "Stock summary" (New Products) → Vyapar-style list. The Inventory
    // source keeps the old table (it has the New Products / Inventory switch).
    if (r.id == 'stocksummary' && !_stockFromInventory) {
      return StockSummaryView(
        key: const ValueKey('stock-summary'),
        products: _newProducts,
        initialBranch: _branch,
        onShowInventory: () => setState(() => _stockFromInventory = true),
        onReload: () => _load(force: true),
      );
    }
    // "Profit & Loss" → Vyapar-style report (Vyapar / Accounting view).
    if (r.id == 'pnl') {
      return ProfitLossView(
        key: const ValueKey('profit-loss'),
        compute: _pnl,
        initialFrom: _from,
        initialTo: _to,
        initialBranch: _branch,
      );
    }
    // "Bill Wise Profit" → Vyapar-style profit on sale invoices.
    if (r.id == 'billprofit') {
      return BillWiseProfitView(
        key: const ValueKey('bill-wise-profit'),
        rows: _billProfitRows(),
        vyaparCostsDate: _vyCost.isEmpty ? null : VyaparItemCostService.lastImport,
        onImportCosts: _importVyaparCosts,
        initialFrom: _from,
        initialTo: _to,
        initialBranch: _branch,
      );
    }
    // "All Transactions" → Vyapar-style list + Vyapar-format Excel.
    if (r.id == 'alltxn') {
      return AllTransactionsView(
        key: const ValueKey('all-transactions'),
        rows: _allTxnRows(),
        initialFrom: _from,
        initialTo: _to,
        initialBranch: _branch,
      );
    }
    // "Day book" → Vyapar-style Day Book (one date, money in / out).
    if (r.id == 'daybook') {
      return DayBookView(
        key: const ValueKey('day-book'),
        rows: _dayBookRows(),
        initialDate: DateTime.now(),
        initialBranch: _branch,
      );
    }
    // "Purchase" → Vyapar-style Purchase Bills screen with Import from Vyapar.
    if (r.id == 'purchase') {
      return PurchaseBillsReportView(
        key: const ValueKey('purchase-bills-report'),
        purchases: _purchases,
        initialFrom: _from,
        initialTo: _to,
        initialBranch: _branch,
        onReload: _reloadPurchases,
      );
    }
    // "Sale" → Vyapar-style Sale Invoices screen (own filters, column
    // filters, Import from Vyapar, Excel / PDF / Print).
    if (r.id == 'sale') {
      return SaleInvoicesReportView(
        key: const ValueKey('sale-invoices-report'),
        invoices: _invoices,
        saleReturns: _saleReturns,
        initialFrom: _from,
        initialTo: _to,
        initialBranch: _branch,
        onReload: _reloadSales,
      );
    }
    // "GSTR 1" → the app table, plus Import from Vyapar (App / Vyapar switch).
    if (r.id == 'gstr1') {
      return Gstr1View(key: const ValueKey('gstr1'), appChild: _genericPanel(r));
    }
    // "GSTR 3B" → the app table, plus Import from Vyapar.
    if (r.id == 'gstr3b') {
      return Gstr3bView(key: const ValueKey('gstr3b'), appChild: _genericPanel(r));
    }
    // "Item Report By Party" / "Item Wise Profit And Loss" → Import from Vyapar.
    if (r.id == 'itemparty' || r.id == 'itempnl') {
      final pnl = r.id == 'itempnl';
      return VyaparSheetsView(
        key: ValueKey(r.id),
        appChild: _genericPanel(r),
        docId: pnl ? 'item_pnl' : 'item_party',
        title: r.title,
        cards: pnl ? _itemPnlCards : _itemPartyCards,
      );
    }
    // "SAC Report" → the app table, plus Import from Vyapar.
    if (r.id == 'sac') {
      return VyaparSheetsView(
        key: const ValueKey('sac'),
        appChild: _genericPanel(r),
        docId: 'sac',
        title: 'SAC Report',
        headKey: 'sac',
        cards: _sacCards,
      );
    }
    // "Stock Detail" → the app table, plus Import from Vyapar.
    if (r.id == 'stockdetail') {
      return VyaparSheetsView(
        key: const ValueKey('stockdetail'),
        appChild: _genericPanel(r),
        docId: 'stock_detail',
        title: 'Stock Detail',
        headKey: 'item code',
        cards: _stockDetailCards,
      );
    }
    // "Sale Summary By HSN" → the app table, plus Import from Vyapar.
    if (r.id == 'hsn') {
      return VyaparSheetsView(
        key: const ValueKey('hsn'),
        appChild: _genericPanel(r),
        docId: 'hsn',
        title: 'Sale Summary By HSN',
        headKey: 'hsn',
        cards: _hsnCards,
      );
    }
    return _genericPanel(r);
  }

  /// Sum of a column (by header text) in the first sheet that has it.
  /// Returns (rows, sum) or null when no header matches.
  (int, double)? _vyCol(List<VySheet> sheets, bool Function(String h) test) {
    for (final sh in sheets) {
      final hi = sh.headerWhere(test);
      if (hi < 0) continue;
      final head = sh.rows[hi];
      final norm = VyaparSaleImportService.normName;
      final k = head.indexWhere((c) => test(norm(c)));
      final data = sh.rowsAfter(hi).where((r) => r.any((c) => c.isNotEmpty)).toList();
      final sum = data.fold(0.0, (a, r) => a + (k < r.length ? VyaparSaleImportService.parseNum(r[k]) : 0));
      return (data.length, sum);
    }
    return null;
  }

  /// Cards for the imported Vyapar "Item Wise Profit And Loss" Excel.
  List<VyCard> _itemPnlCards(List<VySheet> sheets) {
    const dark = Color(0xFF1F2937);
    final profit = _vyCol(sheets, (h) => h.contains('profit'));
    final sale = _vyCol(sheets, (h) => h == 'sale' || h.startsWith('sale amount'));
    final purchase = _vyCol(sheets, (h) => h == 'purchase' || h.startsWith('purchase amount'));
    return [
      if (profit != null) ('Items', '${profit.$1}', dark),
      if (sale != null) ('Sale', _money(sale.$2), dark),
      if (purchase != null) ('Purchase', _money(purchase.$2), dark),
      if (profit != null)
        ('Net Profit / Loss', _money(profit.$2), profit.$2 < 0 ? const Color(0xFFE5484D) : const Color(0xFF0E9F6E)),
    ];
  }

  /// Cards for the imported Vyapar "Item Report By Party" Excel.
  List<VyCard> _itemPartyCards(List<VySheet> sheets) {
    const dark = Color(0xFF1F2937);
    final saleQ = _vyCol(sheets, (h) => h.contains('sale') && (h.contains('qty') || h.contains('quantity')));
    final saleA = _vyCol(sheets, (h) => h.contains('sale') && h.contains('amount'));
    final purQ = _vyCol(sheets, (h) => h.contains('purchase') && (h.contains('qty') || h.contains('quantity')));
    final purA = _vyCol(sheets, (h) => h.contains('purchase') && h.contains('amount'));
    String q(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);
    return [
      if (saleA != null) ('Parties', '${saleA.$1}', dark),
      if (saleQ != null) ('Sale Qty', q(saleQ.$2), dark),
      if (saleA != null) ('Sale Amount', _money(saleA.$2), const Color(0xFF0E9F6E)),
      if (purQ != null) ('Purchase Qty', q(purQ.$2), dark),
      if (purA != null) ('Purchase Amount', _money(purA.$2), const Color(0xFFE5484D)),
    ];
  }

  /// Cards for the imported Vyapar "SAC Wise Summary Report" Excel.
  /// Sheets: Sale Summary, Sale Item Details, Estimate Summary, Estimate Item Details.
  /// Summary columns: SAC. | Total Value | Taxable Value | IGST | CGST | SGST ...
  List<VyCard> _sacCards(List<VySheet> sheets) {
    const dark = Color(0xFF1F2937);
    double col(List<List<String>> rows, int k) =>
        rows.fold(0.0, (a, r) => a + (k < r.length ? VyaparSaleImportService.parseNum(r[k]) : 0));
    VySheet? find(String key) {
      for (final sh in sheets) {
        if (VyaparSaleImportService.normName(sh.name) == key) return sh;
      }
      return null;
    }
    final sale = (find('sale summary') ?? sheets.first).dataAfter('sac');
    final saleItems = find('sale item details')?.dataAfter('sac') ?? const <List<String>>[];
    final est = find('estimate summary')?.dataAfter('sac') ?? const <List<String>>[];
    final tax = col(sale, 3) + col(sale, 4) + col(sale, 5);
    return [
      ('SAC codes', '${sale.length}', dark),
      ('Service items', '${saleItems.length}', dark),
      ('Sale Value', _money(col(sale, 1)), const Color(0xFF0E9F6E)),
      ('Taxable Value', _money(col(sale, 2)), dark),
      ('Tax', _money(tax), const Color(0xFF2F6FE4)),
      if (est.isNotEmpty) ('Estimate Value', _money(col(est, 1)), const Color(0xFFB7791F)),
    ];
  }

  /// Cards for the imported Vyapar "Stock Detail Report" Excel.
  /// Item Code | Item Name | Unit | Category | Begining Quantity | Quantity In |
  /// Purchase Amount | Quantity Out | Sale Amount | Closing Quantity
  List<VyCard> _stockDetailCards(List<VySheet> sheets) {
    if (sheets.isEmpty) return const [];
    const dark = Color(0xFF1F2937);
    final rows = sheets.first
        .dataAfter('item code')
        .where((r) => !(r.length > 1 && r[1].trim().toLowerCase() == 'total'))
        .toList();
    double col(int k) => rows.fold(0.0, (a, r) => a + (k < r.length ? VyaparSaleImportService.parseNum(r[k]) : 0));
    String q(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
    return [
      ('Items', '${rows.length}', dark),
      ('Opening Qty', q(col(4)), dark),
      ('Qty In', q(col(5)), const Color(0xFF0E9F6E)),
      ('Purchase Amount', _money(col(6)), const Color(0xFF0E9F6E)),
      ('Qty Out', q(col(7)), const Color(0xFFE5484D)),
      ('Sale Amount', _money(col(8)), const Color(0xFFE5484D)),
      ('Closing Qty', q(col(9)), const Color(0xFF2F6FE4)),
    ];
  }

  /// Cards for the imported Vyapar "Sale Summary by HSN" Excel.
  /// HSN sheet: HSN. | Total Value | Taxable Value | IGST | CGST | SGST | CESS ...
  List<VyCard> _hsnCards(List<VySheet> sheets) {
    if (sheets.isEmpty) return const [];
    double col(List<List<String>> rows, int k) =>
        rows.fold(0.0, (a, r) => a + (k < r.length ? VyaparSaleImportService.parseNum(r[k]) : 0));
    final hsn = sheets.first.dataAfter('hsn');
    final items = sheets.length > 1 ? sheets[1].dataAfter('hsn') : const <List<String>>[];
    final igst = col(hsn, 3), cgst = col(hsn, 4), sgst = col(hsn, 5);
    return [
      ('HSN codes', '${hsn.length}', const Color(0xFF1F2937)),
      ('Items', '${items.length}', const Color(0xFF1F2937)),
      ('Total Value', _money(col(hsn, 1)), const Color(0xFF1F2937)),
      ('Taxable Value', _money(col(hsn, 2)), const Color(0xFF1F2937)),
      ('IGST', _money(igst), const Color(0xFF2F6FE4)),
      ('CGST', _money(cgst), const Color(0xFF2F6FE4)),
      ('SGST', _money(sgst), const Color(0xFF2F6FE4)),
      ('Total Tax', _money(igst + cgst + sgst), const Color(0xFFE5484D)),
    ];
  }

  /// The standard report table (title, filters, cards, rows, Pdf / xls).
  Widget _genericPanel(_RDef r) {
    final out = _build(r);
    final isBs = out.bsLeft != null;
    final q = _rowSearch.trim().toLowerCase();
    final rows = (q.isEmpty || isBs) ? out.rows : out.rows.where((row) => row.join(' ').toLowerCase().contains(q)).toList();

    // Stock Summary By Item Category, Item Batch, Item Serial, Item Wise
    // Discount: same toolbar as Bank Statement on the main page
    // (Add · Upload · Files · Excel · PDF · ⋮). Uploaded rows are shown in
    // the table; until something is uploaded, the app's own report is shown.
    // Every report gets the common toolbar (period · dates · firm · Add ·
    // Upload · Files · Excel · PDF · ⋮) — except Bank Statement (own page)
    // and Balance Sheet (two-column layout).
    if (r.id != 'bank' && r.id != 'bs') {
      final appBody = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (out.summary.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Wrap(spacing: 10, runSpacing: 10, children: [
              for (final s in out.summary) _summaryChip(s.key, s.value),
            ]),
          ),
        if (out.note != null)
          Container(
            color: const Color(0xFFFFF8E6),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(children: [
              const Icon(Icons.info_outline_rounded, size: 15, color: Color(0xFFB7791F)),
              const SizedBox(width: 8),
              Expanded(child: Text(out.note!, style: const TextStyle(fontSize: 11.5, color: Color(0xFF8A5A00)))),
            ]),
          ),
        const Divider(height: 1, color: kBorder),
        Expanded(child: _table(out, rows)),
      ]);
      return Container(
        color: Colors.white,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
            child: Text(r.title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: kText)),
          ),
          Expanded(
            child: UploadedReportPanel(
              reportId: r.id,
              title: r.title,
              leading: _uploadLeading(r),
              from: _from,
              to: _to,
              fallback: appBody,
              onAppExcel: () => _exportExcel(r, out, rows),
              onAppPdf: () => _printPdf(r, out, rows),
            ),
          ),
        ]),
      );
    }

    return Container(
      color: Colors.white,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // Title row: "Balance Sheet ............ [Pdf] [xls]"
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
          child: Row(children: [
            Expanded(
              child: Text(r.title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: kText)),
            ),
            _fileIcon('Pdf', const Color(0xFFE5483D), 'PDF / Print', _exporting ? null : () => _printPdf(r, out, rows)),
            _fileIcon('xls', const Color(0xFF1E9E48), 'Excel', _exporting ? null : () => _exportExcel(r, out, rows)),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
          child: _filterBar(r, isBs),
        ),
        if (!isBs && out.summary.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Wrap(spacing: 10, runSpacing: 10, children: [
              for (final s in out.summary) _summaryChip(s.key, s.value),
            ]),
          ),
        if (out.note != null)
          Container(
            color: const Color(0xFFFFF8E6),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(children: [
              const Icon(Icons.info_outline_rounded, size: 15, color: Color(0xFFB7791F)),
              const SizedBox(width: 8),
              Expanded(child: Text(out.note!, style: const TextStyle(fontSize: 11.5, color: Color(0xFF8A5A00)))),
            ]),
          ),
        const Divider(height: 1, color: kBorder),
        Expanded(child: isBs ? _balanceSheetView(out) : _table(out, rows)),
      ]),
    );
  }

  Widget _filterBar(_RDef r, bool isBs) {
    Widget dateBox(String label, DateTime d, bool isFrom) => InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => _pickDate(isFrom),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(8)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(label, style: const TextStyle(fontSize: 11.5, color: kSub, fontWeight: FontWeight.w600)),
          const SizedBox(width: 8),
          Text(_quick == _Quick.all && !r.asOn ? '--' : _date(d),
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: kText)),
          const SizedBox(width: 6),
          const Icon(Icons.calendar_today_rounded, size: 14, color: kBlue),
        ]),
      ),
    );

    Widget dropBox<T>(T value, List<T> items, String Function(T) label, ValueChanged<T?> onChanged) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(border: Border.all(color: kBorder), borderRadius: BorderRadius.circular(8)),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isDense: true,
          dropdownColor: Colors.white,
          style: const TextStyle(fontSize: 13, color: kText, fontWeight: FontWeight.w600),
          items: items.map((v) => DropdownMenuItem<T>(value: v, child: Text(label(v)))).toList(),
          onChanged: onChanged,
        ),
      ),
    );

    Widget pickBox(String label, String? value, VoidCallback onTap, VoidCallback onClear) => InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: value == null ? const Color(0xFFEAF1FF) : Colors.white,
          border: Border.all(color: value == null ? kBlue : kBorder),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(label == 'Party' ? Icons.person_rounded : Icons.inventory_2_rounded, size: 15, color: kBlue),
          const SizedBox(width: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 220),
            child: Text(value ?? 'Select $label',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: value == null ? kBlue : kText)),
          ),
          if (value != null) ...[
            const SizedBox(width: 4),
            InkWell(onTap: onClear, child: const Icon(Icons.close_rounded, size: 15, color: kMute)),
          ] else
            const Icon(Icons.arrow_drop_down_rounded, size: 18, color: kBlue),
        ]),
      ),
    );

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (r.dated) ...[
          dropBox<_Quick>(_quick, _Quick.values, _quickLabel, (v) {
            if (v != null && v != _Quick.custom) _setQuick(v);
          }),
          dateBox('From', _from, true),
          dateBox('To', _to, false),
        ],
        if (r.asOn) dateBox('As on', _to, false),
        dropBox<String?>(_branch, const [null, kBranch1, kBranch2],
                (v) => v == null ? 'All Firms' : branchDisplayName(v), (v) => setState(() => _branch = v)),
        if (r.stockSource)
          dropBox<bool>(_stockFromInventory, const [false, true],
                  (v) => v ? 'Inventory' : 'New Products', (v) => setState(() => _stockFromInventory = v ?? false)),
        if (r.picker == _Picker.party)
          pickBox('Party', _party, () => _pickFromList('Select Party', _partyNames, (v) => setState(() => _party = v)),
                  () => setState(() => _party = null)),
        if (r.picker == _Picker.item)
          pickBox('Item', _item, () => _pickFromList('Select Item', _itemNames, (v) => setState(() => _item = v)),
                  () => setState(() => _item = null)),
        if (!isBs)
          SizedBox(
            width: 200,
            child: TextField(
              controller: _rowSearchCtrl,
              onChanged: (v) => setState(() => _rowSearch = v),
              style: const TextStyle(fontSize: 13, color: kText),
              decoration: InputDecoration(
                hintText: 'Search in report',
                hintStyle: const TextStyle(color: kMute, fontSize: 12.5),
                prefixIcon: const Icon(Icons.search_rounded, size: 18, color: kMute),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: kBorder)),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: kBorder)),
              ),
            ),
          ),
      ],
    );
  }

  // ── Balance Sheet: two columns, open/close sections ─────────────────────
  // Sections that start closed (like Vyapar); tap to open.
  final Set<String> _bsClosed = <String>{
    "L/Capital Account/Owner's Equity",
    'L/Current Liabilities/Outward Duties & Taxes',
    'R/Current Assets/Sundry Debtors',
    'R/Current Assets/Input Duties & Taxes',
    'R/Current Assets/Bank Accounts',
    'R/Current Assets/Cash Accounts',
    'R/Current Assets/Other Current Assets',
  };

  static String _bsAmt(double v) {
    if (v.abs() < 0.005) return '0';
    final t = v.toStringAsFixed(2);
    return t.endsWith('.00') ? t.substring(0, t.length - 3) : t;
  }

  Widget _bsNodeView(_BsNode n, int depth, String path) {
    final key = '$path/${n.label}';
    final hasKids = n.children.isNotEmpty;
    final open = hasKids && !_bsClosed.contains(key);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      InkWell(
        onTap: hasKids
            ? () => setState(() => open ? _bsClosed.add(key) : _bsClosed.remove(key))
            : null,
        child: Padding(
          padding: EdgeInsets.fromLTRB(16.0 + depth * 30, 12, 16, 12),
          child: Row(children: [
            SizedBox(
              width: 22,
              child: hasKids
                  ? Icon(open ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded, size: 20, color: kBlue)
                  : const Center(child: Icon(Icons.circle, size: 6, color: kSub)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(n.label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: depth == 0 ? 14 : 13.5,
                      fontWeight: depth == 0 ? FontWeight.w600 : FontWeight.w500,
                      color: kText)),
            ),
            Text(_bsAmt(n.amount),
                style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: depth == 0 ? FontWeight.w600 : FontWeight.w500,
                    color: n.amount < 0 ? kRed : kText)),
          ]),
        ),
      ),
      if (open)
        for (final c in n.children) _bsNodeView(c, depth + 1, key),
      if (depth == 0) const Divider(height: 1, color: Color(0xFFF0F2F5)),
    ]);
  }

  Widget _bsSide(String id, List<_BsNode> nodes, String totalLabel, double total) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        color: kHeaderBg,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        child: const Row(children: [
          Expanded(child: Text('ACCOUNT', style: TextStyle(fontSize: 11, color: kSub, fontWeight: FontWeight.w600, letterSpacing: 0.4))),
          Text('AMOUNT', style: TextStyle(fontSize: 11, color: kSub, fontWeight: FontWeight.w600, letterSpacing: 0.4)),
        ]),
      ),
      Expanded(
        child: ListView(children: [for (final n in nodes) _bsNodeView(n, 0, id)]),
      ),
      Container(
        color: const Color(0xFFE6F1FD),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(children: [
          Expanded(
            child: Text(totalLabel, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Color(0xFF1565C0))),
          ),
          Text(_bsAmt(total), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Color(0xFF1565C0))),
        ]),
      ),
    ]);
  }

  Widget _balanceSheetView(_Out o) {
    final left = o.bsLeft!, right = o.bsRight!;
    final lt = left.fold(0.0, (s, n) => s + n.amount);
    final rt = right.fold(0.0, (s, n) => s + n.amount);
    final months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final asOn = '${months[_to.month - 1]} ${_to.day}, ${_to.year}';
    return LayoutBuilder(builder: (context, c) {
      final twoCol = c.maxWidth >= 720;
      final l = _bsSide('L', left, 'Total Equities & Liabilities', lt);
      final r = _bsSide('R', right, 'Total Assets', rt);
      final showVy = _bsVyapar && _vyBs != null;
      Widget chip(String label, bool vy) => Padding(
        padding: const EdgeInsets.only(left: 8),
        child: ChoiceChip(
          label: Text(label,
              style: TextStyle(
                  color: (showVy == vy) ? Colors.white : ((vy && _vyBs == null) ? kSub : kText),
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600)),
          selected: showVy == vy,
          selectedColor: kBlue,
          backgroundColor: kHeaderBg,
          disabledColor: kHeaderBg, // "Vyapar (not imported)" stays readable
          side: const BorderSide(color: kBorder),
          showCheckmark: false,
          onSelected: (vy && _vyBs == null) ? null : (_) => setState(() => _bsVyapar = vy),
        ),
      );
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 8,
            children: [
              Text(showVy ? '${_vyBs!.title}  (Vyapar)' : 'Balance Sheet as on $asOn',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: kText)),
              Row(mainAxisSize: MainAxisSize.min, children: [
                chip('App data', false),
                chip(_vyBs == null ? 'Vyapar (not imported)' : 'Vyapar (imported)', true),
                const SizedBox(width: 10),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: kBlue,
                    backgroundColor: const Color(0xFFE6F0FB),
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  ),
                  onPressed: _importVyaparBalanceSheet,
                  icon: const Icon(Icons.upload_file_rounded, size: 18),
                  label: const Text('Import from Vyapar', style: TextStyle(fontWeight: FontWeight.w600)),
                ),
              ]),
            ],
          ),
        ),
        Expanded(
          child: twoCol
              ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: l),
            const VerticalDivider(width: 2, thickness: 2, color: kBorder),
            Expanded(child: r),
          ])
              : DefaultTabController(
            length: 2,
            child: Column(children: [
              const TabBar(
                labelColor: kBlue,
                unselectedLabelColor: kSub,
                indicatorColor: kBlue,
                tabs: [Tab(text: 'Equities & Liabilities'), Tab(text: 'Assets')],
              ),
              Expanded(child: TabBarView(children: [l, r])),
            ]),
          ),
        ),
      ]);
    });
  }

  Widget _summaryChip(String label, String value) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(
      color: kHeaderBg,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: kBorder),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(label, style: const TextStyle(fontSize: 10.5, color: kSub, fontWeight: FontWeight.w600)),
      const SizedBox(height: 2),
      Text(value, style: const TextStyle(fontSize: 14, color: kText, fontWeight: FontWeight.w800)),
    ]),
  );

  Widget _table(_Out o, List<List<String>> rows) {
    if (rows.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('No data for these filters', style: TextStyle(color: kSub, fontWeight: FontWeight.w600)),
        ),
      );
    }
    return LayoutBuilder(builder: (context, c) {
      final widths = <double>[
        for (var i = 0; i < o.cols.length; i++)
          o.numCols.contains(i)
              ? 130
              : (o.cols[i] == 'Date' ? 100 : (o.cols.length <= 3 ? 320 : 170)),
      ];
      final base = widths.fold(0.0, (s, w) => s + w);
      final avail = c.maxWidth - 2;
      if (base < avail) {
        final extra = avail - base;
        // Give the extra width to text columns.
        final textCols = [for (var i = 0; i < widths.length; i++) if (!o.numCols.contains(i)) i];
        final share = textCols.isEmpty ? extra / widths.length : extra / textCols.length;
        for (var i = 0; i < widths.length; i++) {
          if (textCols.isEmpty || textCols.contains(i)) widths[i] += share;
        }
      }
      final total = widths.fold(0.0, (s, w) => s + w);

      Widget cell(String text, int i, {bool header = false, bool bold = false}) => Container(
        width: widths[i],
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        alignment: o.numCols.contains(i) ? Alignment.centerRight : Alignment.centerLeft,
        child: Text(
          text,
          maxLines: header ? 2 : 3,
          overflow: TextOverflow.ellipsis,
          textAlign: o.numCols.contains(i) ? TextAlign.right : TextAlign.left,
          style: TextStyle(
            fontSize: header ? 11 : 12.5,
            fontWeight: header || bold ? FontWeight.w700 : FontWeight.w500,
            color: header ? kSub : kText,
            letterSpacing: header ? 0.2 : 0,
          ),
        ),
      );

      return Container(
        color: Colors.white,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: total,
            child: Column(children: [
              Container(
                color: kHeaderBg,
                child: Row(children: [
                  for (var i = 0; i < o.cols.length; i++) cell(o.cols[i].toUpperCase(), i, header: true),
                ]),
              ),
              const Divider(height: 1, color: kBorder),
              Expanded(
                child: ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (_, r) {
                    final row = rows[r];
                    final bold = _rowSearch.isEmpty && o.boldRows.contains(r);
                    return Container(
                      decoration: BoxDecoration(
                        color: bold ? const Color(0xFFF1F5FF) : (r.isOdd ? const Color(0xFFFAFBFD) : Colors.white),
                        border: const Border(bottom: BorderSide(color: Color(0xFFF0F2F5))),
                      ),
                      child: Row(children: [
                        for (var i = 0; i < o.cols.length; i++) cell(i < row.length ? row[i] : '', i, bold: bold),
                      ]),
                    );
                  },
                ),
              ),
              Container(
                width: total,
                color: kHeaderBg,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Text('${rows.length} row${rows.length == 1 ? '' : 's'}',
                    style: const TextStyle(fontSize: 11.5, color: kSub, fontWeight: FontWeight.w600)),
              ),
            ]),
          ),
        ),
      );
    });
  }
}

// ── Search + pick dialog (Party / Item) ────────────────────────────────────
class _SearchPickDialog extends StatefulWidget {
  final String title;
  final List<String> options;

  const _SearchPickDialog({required this.title, required this.options});

  @override
  State<_SearchPickDialog> createState() => _SearchPickDialogState();
}

class _SearchPickDialogState extends State<_SearchPickDialog> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toLowerCase();
    final list = q.isEmpty ? widget.options : widget.options.where((o) => o.toLowerCase().contains(q)).toList();
    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440, maxHeight: 560),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 8, 6),
            child: Row(children: [
              Expanded(
                child: Text(widget.title,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Color(0xFF1F2937))),
              ),
              IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded)),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: TextField(
              autofocus: true,
              onChanged: (v) => setState(() => _q = v),
              style: const TextStyle(color: Color(0xFF1F2937)),
              decoration: InputDecoration(
                hintText: 'Search',
                prefixIcon: const Icon(Icons.search_rounded),
                isDense: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Flexible(
            child: list.isEmpty
                ? const Padding(padding: EdgeInsets.all(24), child: Text('Nothing found'))
                : ListView.builder(
              shrinkWrap: true,
              itemCount: list.length,
              itemBuilder: (_, i) => ListTile(
                dense: true,
                title: Text(list[i], style: const TextStyle(color: Color(0xFF1F2937), fontWeight: FontWeight.w600)),
                onTap: () => Navigator.pop(context, list[i]),
              ),
            ),
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
  }
}