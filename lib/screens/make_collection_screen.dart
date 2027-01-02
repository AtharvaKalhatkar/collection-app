import '../utils/payment_bank_options.dart';
import 'multi_bill_payment_screen.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/payment_mode.dart';
import '../models/pending_bill_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../utils/currency_formatter.dart';
import '../utils/theme.dart';
import '../utils/image_compress_helper.dart';
import 'add_pending_bill_screen.dart';
import '../widgets/payment_qr_dialog.dart';
import '../widgets/fullscreen_image_viewer.dart';
import '../widgets/payment_receipt_dialog.dart';
import '../widgets/split_payment_sheet.dart';
import '../widgets/clean_ui.dart';
import '../utils/qr_data.dart';
import '../utils/firm_details.dart';
import '../utils/marathi_search_helper.dart';
import '../services/location_tracking_service.dart';
import '../utils/shop_proximity_helper.dart';
import '../widgets/nearby_proximity_trigger.dart';
import '../widgets/pending_bill_photo_attach_sheet.dart';
import '../widgets/cash_counter_card.dart';
import '../widgets/cheque_photo_button.dart';
import '../widgets/payment_adjustment_controls.dart';

class MakeCollectionScreen extends StatefulWidget {
  final String? initialPendingBillId;
  final String? initialBusiness;
  final String? initialRouteId;

  const MakeCollectionScreen({
    super.key,
    this.initialPendingBillId,
    this.initialBusiness,
    this.initialRouteId,
  });

  @override
  State<MakeCollectionScreen> createState() => _MakeCollectionScreenState();
}

class _MakeCollectionScreenState extends State<MakeCollectionScreen> {
  static String? lastUsedRouteId;
  final _formKey = GlobalKey<FormState>();

  String _selectedBusiness = 'Purva Enterprises';
  String? _selectedRouteId;
  String? _selectedPendingBillId;

  // Collection Date (DEFAULTS TO TODAY)
  DateTime _collectionDate = DateTime.now();

  final _collectedAmountController = TextEditingController();
  final _discountController = TextEditingController();
  bool _excessAsAdvance = true;
  PaymentMode _selectedMode = PaymentMode.cash;

  // Optional quick payment details
  final _chequeNoController = TextEditingController();
  final _bankNameController = TextEditingController();
  final _refNoController = TextEditingController();

  String? _selectedBank;
  DateTime? _chequeDate;
  String? _chequePhotoBase64;
  bool _readingCheque = false;
  late final Map<int, TextEditingController> _cashCountCtrls;
  late final Map<int, TextEditingController> _cashReturnCtrls;
  bool _updatingCashFromCounter = false;

  void _selectPendingBill(String? id) {
    if (id != _selectedPendingBillId) {
      _chequePhotoBase64 = null;
      _chequeDate = null;
      _readingCheque = false;
      _chequeNoController.clear();
      _bankNameController.clear();
      _discountController.clear();
      _excessAsAdvance = true;
      _clearCashCounterCounts();
    }
    _selectedPendingBillId = id;
  }

  void _clearCashCounterCounts() {
    for (final controller in _cashCountCtrls.values) {
      controller.clear();
    }
    for (final controller in _cashReturnCtrls.values) {
      controller.clear();
    }
  }

  void _handleCollectedAmountChanged() {
    if (_updatingCashFromCounter) return;
    _clearCashCounterCounts();
  }

  Map<int, int> _cashCounts() => extractCashDenominationCounts(_cashCountCtrls);

  Map<int, int> _cashReturnCounts() =>
      extractCashDenominationCounts(_cashReturnCtrls);

  int get _cashCounterTotal =>
      netCashDenominationsTotal(_cashCounts(), _cashReturnCounts());

  void _updateAmountFromCashCounts() {
    final total = _cashCounterTotal;
    _updatingCashFromCounter = true;
    if (total > 0) {
      _collectedAmountController.text = total.toString();
    } else {
      _collectedAmountController.clear();
    }
    _updatingCashFromCounter = false;
    setState(() {});
  }

  List<String> _getBanksForSelection(String firm, PaymentMode mode) =>
      paymentBanksForFirm(firm, mode);

  void _syncDefaultBank() {
    final available = _getBanksForSelection(_selectedBusiness, _selectedMode);
    if (available.isNotEmpty) {
      if (_selectedBank == null || !available.contains(_selectedBank)) {
        _selectedBank = available.first;
      }
    } else {
      _selectedBank = null;
    }
  }

  Future<void> _loadLastUsedRoute() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedRoute =
          prefs.getString('last_collection_route_id') ??
          prefs.getString('last_pending_bill_route_id');
      if (mounted &&
          _selectedRouteId == null &&
          savedRoute != null &&
          savedRoute.isNotEmpty) {
        setState(() {
          _selectedRouteId = savedRoute;
          lastUsedRouteId = savedRoute;
        });
      }
    } catch (_) {}
  }

  Future<void> _persistRoute(String routeId) async {
    lastUsedRouteId = routeId;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('last_collection_route_id', routeId);
      await prefs.setString('last_pending_bill_route_id', routeId);
    } catch (_) {}
  }

  bool _isSaving = false;
  bool _didPrefillInitialBill = false;

  String _formatEditableAmount(double value) =>
      value % 1 == 0 ? value.toStringAsFixed(0) : value.toStringAsFixed(2);

  @override
  void initState() {
    super.initState();
    _cashCountCtrls = {
      for (final denomination in kCashDenominations)
        denomination: TextEditingController(),
    };
    _cashReturnCtrls = {
      for (final denomination in kCashDenominations)
        denomination: TextEditingController(),
    };
    _collectedAmountController.addListener(_handleCollectedAmountChanged);
    if (widget.initialBusiness != null) {
      _selectedBusiness = widget.initialBusiness!;
    }
    _selectedRouteId = widget.initialRouteId ?? lastUsedRouteId;
    _selectedPendingBillId = widget.initialPendingBillId;
    _syncDefaultBank();
    _loadLastUsedRoute();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        LocationTrackingService().ensureFreshPosition();
      }
    });
  }

  @override
  void dispose() {
    _collectedAmountController.removeListener(_handleCollectedAmountChanged);
    for (final controller in _cashCountCtrls.values) {
      controller.dispose();
    }
    for (final controller in _cashReturnCtrls.values) {
      controller.dispose();
    }
    _collectedAmountController.dispose();
    _discountController.dispose();
    _chequeNoController.dispose();
    _bankNameController.dispose();
    _refNoController.dispose();
    super.dispose();
  }

  Future<void> _pickCollectionDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _collectionDate,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      helpText: 'SELECT COLLECTION DATE',
    );
    if (picked != null) {
      setState(() => _collectionDate = picked);
    }
  }

  // Searchable Pending Bill Picker
  void _openSearchablePendingBillPicker(List<PendingBillModel> bills) {
    final provider = context.read<CollectionProvider>();
    final allBizBills = provider.pendingBills
        .where(
          (b) =>
              !b.isPaid &&
              b.balanceDue > 0.50 &&
              b.businessName == _selectedBusiness,
        )
        .toList();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        String query = '';
        bool showAllRoutes = bills.isEmpty && allBizBills.isNotEmpty;

        return StatefulBuilder(
          builder: (context, setModalState) {
            final livePos = LocationTrackingService().currentLivePosition;
            final otherRouteNearby = [
              for (final b in allBizBills)
                if (!bills.any((x) => x.id == b.id) &&
                    ShopProximityHelper.isWithinRadius(
                      ShopProximityHelper.distanceMeters(
                        shop: provider.getShopById(b.shopId),
                        currentPosition: livePos,
                      ),
                    ))
                  b,
            ];
            final currentList = showAllRoutes
                ? allBizBills
                : <PendingBillModel>[...otherRouteNearby, ...bills];
            final filteredRaw = currentList.where((b) {
              if (query.isEmpty) return true;
              final q = query.toLowerCase();
              return b.billNumber.toLowerCase().contains(q) ||
                  MarathiSearchHelper.matches(b.shopName, q) ||
                  provider
                      .formatOutletDisplay(b.shopName)
                      .toLowerCase()
                      .contains(q) ||
                  MarathiSearchHelper.matches(b.routeName, q);
            }).toList();
            final filtered = ShopProximityHelper.sortByProximity(
              filteredRaw,
              shopFor: (b) => provider.getShopById(b.shopId),
              currentPosition: livePos,
            );
            final pickerCrossFirm = ShopProximityHelper.computeCrossFirmFlags(
              allBills: provider.pendingBills,
              candidateShops: [
                for (final b in filtered)
                  if (provider.getShopById(b.shopId) != null)
                    provider.getShopById(b.shopId)!,
              ],
              allShops: provider.allShops,
              currentPosition: livePos,
            );

            return Padding(
              padding: EdgeInsets.only(
                top: 16,
                left: 16,
                right: 16,
                bottom: MediaQuery.of(context).viewInsets.bottom + 16,
              ),
              child: SizedBox(
                height: MediaQuery.of(context).size.height * 0.75,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Select Bill',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                    if (allBizBills.length > bills.length) ...[
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: Colors.grey.shade100,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.grey.shade300),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                onTap: () =>
                                    setModalState(() => showAllRoutes = false),
                                borderRadius: BorderRadius.circular(6),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: !showAllRoutes
                                        ? AppTheme.primary
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Center(
                                    child: Text(
                                      'Current Beat (${bills.length})',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: !showAllRoutes
                                            ? Colors.white
                                            : Colors.blueGrey.shade800,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: InkWell(
                                onTap: () =>
                                    setModalState(() => showAllRoutes = true),
                                borderRadius: BorderRadius.circular(6),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: showAllRoutes
                                        ? AppTheme.primary
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Center(
                                    child: Text(
                                      'All Beats (${allBizBills.length})',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: showAllRoutes
                                            ? Colors.white
                                            : Colors.blueGrey.shade800,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    TextField(
                      autofocus: bills.isNotEmpty,
                      decoration: InputDecoration(
                        hintText: 'Search bill, outlet...',
                        prefixIcon: const Icon(Icons.search, size: 20),
                        isDense: true,
                        filled: true,
                        fillColor: Colors.grey.shade100,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: Colors.grey.shade300),
                        ),
                      ),
                      onChanged: (val) {
                        setModalState(() => query = val);
                      },
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: filtered.isEmpty
                          ? Center(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Icons.receipt_long_outlined,
                                    size: 40,
                                    color: Colors.blueGrey.shade300,
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    query.isEmpty
                                        ? 'No pending bills found for this selection'
                                        : 'No bills match "$query"',
                                    style: TextStyle(
                                      color: Colors.blueGrey.shade600,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  ElevatedButton.icon(
                                    icon: const Icon(Icons.add, size: 16),
                                    label: const Text('Add New Bill'),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: AppTheme.primary,
                                    ),
                                    onPressed: () async {
                                      Navigator.pop(ctx);
                                      final added =
                                          await Navigator.push<
                                            PendingBillModel
                                          >(
                                            context,
                                            MaterialPageRoute(
                                              builder: (_) =>
                                                  AddPendingBillScreen(
                                                    initialRouteId:
                                                        _selectedRouteId,
                                                    initialBusiness:
                                                        _selectedBusiness,
                                                  ),
                                            ),
                                          );
                                      if (added != null && mounted) {
                                        setState(() {
                                          _selectedBusiness =
                                              added.businessName;
                                          _selectedRouteId = added.routeId;
                                          _selectPendingBill(added.id);
                                          _collectedAmountController.text =
                                              _formatEditableAmount(
                                                added.balanceDue,
                                              );
                                          _persistRoute(added.routeId);
                                        });
                                      }
                                    },
                                  ),
                                ],
                              ),
                            )
                          : ListView.separated(
                              itemCount: filtered.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 6),
                              itemBuilder: (context, idx) {
                                final b = filtered[idx];
                                final isSelected =
                                    b.id == _selectedPendingBillId;
                                final shop = provider.getShopById(b.shopId);
                                final distMeters =
                                    ShopProximityHelper.distanceMeters(
                                      shop: shop,
                                      currentPosition: livePos,
                                    );
                                final isNearby =
                                    ShopProximityHelper.isWithinRadius(
                                      distMeters,
                                    );
                                final otherDue = pickerCrossFirm.dueInOtherFirm(
                                  b.shopId,
                                  currentFirm: b.businessName,
                                );

                                return Container(
                                  decoration: BoxDecoration(
                                    color: isNearby
                                        ? ShopProximityHelper.nearbyFillColor
                                        : Colors.white,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: isNearby
                                          ? ShopProximityHelper
                                                .nearbyBorderColor
                                          : const Color(0xFFE2E8F0),
                                      width: isNearby ? 1.4 : 1.0,
                                    ),
                                  ),
                                  child: ListTile(
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 6,
                                    ),
                                    leading: Container(
                                      width: 42,
                                      height: 42,
                                      decoration: BoxDecoration(
                                        color: isSelected
                                            ? AppTheme.primary
                                            : const Color(
                                                0xFFD97706,
                                              ).withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Center(
                                        child: Icon(
                                          Icons.receipt_outlined,
                                          color: isSelected
                                              ? Colors.white
                                              : const Color(0xFFD97706),
                                          size: 22,
                                        ),
                                      ),
                                    ),
                                    title: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            provider.formatOutletDisplay(
                                              b.shopName,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 14,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Text(
                                          CurrencyFormatter.format(
                                            b.balanceDue,
                                          ),
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w800,
                                            fontSize: 14,
                                            color: AppTheme.balanceDueColor,
                                          ),
                                        ),
                                      ],
                                    ),
                                    subtitle: Padding(
                                      padding: const EdgeInsets.only(top: 3.0),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Expanded(
                                                child: Text(
                                                  'Bill #${b.billNumber}${showAllRoutes ? ' • ${b.routeName}' : ''}',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    color: Colors
                                                        .blueGrey
                                                        .shade700,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Text(
                                                CurrencyFormatter.format(
                                                  b.totalAmount,
                                                ),
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color:
                                                      Colors.blueGrey.shade500,
                                                ),
                                              ),
                                            ],
                                          ),
                                          if (isNearby || otherDue > 0.50) ...[
                                            const SizedBox(height: 5),
                                            Wrap(
                                              spacing: 6,
                                              runSpacing: 4,
                                              children: [
                                                if (isNearby)
                                                  NearbyStoreBadge(
                                                    distanceMeters: distMeters!,
                                                  ),
                                                if (otherDue > 0.50)
                                                  CrossFirmDueBadge(
                                                    otherFirmShortName:
                                                        pickerCrossFirm
                                                            .otherFirmShortLabel(
                                                              currentFirm: b
                                                                  .businessName,
                                                            ),
                                                    amount: otherDue,
                                                  ),
                                              ],
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                    trailing: isSelected
                                        ? const Icon(
                                            Icons.check_circle,
                                            color: AppTheme.primary,
                                          )
                                        : null,
                                    onTap: () {
                                      setState(() {
                                        _selectedRouteId = b.routeId;
                                        _selectPendingBill(b.id);
                                        _collectedAmountController.text =
                                            _formatEditableAmount(b.balanceDue);
                                        _persistRoute(b.routeId);
                                      });
                                      Navigator.pop(ctx);
                                    },
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _saveCollection() async {
    if (_readingCheque || _isSaving) return;
    if (!_formKey.currentState!.validate()) {
      return;
    }

    if (_selectedPendingBillId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select a pending bill to collect against'),
          backgroundColor: AppTheme.error,
        ),
      );
      return;
    }

    final provider = context.read<CollectionProvider>();
    final pendingBill = provider.getPendingBillById(_selectedPendingBillId!);
    if (pendingBill == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Selected bill could not be found'),
          backgroundColor: AppTheme.error,
        ),
      );
      return;
    }

    final amount =
        double.tryParse(_collectedAmountController.text.trim()) ?? 0.0;
    final typedDis = double.tryParse(_discountController.text.trim()) ?? 0.0;
    final adj = computePaymentAdjustments(
      billDue: pendingBill.balanceDue,
      enteredAmount: amount,
      typedDiscount: typedDis,
      excessAsAdvance: _excessAsAdvance,
    );
    if (amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter a valid collected amount'),
          backgroundColor: AppTheme.error,
        ),
      );
      return;
    }

    if (amount > pendingBill.balanceDue + 0.005 && !_excessAsAdvance) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Extra amount exceeds due (${CurrencyFormatter.format(pendingBill.balanceDue)}). Select Advance to carry extra to next bill.',
          ),
          backgroundColor: AppTheme.error,
        ),
      );
      return;
    }

    final cashCounts = _cashCounts();
    final cashReturnCounts = _cashReturnCounts();
    if (_selectedMode == PaymentMode.cash) {
      final err = validateCashCounterEntry(
        cashAmount: amount,
        received: cashCounts,
        returned: cashReturnCounts,
        requireNonEmpty: true,
      );
      if (err != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(err),
            backgroundColor: AppTheme.error,
          ),
        );
        return;
      }
    }

    setState(() => _isSaving = true);

    try {
      final typedChqBank = _bankNameController.text.trim();
      final fallbackBank =
          _selectedBank ??
          (_getBanksForSelection(_selectedBusiness, _selectedMode).isNotEmpty
              ? _getBanksForSelection(_selectedBusiness, _selectedMode).first
              : null);
      await provider.recordCollectionForPendingBill(
        pendingBill: pendingBill,
        collectedAmount: amount,
        paymentMode: _selectedMode,
        collectionDate: _collectionDate,
        discountAmount: adj.discount,
        advanceCredited: adj.advanceCredited,
        chequeNumber: _selectedMode == PaymentMode.cheque
            ? _chequeNoController.text.trim()
            : null,
        chequePhotoBase64: _selectedMode == PaymentMode.cheque
            ? _chequePhotoBase64
            : null,
        bankName: _selectedMode == PaymentMode.cheque
            ? (typedChqBank.isNotEmpty ? typedChqBank : fallbackBank)
            : (_selectedMode != PaymentMode.cash ? fallbackBank : null),
        referenceNumber:
            _selectedMode == PaymentMode.upi ||
                _selectedMode == PaymentMode.netBanking
            ? _refNoController.text.trim()
            : null,
        remarks: _selectedMode == PaymentMode.cheque && _chequeDate != null
            ? 'Cheque Date: ${DateFormat('dd MMM yyyy').format(_chequeDate!)}'
            : null,
        cashDenominations: _selectedMode == PaymentMode.cash
            ? Map.unmodifiable(cashCounts)
            : null,
        cashReturnedDenominations:
            _selectedMode == PaymentMode.cash && cashReturnCounts.isNotEmpty
            ? Map.unmodifiable(cashReturnCounts)
            : null,
      );

      if (mounted) {
        setState(() => _isSaving = false);
        if (_selectedRouteId != null) {
          _persistRoute(_selectedRouteId!);
        }

        final remainingAfter = adj.remainingDue;
        final shop = provider.getShopById(pendingBill.shopId);

        // 2-Factor Verification: Show Customer Confirmation Receipt
        await PaymentReceiptDialog.show(
          context,
          customerName: provider.formatOutletDisplay(pendingBill.shopName),
          customerMobile: shop?.mobileNumber ?? '',
          firmName: pendingBill.businessName,
          billNo: pendingBill.billNumber,
          billTotal: pendingBill.totalAmount,
          amountCollected: amount,
          discountAmount: adj.discount,
          advanceCredited: adj.advanceCredited,
          balanceRemaining: remainingAfter > 0 ? remainingAfter : 0.0,
          paymentMode: _selectedMode,
          salesmanName: provider.salesmanName,
          collectionDate: _collectionDate,
        );

        if (mounted) {
          Navigator.pop(context);
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error saving collection: $e'),
            backgroundColor: AppTheme.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final routes = provider.routes;

    if ((_selectedRouteId == null ||
            !routes.any((r) => r.id == _selectedRouteId)) &&
        routes.isNotEmpty) {
      if (lastUsedRouteId != null &&
          routes.any((r) => r.id == lastUsedRouteId)) {
        _selectedRouteId = lastUsedRouteId;
      } else {
        // Look for any route that actually has pending bills for the selected business
        final routeWithPending = routes.where((r) {
          return provider
              .getPendingBillsForRoute(r.id, businessName: _selectedBusiness)
              .isNotEmpty;
        }).firstOrNull;

        if (routeWithPending != null) {
          _selectedRouteId = routeWithPending.id;
        } else {
          _selectedRouteId = routes.first.id;
        }
      }
    }

    final pendingBills = provider.getPendingBillsForRoute(
      _selectedRouteId ?? '',
      businessName: _selectedBusiness,
    );

    final selectedBill = _selectedPendingBillId != null
        ? provider.getPendingBillById(_selectedPendingBillId!)
        : null;
    if (widget.initialPendingBillId != null &&
        !_didPrefillInitialBill &&
        selectedBill != null &&
        selectedBill.id == widget.initialPendingBillId) {
      _didPrefillInitialBill = true;
      if (_collectedAmountController.text.trim().isEmpty &&
          selectedBill.balanceDue > 0) {
        _collectedAmountController.text = _formatEditableAmount(
          selectedBill.balanceDue,
        );
      }
    }

    final isPurva = _selectedBusiness == 'Purva Enterprises';
    final firmPrimaryColor = isPurva
        ? AppTheme.purvaPrimary
        : AppTheme.manasPrimary;
    final auth = context.read<AuthProvider>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Collect'),
        actions: [
          TextButton.icon(
            key: const ValueKey('open_multi_bill_payment'),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => MultiBillPaymentScreen(
                  initialBusiness: _selectedBusiness,
                  initialBillId: _selectedPendingBillId,
                ),
              ),
            ),
            icon: const Icon(Icons.playlist_add_check),
            label: const Text('Multiple bills'),
          ),
        ],
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: ValueListenableBuilder<({double latitude, double longitude})?>(
        valueListenable: LocationTrackingService().livePositionNotifier,
        builder: (context, livePos, _) {
          final sortedPendingBills = ShopProximityHelper.sortByProximity(
            pendingBills,
            shopFor: (b) => provider.getShopById(b.shopId),
            currentPosition: livePos,
          );
          final allOpenBills = provider.pendingBills.where((b) {
            if (b.status.trim().toLowerCase() == 'cancelled') return false;
            if (provider.isBillAwaitingDelivery(b)) return false;
            return !b.isPaid && b.balanceDue > 0.50;
          }).toList();
          final nearbyBillsWithDist =
              <({PendingBillModel bill, double meters})>[];
          for (final b in allOpenBills) {
            final d = ShopProximityHelper.distanceMeters(
              shop: provider.getShopById(b.shopId),
              currentPosition: livePos,
            );
            if (ShopProximityHelper.isWithinRadius(d)) {
              nearbyBillsWithDist.add((bill: b, meters: d!));
            }
          }
          nearbyBillsWithDist.sort((a, b) {
            final aSame = a.bill.businessName == _selectedBusiness;
            final bSame = b.bill.businessName == _selectedBusiness;
            if (aSame != bSame) return aSame ? -1 : 1;
            return a.meters.compareTo(b.meters);
          });
          final nearbyBills = [
            for (final item in nearbyBillsWithDist) item.bill,
          ];
          final nearbyRouteIds = <String>{
            for (final item in nearbyBillsWithDist) item.bill.routeId,
            for (final r in routes)
              if (provider
                  .getShopsForRoute(r.id)
                  .any(
                    (s) => ShopProximityHelper.isWithinRadius(
                      ShopProximityHelper.distanceMeters(
                        shop: s,
                        currentPosition: livePos,
                      ),
                    ),
                  ))
                r.id,
          };
          final sortedRoutes = nearbyRouteIds.isEmpty
              ? routes
              : [
                  ...routes.where((r) => nearbyRouteIds.contains(r.id)),
                  ...routes.where((r) => !nearbyRouteIds.contains(r.id)),
                ];
          final selectedBillDist = selectedBill != null
              ? ShopProximityHelper.distanceMeters(
                  shop: provider.getShopById(selectedBill.shopId),
                  currentPosition: livePos,
                )
              : null;
          final isSelectedBillNearby = ShopProximityHelper.isWithinRadius(
            selectedBillDist,
          );
          final crossFirm = ShopProximityHelper.computeCrossFirmFlags(
            allBills: provider.pendingBills,
            candidateShops: [
              if (selectedBill != null &&
                  provider.getShopById(selectedBill.shopId) != null)
                provider.getShopById(selectedBill.shopId)!
              else
                for (final b in sortedPendingBills)
                  if (provider.getShopById(b.shopId) != null)
                    provider.getShopById(b.shopId)!,
            ],
            allShops: provider.allShops,
            currentPosition: livePos,
          );
          final showPurvaRedDot =
              !isPurva &&
              (selectedBill != null
                  ? (crossFirm.purvaDueByShop[selectedBill.shopId] ?? 0.0) >
                            0.50 ||
                        crossFirm.nearbyShopIds.any(
                          (id) => (crossFirm.purvaDueByShop[id] ?? 0.0) > 0.50,
                        )
                  : crossFirm.hasPurvaAlertDot);
          final showManasRedDot =
              isPurva &&
              (selectedBill != null
                  ? (crossFirm.manasDueByShop[selectedBill.shopId] ?? 0.0) >
                            0.50 ||
                        crossFirm.nearbyShopIds.any(
                          (id) => (crossFirm.manasDueByShop[id] ?? 0.0) > 0.50,
                        )
                  : crossFirm.hasManasAlertDot);

          void switchFirmSmartly(String targetFirm) {
            final prevShopId = selectedBill?.shopId;
            PendingBillModel? matchingBill;
            if (prevShopId != null) {
              matchingBill = provider.pendingBills
                  .where(
                    (b) =>
                        !b.isPaid &&
                        b.balanceDue > 0.50 &&
                        b.businessName == targetFirm &&
                        b.shopId == prevShopId,
                  )
                  .firstOrNull;
            }
            setState(() {
              _selectedBusiness = targetFirm;
              if (matchingBill != null) {
                _selectedRouteId = matchingBill.routeId;
                _selectPendingBill(matchingBill.id);
                _collectedAmountController.text = _formatEditableAmount(
                  matchingBill.balanceDue,
                );
              } else {
                _selectPendingBill(null);
                _collectedAmountController.clear();
              }
              _syncDefaultBank();
            });
          }

          return SingleChildScrollView(
            padding: const EdgeInsets.all(16.0),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  NearbyProximityTrigger(
                    auth: auth,
                    provider: provider,
                    hintWhenNearby:
                        'Location on • Stores within 75 m rise to the top & highlight light green',
                    hintWhenOffline:
                        'Location off • Tap “Refresh Location” so nearby pending-bill stores rise to the top',
                  ),
                  if (nearbyBills.isNotEmpty) ...[
                    Container(
                      margin: const EdgeInsets.only(bottom: 14),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: ShopProximityHelper.nearbyFillColor,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: ShopProximityHelper.nearbyBorderColor,
                          width: 1.4,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                Icons.my_location_rounded,
                                size: 15,
                                color: ShopProximityHelper.nearbyAccentColor,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  'NEARBY OUTLETS WITHIN 75 M (${nearbyBills.length})',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color:
                                        ShopProximityHelper.nearbyAccentColor,
                                    letterSpacing: 0.4,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          for (
                            int ni = 0;
                            ni < nearbyBills.take(4).length;
                            ni++
                          ) ...[
                            if (ni > 0) const SizedBox(height: 6),
                            Builder(
                              builder: (ctx) {
                                final nb = nearbyBills[ni];
                                final d = ShopProximityHelper.distanceMeters(
                                  shop: provider.getShopById(nb.shopId),
                                  currentPosition: livePos,
                                );
                                final isChosen =
                                    nb.id == _selectedPendingBillId;
                                return InkWell(
                                  borderRadius: BorderRadius.circular(8),
                                  onTap: () => setState(() {
                                    _selectedBusiness = nb.businessName;
                                    _selectedRouteId = nb.routeId;
                                    _selectPendingBill(nb.id);
                                    _collectedAmountController.text =
                                        _formatEditableAmount(nb.balanceDue);
                                    _syncDefaultBank();
                                    _persistRoute(nb.routeId);
                                  }),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 8,
                                    ),
                                    decoration: BoxDecoration(
                                      color: isChosen
                                          ? const Color(0xFFDCFCE7)
                                          : Colors.white,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                        color: isChosen
                                            ? ShopProximityHelper
                                                  .nearbyAccentColor
                                            : ShopProximityHelper
                                                  .nearbyBorderColor,
                                        width: isChosen ? 1.5 : 1.0,
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                provider.formatOutletDisplay(
                                                  nb.shopName,
                                                ),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w800,
                                                  color: Color(0xFF0F172A),
                                                ),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                '#${nb.billNumber} • ${nb.firmName == "Purva Enterprises" ? "Purva" : "Manas"} • ${d != null ? ShopProximityHelper.formatDistanceLabel(d) : "Nearby"}',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                  color: ShopProximityHelper
                                                      .nearbyAccentColor,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Text(
                                          CurrencyFormatter.format(
                                            nb.balanceDue,
                                          ),
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w800,
                                            color: AppTheme.balanceDueColor,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                  // 1. FIRM SELECTOR (Purva Enterprises / Manas Sales)
                  const Text(
                    '1. SELECT FIRM / COMPANY',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.5,
                      color: Colors.blueGrey,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: Colors.grey.shade100,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppTheme.border),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            onTap: () => switchFirmSmartly('Purva Enterprises'),
                            borderRadius: BorderRadius.circular(8),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              decoration: BoxDecoration(
                                color: isPurva
                                    ? AppTheme.purvaPrimary
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Center(
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      'Purva',
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.bold,
                                        color: isPurva
                                            ? Colors.white
                                            : AppTheme.purvaText,
                                      ),
                                    ),
                                    if (showPurvaRedDot) ...[
                                      const SizedBox(width: 5),
                                      const FirmAlertRedDot(
                                        key: ValueKey('collect_purva_red_dot'),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: InkWell(
                            onTap: () => switchFirmSmartly('Manas Sales'),
                            borderRadius: BorderRadius.circular(8),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              decoration: BoxDecoration(
                                color: !isPurva
                                    ? AppTheme.manasPrimary
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Center(
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      'Manas',
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.bold,
                                        color: !isPurva
                                            ? Colors.white
                                            : AppTheme.manasText,
                                      ),
                                    ),
                                    if (showManasRedDot) ...[
                                      const SizedBox(width: 5),
                                      const FirmAlertRedDot(
                                        key: ValueKey('collect_manas_red_dot'),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),

                  // 2. ROUTE SELECTOR
                  const Text(
                    '2. SELECT ROUTE (BEAT)',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.5,
                      color: Colors.blueGrey,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppTheme.border),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        isExpanded: true,
                        itemHeight: kMinInteractiveDimension,
                        onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
                        value: sortedRoutes.any((r) => r.id == _selectedRouteId)
                            ? _selectedRouteId
                            : null,
                        hint: const Text('Select Route'),
                        items: sortedRoutes.map((r) {
                          final billsCount = provider
                              .getPendingBillsForRoute(
                                r.id,
                                businessName: _selectedBusiness,
                              )
                              .length;
                          final hasNearby = nearbyRouteIds.contains(r.id);
                          return DropdownMenuItem<String>(
                            value: r.id,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text(
                                    r.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontWeight: hasNearby
                                          ? FontWeight.w800
                                          : FontWeight.w600,
                                      fontSize: 14,
                                      color: hasNearby
                                          ? ShopProximityHelper
                                                .nearbyAccentColor
                                          : null,
                                    ),
                                  ),
                                ),
                                if (hasNearby) ...[
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 5,
                                      vertical: 1.5,
                                    ),
                                    decoration: BoxDecoration(
                                      color:
                                          ShopProximityHelper.nearbyFillColor,
                                      borderRadius: BorderRadius.circular(4),
                                      border: Border.all(
                                        color: ShopProximityHelper
                                            .nearbyBorderColor,
                                      ),
                                    ),
                                    child: const Text(
                                      'NEARBY',
                                      style: TextStyle(
                                        fontSize: 9,
                                        fontWeight: FontWeight.w800,
                                        color: ShopProximityHelper
                                            .nearbyAccentColor,
                                      ),
                                    ),
                                  ),
                                ],
                                const SizedBox(width: 8),
                                Text(
                                  '$billsCount pending bills',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: billsCount > 0
                                        ? const Color(0xFFD97706)
                                        : Colors.blueGrey.shade500,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                        onChanged: (val) {
                          if (val != null) {
                            _persistRoute(val);
                          }
                          setState(() {
                            _selectedRouteId = val;
                            _selectPendingBill(null);
                            _collectedAmountController.clear();
                          });
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),

                  // 3. PENDING BILL DROPDOWN (WITH SEARCH OPTION)
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'PENDING BILL',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.5,
                            color: Colors.blueGrey,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      InkWell(
                        onTap: () => _openSearchablePendingBillPicker(
                          sortedPendingBills,
                        ),
                        child: Row(
                          children: const [
                            Icon(
                              Icons.search,
                              size: 14,
                              color: AppTheme.primary,
                            ),
                            SizedBox(width: 4),
                            Text(
                              'Search Bills',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: AppTheme.primary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (nearbyBills.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: nearbyBills.take(3).map((nb) {
                        final nbShop = provider.getShopById(nb.shopId);
                        final d = ShopProximityHelper.distanceMeters(
                          shop: nbShop,
                          currentPosition: livePos,
                        );
                        final isChosen = nb.id == _selectedPendingBillId;
                        return InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => setState(() {
                            _selectedRouteId = nb.routeId;
                            _selectPendingBill(nb.id);
                            _collectedAmountController.text =
                                _formatEditableAmount(nb.balanceDue);
                            _persistRoute(nb.routeId);
                          }),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: isChosen
                                  ? const Color(0xFFDCFCE7)
                                  : ShopProximityHelper.nearbyFillColor,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: isChosen
                                    ? ShopProximityHelper.nearbyAccentColor
                                    : ShopProximityHelper.nearbyBorderColor,
                                width: isChosen ? 1.5 : 1.0,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.my_location_rounded,
                                  size: 13,
                                  color: ShopProximityHelper.nearbyAccentColor,
                                ),
                                const SizedBox(width: 5),
                                Flexible(
                                  child: Text(
                                    '${provider.formatOutletDisplay(nb.shopName)} (${d != null ? "${d.round()}m" : "Nearby"}) • ${CurrencyFormatter.format(nb.balanceDue)}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w800,
                                      color:
                                          ShopProximityHelper.nearbyAccentColor,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ],
                  const SizedBox(height: 8),

                  // Pending bill picker tile
                  InkWell(
                    onTap: () =>
                        _openSearchablePendingBillPicker(sortedPendingBills),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: isSelectedBillNearby
                            ? ShopProximityHelper.nearbyFillColor
                            : Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isSelectedBillNearby
                              ? ShopProximityHelper.nearbyBorderColor
                              : (selectedBill != null
                                    ? firmPrimaryColor
                                    : AppTheme.border),
                          width: (selectedBill != null || isSelectedBillNearby)
                              ? 1.5
                              : 1.0,
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: selectedBill != null
                                  ? const Color(
                                      0xFFD97706,
                                    ).withValues(alpha: 0.12)
                                  : Colors.grey.shade100,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Center(
                              child: Icon(
                                Icons.receipt_long_outlined,
                                color: selectedBill != null
                                    ? const Color(0xFFD97706)
                                    : Colors.blueGrey,
                                size: 20,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: selectedBill != null
                                ? Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              provider.formatOutletDisplay(
                                                selectedBill.shopName,
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w700,
                                                fontSize: 14,
                                                color: Color(0xFF0F172A),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            'Due: ${CurrencyFormatter.format(selectedBill.balanceDue)}',
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w800,
                                              fontSize: 13,
                                              color: AppTheme.balanceDueColor,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        'Bill No: ${selectedBill.billNumber} • Total: ${CurrencyFormatter.format(selectedBill.totalAmount)}',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: Colors.blueGrey.shade600,
                                        ),
                                      ),
                                    ],
                                  )
                                : Text(
                                    pendingBills.isEmpty
                                        ? 'No pending bills in this beat (Tap to upload)'
                                        : 'Tap to select pending bill (${pendingBills.length} available)',
                                    style: TextStyle(
                                      fontSize: 14,
                                      color: Colors.blueGrey.shade400,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                          ),
                          const Icon(
                            Icons.arrow_drop_down,
                            color: Colors.blueGrey,
                          ),
                        ],
                      ),
                    ),
                  ),

                  // 4. AUTO-LOADED BILL DETAILS FROM PREVIOUS PENDING BILL
                  if (selectedBill != null) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFBEB),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFFDE68A)),
                      ),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'BILL DATE',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.blueGrey.shade600,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    FittedBox(
                                      fit: BoxFit.scaleDown,
                                      alignment: Alignment.centerLeft,
                                      child: Text(
                                        DateFormat(
                                          'dd MMM yyyy',
                                        ).format(selectedBill.invoiceDate),
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF0F172A),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'DELIVERY',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.blueGrey.shade600,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    FittedBox(
                                      fit: BoxFit.scaleDown,
                                      alignment: Alignment.centerLeft,
                                      child: Text(
                                        DateFormat(
                                          'dd MMM yyyy',
                                        ).format(selectedBill.deliveryDate),
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF0F172A),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      'TOTAL',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.blueGrey.shade600,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    FittedBox(
                                      fit: BoxFit.scaleDown,
                                      alignment: Alignment.centerRight,
                                      child: Text(
                                        CurrencyFormatter.format(
                                          selectedBill.totalAmount,
                                        ),
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w800,
                                          color: Color(0xFF0F172A),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          const Divider(height: 1, color: Color(0xFFFDE68A)),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                flex: 4,
                                child: OutlinedButton.icon(
                                  onPressed: () {
                                    final shop = provider.getShopById(
                                      selectedBill.shopId,
                                    );
                                    FirmDetailsHelper.showQuickShareModal(
                                      context,
                                      defaultFirm: _selectedBusiness,
                                      recipientMobile: shop?.mobileNumber,
                                      recipientName: selectedBill.shopName,
                                    );
                                  },
                                  icon: const Icon(
                                    Icons.chat_bubble_outline,
                                    size: 14,
                                    color: Color(0xFF15803D),
                                  ),
                                  label: const FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      'Share Bank',
                                      maxLines: 1,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF15803D),
                                      ),
                                    ),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    side: const BorderSide(
                                      color: Color(0xFF86EFAC),
                                    ),
                                    backgroundColor: Colors.white,
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 8,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                flex: 3,
                                child: OutlinedButton.icon(
                                  onPressed: () => PaymentQrDialog.show(
                                    context,
                                    initialFirm: _selectedBusiness,
                                  ),
                                  icon: const Icon(
                                    Icons.qr_code_2_rounded,
                                    size: 14,
                                    color: AppTheme.primary,
                                  ),
                                  label: const FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      'Show QR',
                                      maxLines: 1,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: AppTheme.primary,
                                      ),
                                    ),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    side: const BorderSide(
                                      color: AppTheme.border,
                                    ),
                                    backgroundColor: Colors.white,
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 8,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                flex: 4,
                                child: OutlinedButton.icon(
                                  key: const ValueKey(
                                    'make_coll_attach_photo_btn',
                                  ),
                                  onPressed: () async {
                                    await PendingBillPhotoAttachSheet.show(
                                      context,
                                      bill: selectedBill,
                                    );
                                    if (mounted) setState(() {});
                                  },
                                  icon: const Icon(
                                    Icons.add_a_photo_outlined,
                                    size: 14,
                                    color: Color(0xFF1D4ED8),
                                  ),
                                  label: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      selectedBill.hasPhoto
                                          ? 'Photos (${selectedBill.photosCount})'
                                          : '+ Signed/Chitti',
                                      maxLines: 1,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF1D4ED8),
                                      ),
                                    ),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    side: const BorderSide(
                                      color: Color(0xFF93C5FD),
                                    ),
                                    backgroundColor: Colors.white,
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 8,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Builder(
                      builder: (ctx) {
                        final billPhotos = selectedBill.allPhotos.isNotEmpty
                            ? selectedBill.allPhotos
                            : provider.getPhotosForBill(
                                selectedBill.billNumber,
                                businessName: selectedBill.businessName,
                                shopId: selectedBill.shopId,
                                shopName: selectedBill.shopName,
                              );
                        final firstPhoto = billPhotos.isNotEmpty
                            ? billPhotos.first.trim()
                            : '';
                        final isUrlOrAsset =
                            firstPhoto.startsWith('http://') ||
                            firstPhoto.startsWith('https://') ||
                            firstPhoto.startsWith('asset:');
                        final photoBytes = isUrlOrAsset
                            ? null
                            : ImageCompressHelper.safeBase64Decode(firstPhoto);

                        if (firstPhoto.isEmpty ||
                            (!isUrlOrAsset && photoBytes == null)) {
                          return const SizedBox.shrink();
                        }

                        return Container(
                          margin: const EdgeInsets.only(top: 10),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: AppTheme.border),
                          ),
                          child: Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: InkWell(
                                  onTap: () {
                                    Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => FullScreenImageViewer(
                                          imagesBase64: billPhotos,
                                          title:
                                              'Bill No: ${selectedBill.billNumber} - ${selectedBill.shopName}',
                                          subtitle: billPhotos.length > 1
                                              ? '${billPhotos.length} Photos Attached'
                                              : null,
                                        ),
                                      ),
                                    );
                                  },
                                  child: Stack(
                                    alignment: Alignment.center,
                                    children: [
                                      SizedBox(
                                        width: 60,
                                        height: 60,
                                        child: CatalogProductImage(
                                          photoBase64: isUrlOrAsset
                                              ? null
                                              : firstPhoto,
                                          photoUrl: isUrlOrAsset
                                              ? firstPhoto
                                              : null,
                                          fit: BoxFit.cover,
                                          cacheWidth: 160,
                                        ),
                                      ),
                                      Container(
                                        width: 60,
                                        height: 60,
                                        color: Colors.black26,
                                        child: const Icon(
                                          Icons.zoom_in,
                                          color: Colors.white,
                                          size: 22,
                                        ),
                                      ),
                                      if (billPhotos.length > 1)
                                        Positioned(
                                          top: 2,
                                          left: 2,
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 4,
                                              vertical: 1,
                                            ),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFF0F172A),
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              '${billPhotos.length}P',
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 9,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        const Icon(
                                          Icons.receipt_outlined,
                                          size: 16,
                                          color: AppTheme.primary,
                                        ),
                                        const SizedBox(width: 4),
                                        Flexible(
                                          child: Text(
                                            billPhotos.length > 1
                                                ? 'Bill Copies (${billPhotos.length})'
                                                : 'Bill Copy',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      billPhotos.length > 1
                                          ? 'Tap to view all ${billPhotos.length} pages.'
                                          : 'Tap to view invoice photo.',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: Colors.blueGrey.shade600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),

                    // 4B. PREVIOUS INSTALLMENTS / PAYMENT HISTORY BREAKDOWN
                    Builder(
                      builder: (ctx) {
                        final previousPayments = provider.getCollectionsForBill(
                          selectedBill.billNumber,
                          businessName: selectedBill.businessName,
                          shopId: selectedBill.shopId,
                          shopName: selectedBill.shopName,
                        );
                        final totalPaidOnBill = selectedBill.collectedAmount > 0
                            ? selectedBill.collectedAmount
                            : previousPayments.fold(
                                0.0,
                                (s, c) => s + c.collectedAmount,
                              );

                        return Container(
                          margin: const EdgeInsets.only(top: 10),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: previousPayments.isNotEmpty
                                  ? const Color(
                                      0xFF0284C7,
                                    ).withValues(alpha: 0.35)
                                  : AppTheme.border,
                              width: 1.2,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Row(
                                      children: [
                                        Icon(
                                          previousPayments.isNotEmpty
                                              ? Icons.history_rounded
                                              : Icons.info_outline,
                                          size: 16,
                                          color: previousPayments.isNotEmpty
                                              ? const Color(0xFF0284C7)
                                              : Colors.blueGrey,
                                        ),
                                        const SizedBox(width: 6),
                                        Flexible(
                                          child: Text(
                                            'HISTORY (${previousPayments.length})',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w800,
                                              letterSpacing: 0.5,
                                              color: previousPayments.isNotEmpty
                                                  ? const Color(0xFF0284C7)
                                                  : Colors.blueGrey,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: totalPaidOnBill > 0
                                          ? const Color(
                                              0xFF10B981,
                                            ).withValues(alpha: 0.12)
                                          : Colors.grey.shade100,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      'Paid: ${CurrencyFormatter.format(totalPaidOnBill)}',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: totalPaidOnBill > 0
                                            ? const Color(0xFF059669)
                                            : Colors.blueGrey.shade600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              if (previousPayments.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                const Divider(height: 1),
                                const SizedBox(height: 6),
                                ...previousPayments.asMap().entries.map((
                                  entry,
                                ) {
                                  final p = entry.value;
                                  final installmentNo =
                                      previousPayments.length - entry.key;
                                  final payDateStr = DateFormat(
                                    'dd MMM yyyy, hh:mm a',
                                  ).format(p.collectedAt);
                                  final bankInfo =
                                      p.bankName != null &&
                                          p.bankName!.isNotEmpty
                                      ? ' (${p.bankName})'
                                      : '';

                                  return Container(
                                    margin: const EdgeInsets.only(bottom: 6),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 6,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF8FAFC),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: const Color(0xFFE2E8F0),
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 5,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: const Color(
                                              0xFF10B981,
                                            ).withValues(alpha: 0.15),
                                            borderRadius: BorderRadius.circular(
                                              4,
                                            ),
                                          ),
                                          child: Text(
                                            '#$installmentNo',
                                            style: const TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w800,
                                              color: Color(0xFF059669),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                payDateStr,
                                                style: const TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: Color(0xFF0F172A),
                                                ),
                                              ),
                                              Text(
                                                '${p.paymentMode.label}$bankInfo${p.referenceNumber != null && p.referenceNumber!.isNotEmpty ? ' • Ref #${p.referenceNumber}' : ''}',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color:
                                                      Colors.blueGrey.shade600,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        Text(
                                          CurrencyFormatter.format(
                                            p.collectedAmount,
                                          ),
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w800,
                                            color: Color(0xFF059669),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                }),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFEF3C7),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Row(
                                    children: [
                                      const Expanded(
                                        child: Text(
                                          'Remaining Due:',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF92400E),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        CurrencyFormatter.format(
                                          selectedBill.balanceDue,
                                        ),
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w900,
                                          color: Color(0xFFB45309),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ] else ...[
                                const SizedBox(height: 6),
                                Text(
                                  'No prior payments.',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: Colors.blueGrey.shade600,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                  const SizedBox(height: 18),

                  // COLLECTION DATE
                  const Text(
                    'COLLECTION DATE',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.5,
                      color: Colors.blueGrey,
                    ),
                  ),
                  const SizedBox(height: 8),
                  InkWell(
                    onTap: _pickCollectionDate,
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppTheme.border),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.event_available_outlined,
                            size: 20,
                            color: AppTheme.primary,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              DateFormat(
                                'EEEE, dd MMM yyyy',
                              ).format(_collectionDate),
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.primary.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Text(
                              'CHANGE',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: AppTheme.primary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),

                  // COLLECTED AMOUNT
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'COLLECTED AMOUNT (₹)',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.5,
                            color: Colors.blueGrey,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (selectedBill != null && selectedBill.balanceDue > 0)
                        OutlinedButton(
                          key: const ValueKey('make_coll_full_btn'),
                          onPressed: () {
                            setState(() {
                              _collectedAmountController.text =
                                  _formatEditableAmount(
                                    selectedBill.balanceDue,
                                  );
                            });
                          },
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            side: BorderSide(
                              color: AppTheme.primary.withValues(alpha: 0.4),
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          child: Text(
                            'Full: ${CurrencyFormatter.format(selectedBill.balanceDue)}',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.bold,
                              color: AppTheme.primary,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    key: const ValueKey('make_coll_amount_input'),
                    controller: _collectedAmountController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    textInputAction: TextInputAction.done,
                    onChanged: (_) => setState(() {}),
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF0F172A),
                    ),
                    decoration: InputDecoration(
                      prefixText: '₹ ',
                      prefixStyle: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                        color: AppTheme.primary,
                      ),
                      suffixIcon: _collectedAmountController.text.isNotEmpty
                          ? IconButton(
                              key: const ValueKey('make_coll_clear_amount_btn'),
                              tooltip: 'Clear amount',
                              icon: const Icon(
                                Icons.close_rounded,
                                size: 20,
                                color: Colors.blueGrey,
                              ),
                              onPressed: () {
                                setState(() {
                                  _collectedAmountController.clear();
                                });
                              },
                            )
                          : null,
                      hintText: '0.00',
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    validator: (val) {
                      if (val == null || val.trim().isEmpty) {
                        return 'Please enter collected amount';
                      }
                      final parsed = double.tryParse(val.trim());
                      if (parsed == null || parsed <= 0) {
                        return 'Amount must be greater than zero';
                      }
                      return null;
                    },
                  ),
                  if (selectedBill != null) ...[
                    const SizedBox(height: 10),
                    Builder(
                      builder: (context) {
                        final enteredAmt =
                            double.tryParse(
                              _collectedAmountController.text.trim(),
                            ) ??
                            0.0;
                        final typedDis =
                            double.tryParse(_discountController.text.trim()) ??
                            0.0;
                        final adj = computePaymentAdjustments(
                          billDue: selectedBill.balanceDue,
                          enteredAmount: enteredAmt,
                          typedDiscount: typedDis,
                          excessAsAdvance: _excessAsAdvance,
                        );
                        final exceeds =
                            enteredAmt > selectedBill.balanceDue + 0.005;
                        final remAfter = adj.remainingDue;
                        final isFull =
                            !exceeds && enteredAmt > 0 && remAfter <= 0.50;
                        final Color bgColor;
                        final Color borderColor;
                        final Color accentColor;
                        final String title;
                        if (exceeds) {
                          bgColor = _excessAsAdvance
                              ? const Color(0xFFF0FDFA)
                              : const Color(0xFFFEF2F2);
                          borderColor = _excessAsAdvance
                              ? const Color(0xFF5EEAD4)
                              : const Color(0xFFFCA5A5);
                          accentColor = _excessAsAdvance
                              ? const Color(0xFF0F766E)
                              : AppTheme.error;
                          title = _excessAsAdvance
                              ? 'Full Bill + Advance ${CurrencyFormatter.format(adj.advanceCredited)} (${_selectedMode.label})'
                              : 'Exceeds due (${CurrencyFormatter.format(selectedBill.balanceDue)})';
                        } else if (isFull) {
                          bgColor = const Color(0xFFF0FDF4);
                          borderColor = const Color(0xFF86EFAC);
                          accentColor = const Color(0xFF15803D);
                          title = adj.discount > 0.005
                              ? 'Full Settlement + Dis ${CurrencyFormatter.format(adj.discount)} (${_selectedMode.label})'
                              : 'Full Settlement (${_selectedMode.label})';
                        } else {
                          bgColor = const Color(0xFFFFFBEB);
                          borderColor = const Color(0xFFFCD34D);
                          accentColor = const Color(0xFFB45309);
                          title = adj.discount > 0.005
                              ? 'Partial + Dis ${CurrencyFormatter.format(adj.discount)} (${_selectedMode.label})'
                              : 'Partial Payment (${_selectedMode.label})';
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Container(
                              key: const ValueKey('make_coll_live_due_card'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: bgColor,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: borderColor),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w800,
                                            color: accentColor,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          'Paying: ${CurrencyFormatter.format(enteredAmt > 0 ? enteredAmt : 0)}'
                                          '${adj.discount > 0.005 ? ' • Dis: ${CurrencyFormatter.format(adj.discount)}' : ''}'
                                          '${adj.advanceCredited > 0.005 ? ' • Adv: ${CurrencyFormatter.format(adj.advanceCredited)}' : ''}',
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF0F172A),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text(
                                        adj.advanceCredited > 0.005
                                            ? 'ADVANCE CREDIT'
                                            : 'REMAINING DUE',
                                        style: const TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w800,
                                          color: Colors.blueGrey,
                                        ),
                                      ),
                                      Text(
                                        adj.advanceCredited > 0.005
                                            ? '+${CurrencyFormatter.format(adj.advanceCredited)}'
                                            : CurrencyFormatter.format(
                                                remAfter,
                                              ),
                                        key: const ValueKey(
                                          'make_coll_remaining_due_text',
                                        ),
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w900,
                                          color: adj.advanceCredited > 0.005
                                              ? const Color(0xFF0F766E)
                                              : (exceeds
                                                    ? AppTheme.error
                                                    : (remAfter <= 0.50
                                                          ? const Color(
                                                              0xFF15803D,
                                                            )
                                                          : AppTheme
                                                                .balanceDueColor)),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 8),
                            PaymentAdjustmentControls(
                              billDue: selectedBill.balanceDue,
                              enteredAmount: enteredAmt,
                              discountController: _discountController,
                              excessAsAdvance: _excessAsAdvance,
                              availableOutletAdvance: provider
                                  .getAvailableAdvanceForShop(
                                    selectedBill.shopId,
                                    firm: selectedBill.businessName,
                                    billingType: selectedBill.billingType,
                                  ),
                              onExcessModeChanged: (asAdv) =>
                                  setState(() => _excessAsAdvance = asAdv),
                              onChanged: () => setState(() {}),
                            ),
                          ],
                        );
                      },
                    ),
                  ],
                  const SizedBox(height: 18),

                  // PAYMENT MODE
                  const Text(
                    'PAYMENT MODE',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.5,
                      color: Colors.blueGrey,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: PaymentMode.values.map((mode) {
                      final isSelected = _selectedMode == mode;
                      Color modeColor;
                      switch (mode) {
                        case PaymentMode.cash:
                          modeColor = AppTheme.cashColor;
                          break;
                        case PaymentMode.upi:
                          modeColor = AppTheme.upiColor;
                          break;
                        case PaymentMode.cheque:
                          modeColor = AppTheme.chequeColor;
                          break;
                        case PaymentMode.netBanking:
                          modeColor = AppTheme.netBankingColor;
                          break;
                      }

                      return Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          child: InkWell(
                            onTap: () {
                              setState(() {
                                if (_selectedMode != mode) {
                                  _clearCashCounterCounts();
                                }
                                _selectedMode = mode;
                                _syncDefaultBank();
                              });
                            },
                            borderRadius: BorderRadius.circular(8),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              decoration: BoxDecoration(
                                color: isSelected ? modeColor : Colors.white,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: isSelected
                                      ? modeColor
                                      : AppTheme.border,
                                  width: isSelected ? 1.5 : 1.0,
                                ),
                              ),
                              child: Column(
                                children: [
                                  Icon(
                                    mode.icon,
                                    size: 18,
                                    color: isSelected
                                        ? Colors.white
                                        : modeColor,
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    mode.label,
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      color: isSelected
                                          ? Colors.white
                                          : Colors.blueGrey.shade800,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),

                  // Cash Counter for Cash Mode
                  if (_selectedMode == PaymentMode.cash) ...[
                    const SizedBox(height: 14),
                    CashCounterCard(
                      cardKey: const ValueKey('make_coll_cash_counter'),
                      totalKey: const ValueKey('make_coll_cash_counter_total'),
                      fieldKeyPrefix: 'make_coll_cash_denomination_count_',
                      returnedFieldKeyPrefix:
                          'make_coll_cash_return_denomination_count_',
                      controllers: _cashCountCtrls,
                      returnedControllers: _cashReturnCtrls,
                      cashAmount:
                          double.tryParse(
                            _collectedAmountController.text.trim(),
                          ) ??
                          0.0,
                      targetBillAmount: provider
                          .getPendingBillById(_selectedPendingBillId ?? '')
                          ?.balanceDue,
                      onChanged: _updateAmountFromCashCounts,
                    ),
                  ],

                  // Bank Selection & Specific Details for Non-Cash Modes
                  if (_selectedMode != PaymentMode.cash) ...[
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'DEPOSIT BANK (${_selectedMode.label.toUpperCase()})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.5,
                              color: Colors.blueGrey,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _selectedBusiness == 'Purva Enterprises'
                              ? 'PURVA'
                              : 'MANAS',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: firmPrimaryColor,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Builder(
                      builder: (context) {
                        final banks = _getBanksForSelection(
                          _selectedBusiness,
                          _selectedMode,
                        );
                        if (banks.length > 1) {
                          return Row(
                            children: banks.map((bank) {
                              final isSelected = _selectedBank == bank;
                              return Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 3,
                                  ),
                                  child: InkWell(
                                    onTap: () =>
                                        setState(() => _selectedBank = bank),
                                    borderRadius: BorderRadius.circular(8),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 9,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isSelected
                                            ? firmPrimaryColor
                                            : Colors.white,
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                          color: isSelected
                                              ? firmPrimaryColor
                                              : AppTheme.border,
                                          width: isSelected ? 1.5 : 1.0,
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Icon(
                                            Icons.account_balance,
                                            size: 15,
                                            color: isSelected
                                                ? Colors.white
                                                : firmPrimaryColor,
                                          ),
                                          const SizedBox(width: 6),
                                          Flexible(
                                            child: Text(
                                              bank,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w800,
                                                color: isSelected
                                                    ? Colors.white
                                                    : Colors.blueGrey.shade800,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            }).toList(),
                          );
                        } else if (banks.isNotEmpty) {
                          return Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: AppTheme.border),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.account_balance,
                                  size: 18,
                                  color: firmPrimaryColor,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  'Bank: ',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.blueGrey.shade600,
                                  ),
                                ),
                                Text(
                                  banks.first,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                                const Spacer(),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(
                                      0xFF10B981,
                                    ).withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: const Text(
                                    'LINKED',
                                    style: TextStyle(
                                      color: Color(0xFF10B981),
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }
                        return const SizedBox.shrink();
                      },
                    ),

                    // UPI Specific: Direct Show QR Card
                    if (_selectedMode == PaymentMode.upi) ...[
                      const SizedBox(height: 10),
                      Builder(
                        builder: (ctx) {
                          final firmInfo = FirmDetailsHelper.getInfo(
                            _selectedBusiness,
                            bankHint: _selectedBank,
                          );
                          final isPurva =
                              _selectedBusiness == 'Purva Enterprises';
                          final isManasCc =
                              !isPurva &&
                              firmInfo.accountNumber ==
                                  FirmDetailsHelper.manasCc.accountNumber;
                          final qrManasIndex = isManasCc ? 1 : 2;
                          return Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFEFF6FF),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: const Color(0xFFBFDBFE),
                              ),
                            ),
                            child: Column(
                              children: [
                                Row(
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(6),
                                      child: isManasCc
                                          ? Image.asset(
                                              'assets/images/qr_manas_sales.png',
                                              width: 44,
                                              height: 44,
                                              fit: BoxFit.cover,
                                            )
                                          : Image.memory(
                                              isPurva
                                                  ? QrData.purvaBytes
                                                  : QrData.manasBytes,
                                              width: 44,
                                              height: 44,
                                              fit: BoxFit.cover,
                                              errorBuilder:
                                                  (context, error, stackTrace) {
                                                    return Image.asset(
                                                      isPurva
                                                          ? 'assets/images/qr_purva.png'
                                                          : 'assets/images/qr_manas.png',
                                                      width: 44,
                                                      height: 44,
                                                      fit: BoxFit.cover,
                                                    );
                                                  },
                                            ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '${firmInfo.shortName} UPI QR (${firmInfo.accountType})',
                                            style: const TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.bold,
                                              color: Color(0xFF1E3A8A),
                                            ),
                                          ),
                                          Text(
                                            'A/c: ${firmInfo.accountNumber}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w800,
                                              fontFamily: 'monospace',
                                              color: Color(0xFF0F172A),
                                            ),
                                          ),
                                          Text(
                                            firmInfo.upiId,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: Colors.blueGrey.shade600,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    ElevatedButton.icon(
                                      icon: const Icon(
                                        Icons.qr_code_2_rounded,
                                        size: 16,
                                      ),
                                      label: const Text('QR'),
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: AppTheme.primary,
                                        foregroundColor: Colors.white,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 8,
                                        ),
                                        elevation: 0,
                                        textStyle: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      onPressed: () => PaymentQrDialog.show(
                                        context,
                                        initialFirm: _selectedBusiness,
                                        initialManasQrIndex: qrManasIndex,
                                        initialBankHint: _selectedBank,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                SizedBox(
                                  width: double.infinity,
                                  child: OutlinedButton.icon(
                                    icon: const Icon(
                                      Icons.chat_bubble_outline,
                                      size: 15,
                                      color: Color(0xFF15803D),
                                    ),
                                    label: Text(
                                      selectedBill != null
                                          ? 'Share QR to ${selectedBill.shopName}'
                                          : 'Share Bank & QR',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        color: Color(0xFF15803D),
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    style: OutlinedButton.styleFrom(
                                      side: const BorderSide(
                                        color: Color(0xFF86EFAC),
                                      ),
                                      backgroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 7,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                    ),
                                    onPressed: () {
                                      final shop = selectedBill != null
                                          ? provider.getShopById(
                                              selectedBill.shopId,
                                            )
                                          : null;
                                      FirmDetailsHelper.showQuickShareModal(
                                        context,
                                        defaultFirm: _selectedBusiness,
                                        defaultBankHint: _selectedBank,
                                        recipientMobile: shop?.mobileNumber,
                                        recipientName: selectedBill?.shopName,
                                      );
                                    },
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ],

                    // Net Banking (NEFT/RTGS/IMPS) Specific: Direct Bank Details Card
                    if (_selectedMode == PaymentMode.netBanking) ...[
                      const SizedBox(height: 10),
                      Builder(
                        builder: (ctx) {
                          final firmInfo = FirmDetailsHelper.getInfo(
                            _selectedBusiness,
                            bankHint: _selectedBank,
                          );
                          final shop = selectedBill != null
                              ? provider.getShopById(selectedBill.shopId)
                              : null;
                          return Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF0FDF4),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: const Color(0xFFBBF7D0),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(6),
                                      decoration: BoxDecoration(
                                        color: const Color(
                                          0xFF16A34A,
                                        ).withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: const Icon(
                                        Icons.account_balance,
                                        color: Color(0xFF16A34A),
                                        size: 20,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '${firmInfo.shortName} NEFT / Bank Details',
                                            style: const TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.bold,
                                              color: Color(0xFF166534),
                                            ),
                                          ),
                                          Text(
                                            'Bank: ${firmInfo.bankName} (${firmInfo.branch}) • A/c: ${firmInfo.accountNumber}',
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: Colors.blueGrey.shade700,
                                            ),
                                          ),
                                          Text(
                                            'IFSC: ${firmInfo.ifscCode} • Type: ${firmInfo.accountType}',
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: Colors.blueGrey.shade700,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    Expanded(
                                      child: ElevatedButton.icon(
                                        icon: const Icon(
                                          Icons.chat_bubble_outline,
                                          size: 16,
                                        ),
                                        label: Text(
                                          shop != null
                                              ? 'Send to ${selectedBill!.shopName}'
                                              : 'Share Bank',
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.bold,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: const Color(
                                            0xFF25D366,
                                          ),
                                          foregroundColor: Colors.white,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 8,
                                          ),
                                          elevation: 0,
                                        ),
                                        onPressed: () {
                                          FirmDetailsHelper.showQuickShareModal(
                                            context,
                                            defaultFirm: _selectedBusiness,
                                            defaultBankHint: _selectedBank,
                                            recipientMobile: shop?.mobileNumber,
                                            recipientName:
                                                selectedBill?.shopName,
                                          );
                                        },
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    OutlinedButton.icon(
                                      icon: const Icon(
                                        Icons.qr_code_2_rounded,
                                        size: 16,
                                      ),
                                      label: const Text('Show QR'),
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: const Color(
                                          0xFF166534,
                                        ),
                                        side: const BorderSide(
                                          color: Color(0xFF86EFAC),
                                        ),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 8,
                                        ),
                                        textStyle: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      onPressed: () => PaymentQrDialog.show(
                                        context,
                                        initialFirm: _selectedBusiness,
                                        initialBankHint: _selectedBank,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ],

                    // Cheque Specific: Cheque Number, Bank Name & Cheque Date (only when Cheque amt > 0)
                    if (_selectedMode == PaymentMode.cheque) ...[
                      const SizedBox(height: 10),
                      ChequePhotoButton(
                        key: ValueKey('cheque_scan_$_selectedPendingBillId'),
                        onBusyChanged: (busy) =>
                            setState(() => _readingCheque = busy),
                        onScanned: (photo, result) => setState(() {
                          _chequePhotoBase64 = photo;
                          if (result.chequeNumber != null)
                            _chequeNoController.text = result.chequeNumber!;
                          if (result.bankName != null)
                            _bankNameController.text = result.bankName!;
                          if (result.chequeDate != null)
                            _chequeDate = result.chequeDate;
                          if (result.amount != null &&
                              result.amount! > 0 &&
                              _collectedAmountController.text.trim().isEmpty) {
                            _collectedAmountController.text = result.amount!
                                .toStringAsFixed(2);
                          }
                        }),
                      ),
                      if (_chequePhotoBase64 != null)
                        const Text(
                          'Cheque photo attached. Verify details before saving.',
                          style: TextStyle(fontSize: 12),
                        ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: _chequeNoController,
                        decoration: InputDecoration(
                          labelText: 'Cheque Number (Optional)',
                          hintText: 'e.g. 123456',
                          filled: true,
                          fillColor: Colors.white,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: _bankNameController,
                        decoration: InputDecoration(
                          labelText: 'Cheque Bank Name (Optional)',
                          hintText: 'e.g. SBI, HDFC Bank, Union Bank',
                          filled: true,
                          fillColor: Colors.white,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      InkWell(
                        onTap: () async {
                          final now = DateTime.now();
                          final picked = await showDatePicker(
                            context: context,
                            initialDate: _chequeDate ?? now,
                            firstDate: DateTime(now.year - 1),
                            lastDate: DateTime(now.year + 2),
                          );
                          if (picked != null && mounted) {
                            setState(() => _chequeDate = picked);
                          }
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.grey.shade400),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.event_outlined,
                                size: 18,
                                color: Color(0xFFD97706),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _chequeDate == null
                                      ? 'Cheque Date (Optional)'
                                      : 'Cheque Date: ${DateFormat('dd MMM yyyy').format(_chequeDate!)}',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: _chequeDate == null
                                        ? FontWeight.w500
                                        : FontWeight.w700,
                                    color: const Color(0xFF0F172A),
                                  ),
                                ),
                              ),
                              if (_chequeDate != null)
                                IconButton(
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(),
                                  icon: const Icon(Icons.close, size: 18),
                                  onPressed: () =>
                                      setState(() => _chequeDate = null),
                                )
                              else
                                const Text(
                                  'SELECT',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF1E3A8A),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],

                    // UPI / NEFT Specific: UTR Reference
                    if (_selectedMode == PaymentMode.upi ||
                        _selectedMode == PaymentMode.netBanking) ...[
                      const SizedBox(height: 10),
                      TextFormField(
                        controller: _refNoController,
                        decoration: InputDecoration(
                          labelText: 'UTR / Transaction Reference (Optional)',
                          hintText: 'e.g. UPI Ref / NEFT Ref',
                          filled: true,
                          fillColor: Colors.white,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      ),
                    ],
                  ],
                  const SizedBox(height: 16),

                  if (selectedBill != null) ...[
                    OutlinedButton.icon(
                      key: const ValueKey('make_coll_split_btn'),
                      icon: const Icon(Icons.call_split_rounded, size: 18),
                      label: const Text(
                        'Split Payment (Cash + UPI / Cheque)',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13.5,
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF0F766E),
                        side: const BorderSide(
                          color: Color(0xFF14B8A6),
                          width: 1.4,
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      onPressed: _isSaving || _readingCheque
                          ? null
                          : () async {
                              final typedAmt = double.tryParse(
                                _collectedAmountController.text.trim(),
                              );
                              final res = await SplitPaymentBottomSheet.show(
                                context,
                                bill: selectedBill,
                                shopDisplayName: provider.formatOutletDisplay(
                                  selectedBill.shopName,
                                ),
                                prefillFullCash: false,
                                showCashCounter: true,
                                initialAmount:
                                    (typedAmt != null && typedAmt > 0)
                                    ? typedAmt
                                    : null,
                                initialMode: _selectedMode,
                              );
                              if (res == null ||
                                  res.totalPaid <= 0 ||
                                  !mounted) {
                                return;
                              }
                              setState(() => _isSaving = true);
                              try {
                                await provider
                                    .recordSplitCollectionForPendingBill(
                                      pendingBill: selectedBill,
                                      splits: res.legs,
                                      collectionDate: _collectionDate,
                                      discountAmount: res.discountAmount,
                                      advanceCredited: res.advanceCredited,
                                      chequeDate: res.chequeDate,
                                      chequePhotoBase64: res.chequePhotoBase64,
                                      cashDenominations: res.cashDenominations,
                                      cashReturnedDenominations:
                                          res.cashReturnedDenominations,
                                      remarks: res.note,
                                    );
                                if (context.mounted) {
                                  if (mounted)
                                    setState(() => _isSaving = false);
                                  if (_selectedRouteId != null) {
                                    _persistRoute(_selectedRouteId!);
                                  }
                                  final shop = provider.getShopById(
                                    selectedBill.shopId,
                                  );
                                  final rem =
                                      (selectedBill.balanceDue -
                                              (res.totalPaid -
                                                  res.advanceCredited +
                                                  res.discountAmount)) >
                                          0
                                      ? (selectedBill.balanceDue -
                                            (res.totalPaid -
                                                res.advanceCredited +
                                                res.discountAmount))
                                      : 0.0;
                                  await PaymentReceiptDialog.show(
                                    context,
                                    customerName: provider.formatOutletDisplay(
                                      selectedBill.shopName,
                                    ),
                                    customerMobile: shop?.mobileNumber ?? '',
                                    firmName: selectedBill.businessName,
                                    billNo: selectedBill.billNumber,
                                    billTotal: selectedBill.totalAmount,
                                    amountCollected: res.totalPaid,
                                    discountAmount: res.discountAmount,
                                    advanceCredited: res.advanceCredited,
                                    balanceRemaining: rem,
                                    paymentMode: res.primaryMode,
                                    modeBreakdownText: res.breakdownSummary,
                                    salesmanName: provider.salesmanName,
                                    collectionDate: _collectionDate,
                                  );
                                  if (context.mounted) Navigator.pop(context);
                                }
                              } finally {
                                if (mounted) setState(() => _isSaving = false);
                              }
                            },
                    ),
                  ],
                  const SizedBox(height: 24),
                ],
              ),
            ),
          );
        },
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          border: const Border(top: BorderSide(color: Color(0xFFE2E8F0))),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 8,
              offset: const Offset(0, -2),
            ),
          ],
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            child: Builder(
              builder: (context) {
                final enteredAmt =
                    double.tryParse(_collectedAmountController.text.trim()) ??
                    0.0;
                final canShowAmt =
                    selectedBill != null &&
                    enteredAmt > 0 &&
                    (enteredAmt <= selectedBill.balanceDue + 0.005 ||
                        _excessAsAdvance);
                return ElevatedButton.icon(
                  key: const ValueKey('make_coll_save_btn'),
                  icon: _isSaving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2,
                          ),
                        )
                      : const Icon(Icons.check_circle_outline, size: 20),
                  label: Text(
                    _isSaving
                        ? 'Saving Collection...'
                        : (canShowAmt
                              ? 'Save Collection (${CurrencyFormatter.format(enteredAmt)})'
                              : 'Save Collection'),
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: firmPrimaryColor,
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(48),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    elevation: 2,
                  ),
                  onPressed: _isSaving || _readingCheque
                      ? null
                      : _saveCollection,
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
