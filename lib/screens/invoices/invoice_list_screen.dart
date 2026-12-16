// lib/screens/invoices/invoice_list_screen.dart
//
// "Sale Invoices" screen — styled to match the Vyapar desktop layout:
// search + Add Sale bar, filter chips (status / date / firm / user),
// a Total Sales Amount summary card, and a full Transactions table.
//
// There's no separate Payment-In step: an invoice is only ever saved once
// its amount has been received (see AddInvoiceScreen), so every invoice is
// "Paid" the moment it's created and the Total Sales card's "Received"
// figure is simply the sum of invoice amounts.

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'invoice_view_screen.dart';
import 'package:cda_inventory/services/invoice_service.dart';
import 'package:cda_inventory/services/invoice_pdf_service.dart';
import 'package:cda_inventory/models/invoice.dart';
import 'package:cda_inventory/screens/invoices/add_invoice_screen.dart';
import 'package:cda_inventory/utils/status_helpers.dart';
import 'package:cda_inventory/widgets/common/sales_filters.dart';
import 'package:cda_inventory/services/sale_invoices_report_service.dart';
import 'package:cda_inventory/services/excel_export_service.dart';
import 'package:cda_inventory/services/pdf_export_service.dart';
import 'package:cda_inventory/services/invoice_challan_pdf_service.dart';
import 'package:cda_inventory/services/new_product_sale_service.dart';
import 'package:cda_inventory/services/invoice_vyapar_pdf_service.dart';
import 'invoice_row_actions.dart';
import 'credit_note_from_invoice_screen.dart';
import 'invoice_pdf_preview_screen.dart';
import 'package:cda_inventory/services/pdf_doc_theme.dart';

class InvoiceListScreen extends StatefulWidget {
  const InvoiceListScreen({super.key});

  @override
  State<InvoiceListScreen> createState() => _InvoiceListScreenState();
}

/// Sort options for the Transactions list (Sort / Analyze button).
enum _SortBy { dateNew, dateOld, amountHigh, amountLow, balanceHigh, invoiceNo, party }

extension _SortByLabel on _SortBy {
  String get label {
    switch (this) {
      case _SortBy.dateNew:
        return 'Date: Newest first';
      case _SortBy.dateOld:
        return 'Date: Oldest first';
      case _SortBy.amountHigh:
        return 'Amount: High to Low';
      case _SortBy.amountLow:
        return 'Amount: Low to High';
      case _SortBy.balanceHigh:
        return 'Balance due: High to Low';
      case _SortBy.invoiceNo:
        return 'Invoice No';
      case _SortBy.party:
        return 'Party Name A-Z';
    }
  }
}

class _InvoiceListScreenState extends State<InvoiceListScreen> {
  final InvoiceService _invoiceService = InvoiceService();

  List<Invoice> _allInvoices      = [];
  List<Invoice> _filteredInvoices = [];

  bool _isLoading      = true;
  String _errorMessage = '';

  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  bool _showSearchBar = false;
  _SortBy _sortBy = _SortBy.dateNew;
  bool _exporting = false;

  // ── Filters (mirrors the "All Sale Invoices / Pick a date / All Firms /
  //    All Users" filter row in the reference design) ─────────────────────
  static const List<String> _statusFilterOptions = ['All', 'Paid', 'Pending', 'Overdue'];
  String _statusFilter = kFilterAll;
  String _periodFilter = SalesPeriod.all;
  String _branchFilter = kFilterAll;
  String _userFilter   = kFilterAll;
  DateTimeRange? _dateRangeFilter;

  List<FilterOption> _branchOptions = SalesFilterData.branchOptions(const []);
  List<FilterOption> _userOptions   = [];

  bool get _isFilterActive =>
      _statusFilter != kFilterAll ||
          _periodFilter != SalesPeriod.all ||
          _branchFilter != kFilterAll ||
          _userFilter != kFilterAll ||
          _dateRangeFilter != null;

  // ── Design tokens ──────────────────────────────────────────────────────
  static const Color kBg       = Color(0xFFF4F6F9);
  static const Color kNavy     = Color(0xFF0A1628);
  static const Color kRed      = Color(0xFFE94D5F);
  static const Color kBlue     = Color(0xFF2F6FE4);
  static const Color kGreen    = Color(0xFF00B894);
  static const Color kBorder   = Color(0xFFE7EAF0);
  static const Color kTextDark = Color(0xFF1F2937);
  static const Color kTextSub  = Color(0xFF6B7280);
  static const Color kTextMute = Color(0xFF9CA3AF);
  static const Color kRowAlt   = Color(0xFFF7F9FC);
  static const Color kRowSel   = Color(0xFFE7F0FE);

  static final NumberFormat _money2 =
  NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);
  static final NumberFormat _money0 =
  NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_applySortAndFilter);
    _loadInvoices();
  }

  @override
  void dispose() {
    _searchController.removeListener(_applySortAndFilter);
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  Future<void> _loadInvoices({bool forceRefresh = false}) async {
    setState(() {
      _isLoading    = true;
      _errorMessage = '';
    });
    try {
      final invoices = await _invoiceService.fetchInvoices(forceRefresh: forceRefresh);
      if (!mounted) return;
      setState(() {
        _allInvoices = invoices;
        _branchOptions =
            SalesFilterData.branchOptions(invoices.map((i) => i.branch));
        // "All Users" lists the PARTY (customer) names, not app users.
        _userOptions = SalesFilterData.partyOptions(invoices.map(_partyName));
        _isLoading = false;
      });
      _applySortAndFilter();
    } catch (e) {
      setState(() {
        _isLoading    = false;
        _errorMessage = e.toString();
      });
    }
  }

  void _applySortAndFilter() {
    final query = _searchController.text.trim().toLowerCase();
    final filtered = _allInvoices.where((inv) {
      final partyName = _partyName(inv).toLowerCase();
      final phone = (inv.customer?.phone ?? '').toLowerCase();
      final amountStr = inv.displayAmount.toStringAsFixed(2);
      final matchesQuery = query.isEmpty ||
          inv.invoiceNo.toLowerCase().contains(query) ||
          partyName.contains(query) ||
          phone.contains(query) ||
          amountStr.contains(query) ||
          _paymentType(inv).toLowerCase().contains(query) ||
          inv.effectiveStatus.toLowerCase().contains(query) ||
          inv.lineItems.any((li) =>
          li.description.toLowerCase().contains(query) ||
              li.serialNumbers.any((sn) => sn.toLowerCase().contains(query)));
      final matchesStatus =
          _statusFilter == kFilterAll || inv.effectiveStatus == _statusFilter;
      final matchesBranch = SalesFilterData.branchMatches(_branchFilter, inv.branch);
      final matchesUser = SalesFilterData.userMatches(_userFilter, _partyName(inv));
      final matchesDate = SalesPeriod.inRange(inv.purchaseDateTime, _dateRangeFilter);

      return matchesQuery && matchesStatus && matchesBranch && matchesUser && matchesDate;
    }).toList()
      ..sort(_compare);

    setState(() => _filteredInvoices = filtered);
  }

  int _compare(Invoice a, Invoice b) {
    final da = a.purchaseDateTime ?? DateTime(2000);
    final db = b.purchaseDateTime ?? DateTime(2000);
    switch (_sortBy) {
      case _SortBy.dateNew:
        return db.compareTo(da);
      case _SortBy.dateOld:
        return da.compareTo(db);
      case _SortBy.amountHigh:
        return b.displayAmount.compareTo(a.displayAmount);
      case _SortBy.amountLow:
        return a.displayAmount.compareTo(b.displayAmount);
      case _SortBy.balanceHigh:
        return b.balanceDue.compareTo(a.balanceDue);
      case _SortBy.invoiceNo:
        final na = int.tryParse(a.invoiceNo.trim());
        final nb = int.tryParse(b.invoiceNo.trim());
        if (na != null && nb != null) return na.compareTo(nb);
        return a.invoiceNo.compareTo(b.invoiceNo);
      case _SortBy.party:
        return _partyName(a).toLowerCase().compareTo(_partyName(b).toLowerCase());
    }
  }

  void _clearFilters() {
    setState(() {
      _statusFilter    = kFilterAll;
      _periodFilter    = SalesPeriod.all;
      _branchFilter    = kFilterAll;
      _userFilter      = kFilterAll;
      _dateRangeFilter = null;
    });
    _applySortAndFilter();
  }

  // ── Derived display helpers ─────────────────────────────────────────────
  String _partyName(Invoice inv) {
    final custName = inv.customer?.name ?? '';
    return custName.isNotEmpty ? custName : inv.vendorName;
  }

  String _paymentType(Invoice inv) => SaleInvoicesReportService.paymentOf(inv);

  /// One line describing search / filters / sort (printed in the reports).
  String get _filterText {
    final parts = <String>[
      'Status: $_statusFilter',
      if (_dateRangeFilter != null)
        'Dates: ${DateFormat('dd-MM-yyyy').format(_dateRangeFilter!.start)} to '
            '${DateFormat('dd-MM-yyyy').format(_dateRangeFilter!.end)}'
      else
        'Period: $_periodFilter',
      'Firm: $_branchFilter',
      'Party: $_userFilter',
      if (_searchController.text.trim().isNotEmpty)
        'Search: "${_searchController.text.trim()}"',
      'Sort: ${_sortBy.label}',
    ];
    return parts.join('  |  ');
  }

  // Cancelled invoices are listed but not counted (same as Vyapar).
  Iterable<Invoice> get _countedInvoices => _filteredInvoices.where((i) => i.status != 'Cancelled');
  double get _totalSalesAmount =>
      _countedInvoices.fold(0.0, (sum, inv) => sum + inv.displayAmount);
  double get _totalReceived =>
      _countedInvoices.fold(0.0, (sum, inv) => sum + inv.amountPaid);
  double get _totalBalance =>
      _countedInvoices.fold(0.0, (sum, inv) => sum + inv.balanceDue);

  // ── Delete (single, with undo) ──────────────────────────────────────────
  void _showDeleteConfirmDialog(Invoice invoice) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Row(
          children: [
            Icon(Icons.delete_outline_rounded, color: kRed),
            SizedBox(width: 8),
            Text('Delete Invoice',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          ],
        ),
        content: Text(
          'Delete invoice ${invoice.invoiceNo}? This action cannot be undone.',
          style: TextStyle(color: Colors.grey.shade600, fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Cancel', style: TextStyle(color: Colors.grey.shade600)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: kRed,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: () async {
              Navigator.pop(ctx);
              await _deleteInvoice(invoice);
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }

  Future<void> _deleteInvoice(Invoice invoice) async {
    try {
      await _invoiceService.deleteInvoice(invoice.id!);
      setState(() => _allInvoices.removeWhere((i) => i.id == invoice.id));
      _applySortAndFilter();
      if (mounted) _showUndoSnack(invoice);
    } catch (e) {
      if (mounted) _showSnack('Failed to delete: ${e.toString()}', isError: true);
    }
  }

  void _showUndoSnack(Invoice invoice) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Invoice ${invoice.invoiceNo} deleted'),
        backgroundColor: kNavy,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        margin: const EdgeInsets.all(12),
        duration: const Duration(seconds: 4),
        action: SnackBarAction(
          label: 'UNDO',
          textColor: kBlue,
          onPressed: () async {
            try {
              await _invoiceService.createInvoice(invoice.copyWith(clearId: true));
              _loadInvoices();
            } catch (_) {
              _showSnack('Could not restore invoice', isError: true);
            }
          },
        ),
      ),
    );
  }

  // ── Per-row print / share ───────────────────────────────────────────────
  Future<void> _printInvoice(Invoice inv) async {
    try {
      final bytes = await InvoicePdfService.generate(inv);
      await Printing.sharePdf(bytes: bytes, filename: 'invoice_${inv.invoiceNo}.pdf');
    } catch (e) {
      _showSnack('Could not generate PDF: $e', isError: true);
    }
  }

  Future<void> _shareInvoice(Invoice inv) async {
    try {
      final bytes = await InvoicePdfService.generate(inv);
      await Share.shareXFiles(
        [XFile.fromData(bytes, name: 'invoice_${inv.invoiceNo}.pdf', mimeType: 'application/pdf')],
        subject: 'Invoice ${inv.invoiceNo}',
      );
    } catch (e) {
      _showSnack('Could not share invoice: $e', isError: true);
    }
  }

  // ── Export (bulk) — real Excel + themed PDF of the list on screen ─────
  Future<void> _exportExcel() async {
    if (_filteredInvoices.isEmpty) {
      _showSnack('Nothing to export', isError: true);
      return;
    }
    setState(() => _exporting = true);
    try {
      final bytes = SaleInvoicesReportService.toExcel(_filteredInvoices,
          filters: _filterText);
      await ExcelExportService.download(
          bytes, SaleInvoicesReportService.fileName('xlsx'));
      _showSnack('Excel exported (${_filteredInvoices.length} invoices)');
    } catch (e) {
      _showSnack('Excel export failed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  /// [print] = open the print dialog; otherwise download the PDF.
  Future<void> _exportPdf({bool print = false}) async {
    if (_filteredInvoices.isEmpty) {
      _showSnack('Nothing to export', isError: true);
      return;
    }
    setState(() => _exporting = true);
    try {
      final bytes = await SaleInvoicesReportService.toPdf(_filteredInvoices,
          filters: _filterText);
      if (print) {
        await Printing.layoutPdf(
          name: SaleInvoicesReportService.fileName('pdf'),
          onLayout: (_) async => bytes,
        );
      } else {
        await PdfExportService.download(
            bytes, SaleInvoicesReportService.fileName('pdf'));
        _showSnack('PDF exported (${_filteredInvoices.length} invoices)');
      }
    } catch (e) {
      _showSnack('PDF export failed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  // ── Sort / Analyze sheet ────────────────────────────────────────────────
  Future<void> _openAnalyze() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => _AnalyzeSheet(
        invoices: _filteredInvoices,
        sortBy: _sortBy,
        partyName: _partyName,
        paymentType: _paymentType,
        money: _money2,
        onSort: (v) {
          setState(() => _sortBy = v);
          _applySortAndFilter();
        },
      ),
    );
  }

  void _showSnack(String msg, {bool isError = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(children: [
          Icon(isError ? Icons.error_outline : Icons.check_circle_outline, color: Colors.white, size: 18),
          const SizedBox(width: 8),
          Expanded(child: Text(msg)),
        ]),
        backgroundColor: isError ? kRed : kGreen,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        margin: const EdgeInsets.all(12),
      ),
    );
  }

  // ── Vyapar-style ⋮ menu ─────────────────────────────────────────────────
  Future<void> _onMenu(String action, Invoice inv) async {
    switch (action) {
      case InvoiceMenu.viewEdit:
        _navigateToEditInvoice(inv);
        break;
      case InvoiceMenu.eInvoice:
        await showEInvoiceInfo(context, inv);
        break;
      case InvoiceMenu.toReturn:
        await Navigator.push(
            context,
            MaterialPageRoute(
                settings: const RouteSettings(name: 'Credit Note'),
                builder: (_) => CreditNoteFromInvoiceScreen(invoice: inv)));
        break;
      case InvoiceMenu.challan:
        await InvoicePdfPreviewScreen.open(
          context,
          title: 'Delivery Challan',
          fileBase: 'Delivery_Challan_${inv.invoiceNo}',
          shareText: 'Delivery Challan ${inv.invoiceNo}',
          buildPdf: (th) => InvoiceChallanPdfService.generate(inv, theme: th),
        );
        break;
      case InvoiceMenu.payments:
        await showPaymentHistoryDialog(context, inv);
        break;
      case InvoiceMenu.cancel:
        await _cancelInvoice(inv);
        break;
      case InvoiceMenu.delete:
        _showDeleteConfirmDialog(inv);
        break;
      case InvoiceMenu.duplicate:
        final result = await Navigator.push(
            context,
            MaterialPageRoute(
                settings: const RouteSettings(name: 'Add Invoice'),
                builder: (_) => AddInvoiceScreen(duplicateFrom: inv)));
        if (result == true) _loadInvoices();
        break;
      case InvoiceMenu.openPdf:
        try {
          final bytes = await InvoiceVyaparPdfService.generate(inv, theme: await PdfDocTheme.loadSaved());
          await Printing.sharePdf(bytes: bytes, filename: 'Invoice_${inv.invoiceNo}.pdf');
        } catch (e) {
          _showSnack('Could not open PDF: $e', isError: true);
        }
        break;
      case InvoiceMenu.preview:
        await InvoicePdfPreviewScreen.open(
          context,
          title: 'Tax Invoice',
          fileBase: 'Invoice_${inv.invoiceNo}',
          shareText: 'Invoice ${inv.invoiceNo}',
          buildPdf: (th) => InvoiceVyaparPdfService.generate(inv, theme: th),
        );
        break;
      case InvoiceMenu.print:
        try {
          final bytes = await InvoiceVyaparPdfService.generate(inv, theme: await PdfDocTheme.loadSaved());
          await Printing.layoutPdf(name: 'Invoice_${inv.invoiceNo}.pdf', onLayout: (_) async => bytes);
        } catch (e) {
          _showSnack('Could not print: $e', isError: true);
        }
        break;
      case InvoiceMenu.history:
        await showInvoiceHistoryDialog(context, inv);
        break;
    }
  }

  /// Cancel = keep the invoice for records, mark it Cancelled, put the sold
  /// New Products stock back. Not counted in totals any more.
  Future<void> _cancelInvoice(Invoice inv) async {
    if (inv.status == 'Cancelled') {
      _showSnack('Invoice ${inv.invoiceNo} is already cancelled');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel Invoice', style: TextStyle(fontWeight: FontWeight.w700)),
        content: Text(
          'Cancel invoice ${inv.invoiceNo}?\n\nIt stays in the list as "Cancelled", is not counted in totals, '
              'and its New Products stock goes back.',
          style: TextStyle(color: Colors.grey.shade700),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: kRed, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Cancel Invoice'),
          ),
        ],
      ),
    );
    if (ok != true || inv.id == null) return;
    try {
      await _invoiceService.updateStatus(inv.id!, 'Cancelled');
      try {
        await NewProductSaleService.deleteSalesForInvoice(inv.id!);
      } catch (_) {}
      _showSnack('Invoice ${inv.invoiceNo} cancelled');
      _loadInvoices(forceRefresh: true);
    } catch (e) {
      _showSnack('Could not cancel: $e', isError: true);
    }
  }

  void _navigateToAddInvoice() async {
    final result = await Navigator.push(context,
        MaterialPageRoute(settings: const RouteSettings(name: 'Add Invoice'), builder: (_) => const AddInvoiceScreen()));
    if (result == true) _loadInvoices();
  }

  void _navigateToEditInvoice(Invoice invoice) async {
    final result = await Navigator.push(
        context,
        MaterialPageRoute(
            settings: const RouteSettings(name: 'Add Invoice'),
            builder: (_) => AddInvoiceScreen(invoiceToEdit: invoice)));
    if (result == true) _loadInvoices();
  }

  void _navigateToViewInvoice(Invoice invoice) async {
    final result = await Navigator.push(
        context,
        MaterialPageRoute(
            settings: const RouteSettings(name: 'Invoice View'),
            builder: (_) => InvoiceViewScreen(invoice: invoice)));
    if (result == true) _loadInvoices();
  }

  // ═══════════════════════════════════════════════════════════════════════
  // BUILD
  // ═══════════════════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: kTextDark,
        elevation: 0.5,
        titleSpacing: 4,
        title: const Text('Sale Invoices',
            style: TextStyle(color: kTextDark, fontWeight: FontWeight.w700, fontSize: 17)),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () => _loadInvoices(forceRefresh: true),
          ),
        ],
      ),
      body: RefreshIndicator(
        color: kRed,
        onRefresh: () => _loadInvoices(forceRefresh: true),
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildTopBar(),
              const SizedBox(height: 14),
              _buildFilterRow(),
              const SizedBox(height: 14),
              _buildTotalSalesCard(),
              const SizedBox(height: 16),
              _buildTransactionsHeader(),
              const SizedBox(height: 10),
              _buildTransactionsBody(),
            ],
          ),
        ),
      ),
    );
  }

  // ── Top bar: search bar on top, Payment-In + Add Sale below ─────────────
  Widget _buildTopBar() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ElevatedButton.icon(
          onPressed: _navigateToAddInvoice,
          style: ElevatedButton.styleFrom(
            backgroundColor: kRed,
            foregroundColor: Colors.white,
            elevation: 0,
            padding: const EdgeInsets.symmetric(vertical: 12),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          icon: const Icon(Icons.add_rounded, size: 18),
          label: const Text('Add Sale', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
        ),
      ],
    );
  }

  // ── Filter chip row ──────────────────────────────────────────────────────
  Widget _buildFilterRow() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: [
        SalesFilterChip(
          icon: Icons.receipt_long_rounded,
          label: _statusFilter == kFilterAll ? 'All Sale Invoices' : _statusFilter,
          active: _statusFilter != kFilterAll,
          onTap: _showStatusMenu,
        ),
        const SizedBox(width: 8),
        SalesFilterChip(
          icon: Icons.calendar_month_rounded,
          label: _periodFilter,
          active: _periodFilter != SalesPeriod.all,
          onTap: _showPeriodMenu,
        ),
        const SizedBox(width: 8),
        SalesFilterChip(
          icon: Icons.calendar_today_rounded,
          label: _dateRangeFilter == null
              ? 'Pick a date'
              : SalesPeriod.rangeLabel(_dateRangeFilter!),
          active: _dateRangeFilter != null,
          onTap: _pickDateRange,
        ),
        const SizedBox(width: 8),
        SalesFilterChip(
          icon: Icons.apartment_rounded,
          label: SalesFilterData.labelFor(_branchOptions, _branchFilter, 'All Firms'),
          active: _branchFilter != kFilterAll,
          onTap: () async {
            final v = await showSalesOptionSheet(
              context,
              title: 'Firm / Branch',
              allLabel: 'All Firms',
              options: _branchOptions,
              current: _branchFilter,
            );
            if (v == null) return;
            setState(() => _branchFilter = v);
            _applySortAndFilter();
          },
        ),
        const SizedBox(width: 8),
        SalesFilterChip(
          icon: Icons.person_outline_rounded,
          label: SalesFilterData.labelFor(_userOptions, _userFilter, 'All Users'),
          active: _userFilter != kFilterAll,
          onTap: () async {
            final v = await showSalesOptionSheet(
              context,
              title: 'Party',
              allLabel: 'All Users',
              options: _userOptions,
              current: _userFilter,
              emptyText: 'No parties yet',
            );
            if (v == null) return;
            setState(() => _userFilter = v);
            _applySortAndFilter();
          },
        ),
        if (_isFilterActive) ...[
          const SizedBox(width: 8),
          TextButton.icon(
            onPressed: _clearFilters,
            icon: const Icon(Icons.filter_alt_off_rounded, size: 16, color: kRed),
            label: const Text('Clear', style: TextStyle(color: kRed, fontWeight: FontWeight.w600, fontSize: 12)),
          ),
        ],
      ]),
    );
  }

  Future<void> _showStatusMenu() async {
    final v = await showSalesOptionSheet(
      context,
      title: 'Invoice status',
      allLabel: 'All Sale Invoices',
      options: _statusFilterOptions
          .where((o) => o != 'All')
          .map((o) => FilterOption(o, o))
          .toList(),
      current: _statusFilter,
    );
    if (v == null) return;
    setState(() => _statusFilter = v);
    _applySortAndFilter();
  }

  // Today / This Week / This Month / This Quarter / This Year / Custom
  Future<void> _showPeriodMenu() async {
    final v = await showSalesOptionSheet(
      context,
      title: 'Select period',
      options: SalesPeriod.options.map((o) => FilterOption(o, o)).toList(),
      current: _periodFilter,
    );
    if (v == null) return;
    if (v == SalesPeriod.custom) {
      await _pickDateRange();
      return;
    }
    setState(() {
      _periodFilter = v;
      _dateRangeFilter = SalesPeriod.rangeFor(v); // null for "All Time"
    });
    _applySortAndFilter();
  }

  Future<void> _pickDateRange() async {
    final picked = await showSalesDateRangePicker(
      context,
      initial: _dateRangeFilter,
    );
    if (picked == null) return;
    setState(() {
      _dateRangeFilter = picked;
      _periodFilter = SalesPeriod.custom;
    });
    _applySortAndFilter();
  }

  // ── Total Sales Amount card ─────────────────────────────────────────────
  Widget _buildTotalSalesCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: kBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Total Sales Amount',
              style: TextStyle(color: kTextSub, fontSize: 12.5, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(
            _isLoading ? '—' : _money2.format(_totalSalesAmount),
            style: const TextStyle(color: kTextDark, fontSize: 24, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('Received: ${_isLoading ? '—' : _money2.format(_totalReceived)}',
                  style: const TextStyle(color: kTextMute, fontSize: 12.5)),
              const Text('|', style: TextStyle(color: kTextMute)),
              Text('Balance: ${_isLoading ? '—' : _money2.format(_totalBalance)}',
                  style: const TextStyle(color: kTextMute, fontSize: 12.5)),
            ],
          ),
        ],
      ),
    );
  }

  // ── Transactions header (title + action icons) ─────────────────────────
  Widget _buildTransactionsHeader() {
    return Row(
      children: [
        const Text('Transactions',
            style: TextStyle(color: kTextDark, fontSize: 15, fontWeight: FontWeight.w700)),
        const SizedBox(width: 8),
        Text('(${_filteredInvoices.length})',
            style: const TextStyle(color: kTextMute, fontSize: 13)),
        const SizedBox(width: 12),
        // Inline search box (opens from the search icon)
        Expanded(
          child: _showSearchBar
              ? Container(
            height: 40,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: kBlue.withValues(alpha: 0.5)),
            ),
            child: TextField(
              controller: _searchController,
              focusNode: _searchFocusNode,
              autofocus: true,
              cursorColor: kTextDark,
              style: const TextStyle(
                  fontSize: 13.5, color: kTextDark, fontWeight: FontWeight.w500),
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: Colors.white,
                hintText: 'Invoice no, party, phone, item, serial, mode…',
                hintStyle: const TextStyle(color: kTextMute, fontSize: 13),
                prefixIcon:
                const Icon(Icons.search_rounded, color: kTextMute, size: 19),
                suffixIcon: IconButton(
                  tooltip: 'Close search',
                  icon: const Icon(Icons.close_rounded, color: kTextMute, size: 18),
                  onPressed: () {
                    _searchController.clear();
                    setState(() => _showSearchBar = false);
                  },
                ),
                border: InputBorder.none,
                contentPadding:
                const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
              ),
            ),
          )
              : const SizedBox.shrink(),
        ),
        if (!_showSearchBar)
          IconButton(
            tooltip: 'Search',
            icon: const Icon(Icons.search_rounded, size: 20, color: kTextSub),
            onPressed: () {
              setState(() => _showSearchBar = true);
              WidgetsBinding.instance
                  .addPostFrameCallback((_) => _searchFocusNode.requestFocus());
            },
          ),
        IconButton(
          tooltip: 'Sort / Analyze',
          icon: Icon(Icons.bar_chart_rounded,
              size: 20, color: _sortBy == _SortBy.dateNew ? kTextSub : kBlue),
          onPressed: _openAnalyze,
        ),
        IconButton(
          tooltip: 'Export to Excel',
          icon: const Icon(Icons.grid_on_rounded, size: 20, color: kGreen),
          onPressed: _exporting ? null : _exportExcel,
        ),
        PopupMenuButton<bool>(
          tooltip: 'Print / Export PDF',
          enabled: !_exporting,
          color: Colors.white,
          icon: _exporting
              ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2, color: kTextSub))
              : const Icon(Icons.print_rounded, size: 20, color: kTextSub),
          onSelected: (print) => _exportPdf(print: print),
          itemBuilder: (_) => const [
            PopupMenuItem(
              value: true,
              child: Row(children: [
                Icon(Icons.print_rounded, size: 19, color: kTextDark),
                SizedBox(width: 10),
                Text('Print', style: TextStyle(color: kTextDark, fontSize: 14)),
              ]),
            ),
            PopupMenuItem(
              value: false,
              child: Row(children: [
                Icon(Icons.picture_as_pdf_rounded, size: 19, color: kRed),
                SizedBox(width: 10),
                Text('Export PDF', style: TextStyle(color: kTextDark, fontSize: 14)),
              ]),
            ),
          ],
        ),
      ],
    );
  }

  // ── Transactions body: loading / error / empty / table ─────────────────
  Widget _buildTransactionsBody() {
    if (_isLoading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 60),
        child: Center(child: CircularProgressIndicator(color: kRed)),
      );
    }
    if (_errorMessage.isNotEmpty) {
      return _buildError();
    }
    if (_filteredInvoices.isEmpty) {
      return _buildEmpty();
    }
    return _InvoiceTable(
      invoices: _filteredInvoices,
      partyName: _partyName,
      paymentType: _paymentType,
      money0: _money0,
      onView: _navigateToViewInvoice,
      onMenu: _onMenu,
      onPrint: _printInvoice,
      onShare: _shareInvoice,
    );
  }

  Widget _buildError() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline_rounded, size: 56, color: Colors.grey.shade300),
            const SizedBox(height: 12),
            Text('Could not load invoices', style: TextStyle(fontWeight: FontWeight.w700, color: Colors.grey.shade700)),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Text(_errorMessage, textAlign: TextAlign.center, style: TextStyle(color: Colors.grey.shade500, fontSize: 12)),
            ),
            const SizedBox(height: 16),
            ElevatedButton(onPressed: () => _loadInvoices(forceRefresh: true), child: const Text('Retry')),
          ],
        ),
      ),
    );
  }

  Widget _buildEmpty() {
    final hasActiveQuery = _searchController.text.isNotEmpty || _isFilterActive;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.receipt_long_rounded, size: 64, color: Colors.grey.shade300),
            const SizedBox(height: 14),
            Text(
              hasActiveQuery ? 'No invoices match your search/filters' : 'No sale invoices yet',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.grey.shade600),
            ),
            const SizedBox(height: 4),
            Text(
              hasActiveQuery ? 'Try a different search term or clear filters' : 'Tap + Add Sale to create your first invoice',
              style: TextStyle(color: Colors.grey.shade400, fontSize: 12.5),
            ),
            if (!hasActiveQuery) ...[
              const SizedBox(height: 18),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                    backgroundColor: kRed,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
                onPressed: _navigateToAddInvoice,
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add Sale', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ] else if (_isFilterActive) ...[
              const SizedBox(height: 10),
              TextButton(onPressed: _clearFilters, child: const Text('Clear filters')),
            ],
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// TRANSACTIONS TABLE
// ═══════════════════════════════════════════════════════════════════════════
class _InvoiceTable extends StatelessWidget {
  final List<Invoice> invoices;
  final String Function(Invoice) partyName;
  final String Function(Invoice) paymentType;
  final NumberFormat money0;
  final void Function(Invoice) onView;
  final void Function(String action, Invoice inv) onMenu;
  final void Function(Invoice) onPrint;
  final void Function(Invoice) onShare;

  const _InvoiceTable({
    required this.invoices,
    required this.partyName,
    required this.paymentType,
    required this.money0,
    required this.onView,
    required this.onMenu,
    required this.onPrint,
    required this.onShare,
  });

  static const double wDate    = 88;
  static const double wInvNo   = 150;
  static const double wParty   = 150;
  static const double wTxn     = 80;
  static const double wPayType = 130;
  static const double wAmount  = 100;
  static const double wBalance = 90;
  static const double wStatus  = 84;
  static const double wActions = 110;

  // Horizontal gap inserted between every column so adjacent values
  // (e.g. Balance's "₹0" and Status's "Paid") never sit flush against
  // each other. There are 8 gaps between the 9 columns.
  static const double _colGap = 16;
  static const int _gapCount = 8;

  // +28 accounts for the 14px horizontal padding on each side of the
  // header/data row Containers, which isn't otherwise included in the
  // fixed-width SizedBox wrapping the table (this was causing a
  // "RIGHT OVERFLOWED BY 28 PIXELS" render error).
  static const double _rowHorizontalPadding = 28;

  double get _totalWidth =>
      wDate + wInvNo + wParty + wTxn + wPayType + wAmount + wBalance + wStatus + wActions +
          (_colGap * _gapCount) + _rowHorizontalPadding;

  static const SizedBox _gap = SizedBox(width: _colGap);

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _InvoiceListScreenState.kBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: _totalWidth,
          child: Column(
            children: [
              _headerRow(),
              ...invoices.asMap().entries.map((e) => _dataRow(context, e.value, e.key)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _headerRow() {
    const style = TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: _InvoiceListScreenState.kTextSub);
    return Container(
      color: const Color(0xFFF4F6F9),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(children: [
        SizedBox(width: wDate, child: const Text('Date', style: style)),
        _gap,
        SizedBox(width: wInvNo, child: const Text('Invoice no', style: style)),
        _gap,
        SizedBox(width: wParty, child: const Text('Party Name', style: style)),
        _gap,
        SizedBox(width: wTxn, child: const Text('Transaction', style: style)),
        _gap,
        SizedBox(width: wPayType, child: const Text('Payment Type', style: style)),
        _gap,
        SizedBox(width: wAmount, child: const Text('Amount', style: style, textAlign: TextAlign.right)),
        _gap,
        SizedBox(width: wBalance, child: const Text('Balance', style: style, textAlign: TextAlign.right)),
        _gap,
        SizedBox(width: wStatus, child: const Text('Status', style: style)),
        _gap,
        SizedBox(width: wActions, child: const Text('Actions', style: style)),
      ]),
    );
  }

  Widget _dataRow(BuildContext context, Invoice inv, int index) {
    final cancelled = inv.status == 'Cancelled';
    final status = cancelled ? 'Cancelled' : inv.effectiveStatus;
    final color = cancelled ? Colors.grey : statusColor(status);
    return InkWell(
      onTap: () => onView(inv),
      child: Container(
        color: index.isOdd ? _InvoiceListScreenState.kRowAlt : Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(children: [
          SizedBox(
            width: wDate,
            child: Text(inv.purchaseDate, style: const TextStyle(fontSize: 12.5, color: _InvoiceListScreenState.kTextDark)),
          ),
          _gap,
          SizedBox(
            width: wInvNo,
            child: Text(
              inv.invoiceNo,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5, color: _InvoiceListScreenState.kTextDark),
            ),
          ),
          _gap,
          SizedBox(
            width: wParty,
            child: Text(
              partyName(inv).isEmpty ? '—' : partyName(inv),
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: _InvoiceListScreenState.kTextDark),
            ),
          ),
          _gap,
          const SizedBox(
            width: wTxn,
            child: Text('Sale', style: TextStyle(fontSize: 12.5, color: _InvoiceListScreenState.kTextSub)),
          ),
          _gap,
          SizedBox(
            width: wPayType,
            child: Text(
              paymentType(inv),
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5, color: _InvoiceListScreenState.kTextSub),
            ),
          ),
          _gap,
          SizedBox(
            width: wAmount,
            child: Text(money0.format(inv.displayAmount),
                textAlign: TextAlign.right,
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: _InvoiceListScreenState.kTextDark)),
          ),
          _gap,
          SizedBox(
            width: wBalance,
            child: Text(money0.format(inv.balanceDue),
                textAlign: TextAlign.right,
                style: const TextStyle(fontSize: 12.5, color: _InvoiceListScreenState.kTextSub)),
          ),
          _gap,
          SizedBox(
            width: wStatus,
            child: Text(status, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: color)),
          ),
          _gap,
          SizedBox(
            width: wActions,
            child: Row(children: [
              _rowIcon(Icons.print_rounded, () => onPrint(inv)),
              _rowIcon(Icons.ios_share_rounded, () => onShare(inv)),
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_vert_rounded, size: 18, color: _InvoiceListScreenState.kTextMute),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                color: Colors.white,
                tooltip: 'More',
                onSelected: (v) => onMenu(v, inv),
                itemBuilder: (_) => [
                  for (final it in InvoiceMenu.items)
                    PopupMenuItem<String>(
                      value: it.$1,
                      height: 38,
                      enabled: !(it.$1 == InvoiceMenu.cancel && cancelled),
                      child: Row(children: [
                        Icon(it.$3,
                            size: 18,
                            color: it.$1 == InvoiceMenu.delete || it.$1 == InvoiceMenu.cancel
                                ? _InvoiceListScreenState.kRed
                                : const Color(0xFF111827)),
                        const SizedBox(width: 10),
                        Text(it.$2,
                            style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: it.$1 == InvoiceMenu.delete
                                    ? _InvoiceListScreenState.kRed
                                    : const Color(0xFF111827))),
                      ]),
                    ),
                ],
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _rowIcon(IconData icon, VoidCallback onTap) {
    return IconButton(
      icon: Icon(icon, size: 16, color: _InvoiceListScreenState.kTextSub),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
      onPressed: onTap,
    );
  }
}
// ═══════════════════════════════════════════════════════════════════════════
//  SORT / ANALYZE SHEET — sort the list + quick analysis of what is shown
// ═══════════════════════════════════════════════════════════════════════════

class _AnalyzeSheet extends StatefulWidget {
  const _AnalyzeSheet({
    required this.invoices,
    required this.sortBy,
    required this.partyName,
    required this.paymentType,
    required this.money,
    required this.onSort,
  });

  final List<Invoice> invoices;
  final _SortBy sortBy;
  final String Function(Invoice) partyName;
  final String Function(Invoice) paymentType;
  final NumberFormat money;
  final ValueChanged<_SortBy> onSort;

  @override
  State<_AnalyzeSheet> createState() => _AnalyzeSheetState();
}

class _AnalyzeSheetState extends State<_AnalyzeSheet> {
  static const Color _navy = Color(0xFF0A1628);
  static const Color _blue = Color(0xFF2F6FE4);
  static const Color _green = Color(0xFF00B894);
  static const Color _amber = Color(0xFFE08E00);
  static const Color _red = Color(0xFFE94D5F);

  late _SortBy _sort = widget.sortBy;

  Widget _title(String t) => Padding(
    padding: const EdgeInsets.only(top: 16, bottom: 8),
    child: Text(t,
        style: const TextStyle(
            color: _navy, fontSize: 14, fontWeight: FontWeight.w800)),
  );

  Widget _stat(String label, String value, Color c) => Expanded(
    child: Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: TextStyle(
                  fontSize: 11.5,
                  color: Colors.grey.shade700,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value,
                style: TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w800, color: c)),
          ),
        ],
      ),
    ),
  );

  /// Horizontal bar rows: label | bar | amount.
  Widget _bars(List<MapEntry<String, double>> rows, Color color) {
    if (rows.isEmpty) {
      return Text('No data', style: TextStyle(color: Colors.grey.shade600));
    }
    final max = rows.map((e) => e.value).fold<double>(0, (a, b) => b > a ? b : a);
    return Column(
      children: [
        for (final e in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                SizedBox(
                  width: 150,
                  child: Text(e.key,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12.5, color: Colors.black87)),
                ),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: max <= 0 ? 0 : e.value / max,
                      minHeight: 10,
                      color: color,
                      backgroundColor: color.withValues(alpha: 0.12),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 110,
                  child: Text(widget.money.format(e.value),
                      textAlign: TextAlign.right,
                      style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.black87)),
                ),
              ],
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    // Cancelled invoices are not counted (same as the Total Sales card).
    final list = widget.invoices.where((i) => i.status != 'Cancelled').toList();
    final cancelled = widget.invoices.length - list.length;
    double total = 0, recv = 0, bal = 0;
    var paid = 0, pending = 0, overdue = 0;
    final byMode = <String, double>{};
    final byParty = <String, double>{};
    for (final i in list) {
      total += i.displayAmount;
      recv += i.amountPaid;
      bal += i.balanceDue;
      switch (i.effectiveStatus) {
        case 'Paid':
          paid++;
          break;
        case 'Overdue':
          overdue++;
          break;
        default:
          pending++;
      }
      final m = widget.paymentType(i);
      byMode[m] = (byMode[m] ?? 0) + i.displayAmount;
      final p = widget.partyName(i);
      byParty[p] = (byParty[p] ?? 0) + i.displayAmount;
    }
    final modes = byMode.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final parties = (byParty.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
        .take(5)
        .toList();
    final avg = list.isEmpty ? 0.0 : total / list.length;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.8,
      maxChildSize: 0.95,
      minChildSize: 0.4,
      builder: (context, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 24),
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(2)),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Icon(Icons.bar_chart_rounded, color: _navy),
              const SizedBox(width: 8),
              const Text('Sort & Analyze',
                  style: TextStyle(
                      color: _navy, fontSize: 18, fontWeight: FontWeight.w800)),
              const Spacer(),
              IconButton(
                icon: const Icon(Icons.close_rounded, color: Colors.black54),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          Text(
              'Based on the ${widget.invoices.length} invoices shown (search and filters applied)'
                  '${cancelled > 0 ? ', $cancelled cancelled not counted' : ''}',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),

          _title('Sort by'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final s in _SortBy.values)
                ChoiceChip(
                  label: Text(s.label,
                      style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: _sort == s ? Colors.white : Colors.black87)),
                  selected: _sort == s,
                  selectedColor: _navy,
                  backgroundColor: Colors.grey.shade100,
                  showCheckmark: false,
                  onSelected: (_) {
                    setState(() => _sort = s);
                    widget.onSort(s);
                  },
                ),
            ],
          ),

          _title('Summary'),
          Row(children: [
            _stat('Invoices', '${list.length}', _navy),
            const SizedBox(width: 8),
            _stat('Total Sales', widget.money.format(total), _blue),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            _stat('Received', widget.money.format(recv), _green),
            const SizedBox(width: 8),
            _stat('Balance Due', widget.money.format(bal), _red),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            _stat('Average Invoice', widget.money.format(avg), _amber),
            const SizedBox(width: 8),
            _stat('Paid / Pending / Overdue', '$paid / $pending / $overdue', _navy),
          ]),

          _title('Sales by Payment Mode'),
          _bars(modes, _blue),

          _title('Top 5 Customers'),
          _bars(parties, _green),
        ],
      ),
    );
  }
}