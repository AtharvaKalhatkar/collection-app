import 'multi_bill_payment_screen.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';
import '../models/collection_model.dart';
import '../models/shop_model.dart';
import '../models/bill_summary.dart';
import '../providers/collection_provider.dart';
import '../utils/currency_formatter.dart';
import '../utils/theme.dart';
import '../utils/image_compress_helper.dart';
import 'add_shop_screen.dart';
import '../widgets/fullscreen_image_viewer.dart';
import '../widgets/in_app_bill_camera_screen.dart';
import '../widgets/cheque_camera_capture.dart';
import '../widgets/payment_receipt_dialog.dart';
import '../widgets/payment_qr_dialog.dart';
import '../widgets/cash_counter_card.dart';
import '../utils/firm_details.dart';
import '../utils/payment_bank_options.dart';
import '../services/cheque_ocr_service.dart';

class RecordCollectionScreen extends StatefulWidget {
  final String? initialShopId;
  final String? initialBillNumber;
  final double? initialBillTotal;
  final double? initialBalanceDue;
  final String? initialBusiness;
  final bool isFollowUp;

  const RecordCollectionScreen({
    super.key,
    this.initialShopId,
    this.initialBillNumber,
    this.initialBillTotal,
    this.initialBalanceDue,
    this.initialBusiness,
    this.isFollowUp = false,
  });

  @override
  State<RecordCollectionScreen> createState() => _RecordCollectionScreenState();
}

class _RecordCollectionScreenState extends State<RecordCollectionScreen> {
  final _formKey = GlobalKey<FormState>();
  final _uuid = const Uuid();
  final _picker = ImagePicker();

  String? _selectedShopId;
  String _selectedBusiness = 'Purva Enterprises';
  final _billNoController = TextEditingController();
  final _billAmountController = TextEditingController();
  final _collectedAmountController = TextEditingController();
  PaymentMode _selectedMode = PaymentMode.cash;
  String? _selectedReceivingBank;

  // Custom Bill Date & Collection Date (Default to Today)
  DateTime _billDate = DateTime.now();
  DateTime _collectionDate = DateTime.now();

  // Additional fields
  final _chequeNoController = TextEditingController();
  final _bankNameController = TextEditingController();
  final _refNoController = TextEditingController();
  final _remarksController = TextEditingController();

  String? _photoBase64;
  DateTime? _chequeDate;
  bool _isReadingCheque = false;
  bool _isSaving = false;
  late final Map<int, TextEditingController> _cashCountCtrls;
  late final Map<int, TextEditingController> _cashReturnCtrls;
  bool _updatingCashFromCounter = false;

  List<String> _receivingBanks() =>
      paymentBanksForFirm(_selectedBusiness, _selectedMode);

  void _syncReceivingBank() {
    final banks = _receivingBanks();
    if (banks.isEmpty) {
      _selectedReceivingBank = null;
    } else if (_selectedReceivingBank == null ||
        !banks.contains(_selectedReceivingBank)) {
      _selectedReceivingBank = banks.first;
    }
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

  void _updateAmountFromCashCounts() {
    final total = netCashDenominationsTotal(_cashCounts(), _cashReturnCounts());
    _updatingCashFromCounter = true;
    if (total > 0) {
      _collectedAmountController.text = total.toString();
    } else {
      _collectedAmountController.clear();
    }
    _updatingCashFromCounter = false;
    setState(() {});
  }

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
    _selectedShopId = widget.initialShopId;
    if (widget.initialBusiness != null) {
      _selectedBusiness = widget.initialBusiness!;
    }
    _syncReceivingBank();
    if (widget.initialBillNumber != null) {
      _billNoController.text = widget.initialBillNumber!;
    }
    if (widget.initialBillTotal != null && widget.initialBillTotal! > 0) {
      _billAmountController.text = widget.initialBillTotal!.toStringAsFixed(0);
    }
    if (widget.initialBalanceDue != null && widget.initialBalanceDue! > 0) {
      _collectedAmountController.text = widget.initialBalanceDue!
          .toStringAsFixed(0);
    }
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
    _billNoController.dispose();
    _billAmountController.dispose();
    _collectedAmountController.dispose();
    _chequeNoController.dispose();
    _bankNameController.dispose();
    _refNoController.dispose();
    _remarksController.dispose();
    super.dispose();
  }

  double get _billAmount =>
      double.tryParse(_billAmountController.text.trim()) ?? 0.0;
  double get _collectedAmount =>
      double.tryParse(_collectedAmountController.text.trim()) ?? 0.0;

  BillSummary? _getExistingBill(CollectionProvider provider) {
    if (_selectedShopId == null || _billNoController.text.trim().isEmpty)
      return null;
    return provider.getBillSummary(
      _selectedShopId!,
      _billNoController.text.trim(),
      businessName: _selectedBusiness,
    );
  }

  void _applyFullPayment(CollectionProvider provider) {
    final existing = _getExistingBill(provider);
    if (existing != null && existing.balanceDue > 0) {
      setState(() {
        _collectedAmountController.text = existing.balanceDue.toStringAsFixed(
          0,
        );
      });
    } else if (_billAmountController.text.isNotEmpty) {
      setState(() {
        _collectedAmountController.text = _billAmountController.text;
      });
    }
  }

  bool _isSameDay(DateTime a, DateTime b) {
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  Future<void> _pickDate({required bool isBillDate}) async {
    final initial = isBillDate ? _billDate : _collectionDate;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      helpText: isBillDate
          ? 'SELECT INVOICE / BILL DATE'
          : 'SELECT COLLECTION DATE',
      confirmText: 'SELECT',
    );
    if (picked != null) {
      setState(() {
        if (isBillDate) {
          _billDate = picked;
        } else {
          _collectionDate = picked;
        }
      });
    }
  }

  Widget _buildDateTile({
    required String title,
    required String subtitle,
    required DateTime date,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    final isToday = _isSameDay(date, DateTime.now());
    final dateStr = DateFormat('dd MMM yyyy').format(date);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isToday ? AppTheme.border : AppTheme.primary,
            width: isToday ? 1.0 : 1.5,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.03),
              blurRadius: 4,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: isToday ? Colors.blueGrey.shade600 : AppTheme.primary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: isToday
                          ? Colors.blueGrey.shade700
                          : AppTheme.primary,
                    ),
                  ),
                ),
                if (isToday)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1.5,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.secondary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text(
                      'Today',
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.secondary,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              dateStr,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.bold,
                color: Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: TextStyle(fontSize: 10, color: Colors.blueGrey.shade500),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickImage(
    ImageSource source, {
    CameraDevice preferredCameraDevice = CameraDevice.rear,
  }) async {
    try {
      final XFile? image = await _picker.pickImage(
        source: source,
        preferredCameraDevice: preferredCameraDevice,
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 90,
      );
      if (image != null) {
        final bytes = await image.readAsBytes();
        if (mounted) {
          setState(() {
            _photoBase64 = ImageCompressHelper.compressToBase64(bytes);
          });
        }
      }
    } catch (e) {
      debugPrint('Camera error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: const [
                Icon(Icons.flip_camera_android, color: Colors.white, size: 20),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Direct camera error detected. Opening device camera app with back camera...',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            backgroundColor: const Color(0xFFD97706),
            duration: const Duration(seconds: 4),
          ),
        );

        // Fallback: automatically open device camera chooser so camera still opens after error!
        try {
          final fallback = await _picker.pickImage(
            source: ImageSource.gallery,
            maxWidth: 2048,
            maxHeight: 2048,
            imageQuality: 90,
          );
          if (fallback != null) {
            final bytes = await fallback.readAsBytes();
            if (mounted) {
              setState(() {
                _photoBase64 = ImageCompressHelper.compressToBase64(bytes);
              });
            }
          }
        } catch (fallbackError) {
          debugPrint('Fallback picker error: $fallbackError');
        }
      }
    }
  }

  Future<void> _openCamera() async {
    try {
      final result = await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => const InAppBillCameraScreen(),
          fullscreenDialog: true,
        ),
      );
      if (result != null && mounted) {
        setState(() {
          if (result is List<String> && result.isNotEmpty) {
            _photoBase64 = result.first;
          } else if (result is String && result.isNotEmpty) {
            _photoBase64 = result;
          }
        });
      }
    } catch (e) {
      debugPrint('Camera open error: $e');
      await _pickImage(
        ImageSource.camera,
        preferredCameraDevice: CameraDevice.rear,
      );
    }
  }

  Future<void> _openGallery() async {
    await _pickImage(ImageSource.gallery);
  }

  Future<void> _scanChequePhoto() async {
    if (_isReadingCheque) return;
    setState(() => _isReadingCheque = true);
    try {
      final photo = await captureChequePhoto(context);
      if (photo == null || !mounted) return;
      setState(() {
        _photoBase64 = photo;
        _isReadingCheque = true;
      });
      final result = await ChequeOcrService.extract(photo);
      if (!mounted) return;
      setState(() {
        if (result.chequeNumber != null)
          _chequeNoController.text = result.chequeNumber!;
        if (result.bankName != null)
          _bankNameController.text = result.bankName!;
        if (result.chequeDate != null) _chequeDate = result.chequeDate;
        if (result.amount != null &&
            result.amount! > 0 &&
            _collectedAmountController.text.trim().isEmpty) {
          _collectedAmountController.text = result.amount!.toStringAsFixed(
            result.amount! % 1 == 0 ? 0 : 2,
          );
        }
        _isReadingCheque = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.hasAnyField
                ? 'Cheque details extracted. Verify them before saving.'
                : 'Photo saved. Enter cheque details manually and verify them.',
          ),
          backgroundColor: result.hasAnyField
              ? const Color(0xFF15803D)
              : const Color(0xFFD97706),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isReadingCheque = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not scan cheque photo: $e')),
      );
    } finally {
      if (mounted) setState(() => _isReadingCheque = false);
    }
  }

  Future<void> _submit() async {
    if (_isReadingCheque || _isSaving) return;
    if (!_formKey.currentState!.validate()) return;

    if (_selectedShopId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select a customer / store')),
      );
      return;
    }

    final provider = context.read<CollectionProvider>();
    final shop = provider.getShopById(_selectedShopId!);
    if (shop == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Selected store not found')));
      return;
    }

    final billAmt = _billAmount;
    final collAmt = _collectedAmount;

    if (collAmt <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Collected amount must be greater than zero'),
        ),
      );
      return;
    }

    final billNo = _billNoController.text.trim();
    final existingBill = provider.getBillSummary(
      shop.id,
      billNo,
      businessName: _selectedBusiness,
    );
    final priorCollected = existingBill?.totalCollected ?? 0.0;
    final priorAdjustments = existingBill != null
        ? existingBill.discountAmount + existingBill.advanceAmount
        : 0.0;
    // The invoice's own total is the authority; a larger amount typed into an
    // earlier collection must not raise the cap on this one.
    final effectiveBillTotal = existingBill != null
        ? existingBill.billTotal
        : billAmt;
    final remainingBeforeThis = existingBill != null
        ? existingBill.balanceDue
        : effectiveBillTotal;

    if (existingBill != null && collAmt > (remainingBeforeThis + 0.01)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Collected amount (${CurrencyFormatter.format(collAmt)}) cannot exceed remaining balance of ${CurrencyFormatter.format(remainingBeforeThis)}',
          ),
        ),
      );
      return;
    } else if (existingBill == null && collAmt > billAmt) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Collected amount cannot exceed the total invoice amount',
          ),
        ),
      );
      return;
    }

    final cashCounts = _cashCounts();
    final cashReturnCounts = _cashReturnCounts();
    if (_selectedMode == PaymentMode.cash) {
      final err = validateCashCounterEntry(
        cashAmount: collAmt,
        received: cashCounts,
        returned: cashReturnCounts,
        requireNonEmpty: true,
      );
      if (err != null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(err)));
        return;
      }
    }

    setState(() => _isSaving = true);

    try {
      final newTotalCollected = priorCollected + collAmt;
      final remainingAfter =
          (effectiveBillTotal - priorAdjustments - newTotalCollected) > 0
          ? (effectiveBillTotal - priorAdjustments - newTotalCollected)
          : 0.0;
      final collectionRemarks = <String>[
        if (_remarksController.text.trim().isNotEmpty)
          _remarksController.text.trim(),
        if (_selectedMode == PaymentMode.cheque && _chequeDate != null)
          'Cheque Date: ${DateFormat('dd MMM yyyy').format(_chequeDate!)}',
      ].join(' | ');

      final collection = CollectionModel(
        billingType: existingBill?.billingType ?? BillingType.withGst,
        id: _uuid.v4(),
        businessName: _selectedBusiness,
        shopId: shop.id,
        shopName: shop.name,
        routeId: shop.routeId,
        routeName: shop.routeName,
        billNumber: billNo,
        billAmount: effectiveBillTotal,
        collectedAmount: collAmt,
        balanceRemaining: remainingAfter,
        paymentMode: _selectedMode,
        photoBase64: _selectedMode == PaymentMode.cheque && _photoBase64 != null
            ? _photoBase64
            : (remainingAfter <= 0.50 ? null : _photoBase64),
        chequeNumber: _selectedMode == PaymentMode.cheque
            ? _chequeNoController.text.trim()
            : null,
        bankName: _selectedMode == PaymentMode.cash
            ? null
            : _selectedReceivingBank,
        referenceNumber:
            (_selectedMode == PaymentMode.upi ||
                _selectedMode == PaymentMode.netBanking)
            ? _refNoController.text.trim()
            : null,
        remarks:
            [
              if (collectionRemarks.isNotEmpty) collectionRemarks,
              if (_selectedMode == PaymentMode.cheque &&
                  _bankNameController.text.trim().isNotEmpty)
                'Cheque issuing bank: ${_bankNameController.text.trim()}',
            ].join(' | ').trim().isEmpty
            ? null
            : [
                if (collectionRemarks.isNotEmpty) collectionRemarks,
                if (_selectedMode == PaymentMode.cheque &&
                    _bankNameController.text.trim().isNotEmpty)
                  'Cheque issuing bank: ${_bankNameController.text.trim()}',
              ].join(' | '),
        cashDenominations: _selectedMode == PaymentMode.cash
            ? Map.unmodifiable(cashCounts)
            : null,
        cashReturnedDenominations:
            _selectedMode == PaymentMode.cash && cashReturnCounts.isNotEmpty
            ? Map.unmodifiable(cashReturnCounts)
            : null,
        salesmanName: provider.salesmanName,
        collectedAt: _collectionDate,
        billDate: _billDate,
      );

      await provider.addCollection(collection);

      if (mounted) {
        // 2-Factor Verification: Show Customer Confirmation Receipt
        await PaymentReceiptDialog.show(
          context,
          customerName: shop.name,
          customerMobile: shop.mobileNumber,
          firmName: _selectedBusiness,
          billNo: billNo,
          billTotal: effectiveBillTotal,
          amountCollected: collAmt,
          balanceRemaining: remainingAfter,
          paymentMode: _selectedMode,
          salesmanName: provider.salesmanName,
          collectionDate: _collectionDate,
        );

        if (mounted) {
          Navigator.pop(context, true);
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to save payment record: $e'),
            backgroundColor: AppTheme.balanceDueColor,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final shops = provider.shops;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Record Payment Entry'),
        actions: [
          TextButton.icon(
            key: const ValueKey('open_multi_bill_payment'),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => MultiBillPaymentScreen(
                  initialBusiness: _selectedBusiness,
                  initialShopId: _selectedShopId,
                ),
              ),
            ),
            icon: const Icon(Icons.playlist_add_check),
            label: const Text('Multiple bills'),
          ),
        ],
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: 'Back',
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Follow-up Banner if opened for balance collection
              if (widget.isFollowUp)
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppTheme.chequeColor.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: AppTheme.chequeColor.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.history_outlined,
                        color: AppTheme.chequeColor,
                        size: 20,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Clearing Due Balance: Bill No: ${widget.initialBillNumber ?? ""}',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                            Text(
                              'Remaining Pending Balance: ${CurrencyFormatter.format(widget.initialBalanceDue ?? 0)}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppTheme.chequeColor,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

              // Distributor Entity Selector - High Visibility Dual Firm Cards
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'DISTRIBUTOR FIRM',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 11,
                          letterSpacing: 0.8,
                          color: Colors.blueGrey,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          // PURVA ENTERPRISES CARD
                          Expanded(
                            child: InkWell(
                              onTap: () {
                                setState(() {
                                  _selectedBusiness = 'Purva Enterprises';
                                  _syncReceivingBank();
                                });
                              },
                              borderRadius: BorderRadius.circular(10),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 150),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  color:
                                      _selectedBusiness == 'Purva Enterprises'
                                      ? AppTheme.purvaLight
                                      : Colors.white,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color:
                                        _selectedBusiness == 'Purva Enterprises'
                                        ? AppTheme.purvaPrimary
                                        : AppTheme.border,
                                    width:
                                        _selectedBusiness == 'Purva Enterprises'
                                        ? 2
                                        : 1,
                                  ),
                                  boxShadow:
                                      _selectedBusiness == 'Purva Enterprises'
                                      ? [
                                          BoxShadow(
                                            color: AppTheme.purvaPrimary
                                                .withValues(alpha: 0.12),
                                            blurRadius: 6,
                                            offset: const Offset(0, 2),
                                          ),
                                        ]
                                      : null,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.all(6),
                                          decoration: BoxDecoration(
                                            color:
                                                _selectedBusiness ==
                                                    'Purva Enterprises'
                                                ? AppTheme.purvaPrimary
                                                : Colors.blueGrey.shade100,
                                            borderRadius: BorderRadius.circular(
                                              6,
                                            ),
                                          ),
                                          child: Icon(
                                            Icons.corporate_fare,
                                            size: 16,
                                            color:
                                                _selectedBusiness ==
                                                    'Purva Enterprises'
                                                ? Colors.white
                                                : Colors.blueGrey.shade700,
                                          ),
                                        ),
                                        Icon(
                                          _selectedBusiness ==
                                                  'Purva Enterprises'
                                              ? Icons.check_circle
                                              : Icons.radio_button_unchecked,
                                          size: 18,
                                          color:
                                              _selectedBusiness ==
                                                  'Purva Enterprises'
                                              ? AppTheme.purvaPrimary
                                              : Colors.blueGrey.shade300,
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      'Purva Enterprises',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w800,
                                        color:
                                            _selectedBusiness ==
                                                'Purva Enterprises'
                                            ? AppTheme.purvaText
                                            : const Color(0xFF0F172A),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),

                          // MANAS SALES CARD
                          Expanded(
                            child: InkWell(
                              onTap: () {
                                setState(() {
                                  _selectedBusiness = 'Manas Sales';
                                  _syncReceivingBank();
                                });
                              },
                              borderRadius: BorderRadius.circular(10),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 150),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  color: _selectedBusiness == 'Manas Sales'
                                      ? AppTheme.manasLight
                                      : Colors.white,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: _selectedBusiness == 'Manas Sales'
                                        ? AppTheme.manasPrimary
                                        : AppTheme.border,
                                    width: _selectedBusiness == 'Manas Sales'
                                        ? 2
                                        : 1,
                                  ),
                                  boxShadow: _selectedBusiness == 'Manas Sales'
                                      ? [
                                          BoxShadow(
                                            color: AppTheme.manasPrimary
                                                .withValues(alpha: 0.12),
                                            blurRadius: 6,
                                            offset: const Offset(0, 2),
                                          ),
                                        ]
                                      : null,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.all(6),
                                          decoration: BoxDecoration(
                                            color:
                                                _selectedBusiness ==
                                                    'Manas Sales'
                                                ? AppTheme.manasPrimary
                                                : Colors.blueGrey.shade100,
                                            borderRadius: BorderRadius.circular(
                                              6,
                                            ),
                                          ),
                                          child: Icon(
                                            Icons.storefront,
                                            size: 16,
                                            color:
                                                _selectedBusiness ==
                                                    'Manas Sales'
                                                ? Colors.white
                                                : Colors.blueGrey.shade700,
                                          ),
                                        ),
                                        Icon(
                                          _selectedBusiness == 'Manas Sales'
                                              ? Icons.check_circle
                                              : Icons.radio_button_unchecked,
                                          size: 18,
                                          color:
                                              _selectedBusiness == 'Manas Sales'
                                              ? AppTheme.manasPrimary
                                              : Colors.blueGrey.shade300,
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      'Manas Sales',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w800,
                                        color:
                                            _selectedBusiness == 'Manas Sales'
                                            ? AppTheme.manasText
                                            : const Color(0xFF0F172A),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // Store Selector
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'STORE / CUSTOMER',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 11,
                                letterSpacing: 0.8,
                                color: Colors.blueGrey,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          InkWell(
                            onTap: () async {
                              final newShop = await Navigator.push<ShopModel>(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const AddShopScreen(),
                                ),
                              );
                              if (newShop != null) {
                                setState(() {
                                  _selectedShopId = newShop.id;
                                });
                              }
                            },
                            borderRadius: BorderRadius.circular(6),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: AppTheme.secondary.withValues(
                                  alpha: 0.1,
                                ),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: AppTheme.secondary.withValues(
                                    alpha: 0.3,
                                  ),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: const [
                                  Icon(
                                    Icons.add_business_outlined,
                                    size: 14,
                                    color: AppTheme.secondary,
                                  ),
                                  SizedBox(width: 4),
                                  Text(
                                    'New Store',
                                    style: TextStyle(
                                      color: AppTheme.secondary,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (shops.isEmpty)
                        const Text(
                          'No stores available. Please add a store first.',
                          style: TextStyle(color: AppTheme.balanceDueColor),
                        )
                      else
                        DropdownButtonFormField<String>(
                          key: const ValueKey(
                            'record_collection_shop_dropdown',
                          ),
                          initialValue:
                              shops.any((s) => s.id == _selectedShopId)
                              ? _selectedShopId
                              : null,
                          isExpanded: true,
                          menuMaxHeight: 360,
                          decoration: const InputDecoration(
                            prefixIcon: Icon(
                              Icons.storefront_outlined,
                              size: 20,
                            ),
                            labelText: 'Store Name',
                            hintText: 'Select store (e.g. ATA Kirana)',
                          ),
                          items: shops.map((s) {
                            return DropdownMenuItem<String>(
                              value: s.id,
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      s.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Flexible(
                                    child: Text(
                                      s.routeName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: Colors.blueGrey.shade600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }).toList(),
                          onChanged: (val) {
                            setState(() {
                              _selectedShopId = val;
                            });
                          },
                          validator: (val) =>
                              val == null ? 'Please select a store' : null,
                        ),

                      // If a shop is selected, allow quick bank details / QR share directly on WhatsApp
                      if (_selectedShopId != null) ...[
                        Builder(
                          builder: (context) {
                            final shop = provider.getShopById(_selectedShopId!);
                            return Container(
                              margin: const EdgeInsets.only(top: 8),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      onPressed: () {
                                        FirmDetailsHelper.showQuickShareModal(
                                          context,
                                          defaultFirm: _selectedBusiness,
                                          recipientMobile: shop?.mobileNumber,
                                          recipientName: shop?.name,
                                        );
                                      },
                                      icon: const Icon(
                                        Icons.chat_bubble_outline,
                                        size: 15,
                                        color: Color(0xFF15803D),
                                      ),
                                      label: Text(
                                        shop != null
                                            ? 'Share Bank (${shop.name})'
                                            : 'Share Bank',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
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
                                          horizontal: 10,
                                          vertical: 8,
                                        ),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  OutlinedButton.icon(
                                    onPressed: () => PaymentQrDialog.show(
                                      context,
                                      initialFirm: _selectedBusiness,
                                    ),
                                    icon: const Icon(
                                      Icons.qr_code_2_rounded,
                                      size: 15,
                                      color: AppTheme.primary,
                                    ),
                                    label: const Text(
                                      'Show QR',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: AppTheme.primary,
                                      ),
                                    ),
                                    style: OutlinedButton.styleFrom(
                                      side: const BorderSide(
                                        color: AppTheme.border,
                                      ),
                                      backgroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 8,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ],

                      // If this shop has pending bills, show them so Akash can tap to settle with 1 click!
                      if (_selectedShopId != null) ...[
                        Builder(
                          builder: (context) {
                            final pendingBills = provider.getPendingBills(
                              forShopId: _selectedShopId,
                            );
                            if (pendingBills.isEmpty)
                              return const SizedBox.shrink();
                            return Container(
                              margin: const EdgeInsets.only(top: 12),
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFFBEB),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: const Color(0xFFFDE68A),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Icon(
                                        Icons.pending_actions_outlined,
                                        size: 16,
                                        color: Color(0xFFD97706),
                                      ),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          'Pending Invoices (${pendingBills.length})',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFF92400E),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  ...pendingBills.map((b) {
                                    final isThisSelected =
                                        _billNoController.text
                                            .trim()
                                            .toLowerCase() ==
                                        b.billNumber.trim().toLowerCase();
                                    return Container(
                                      margin: const EdgeInsets.only(bottom: 6),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 8,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isThisSelected
                                            ? const Color(0xFFFEF3C7)
                                            : Colors.white,
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: isThisSelected
                                              ? const Color(0xFFD97706)
                                              : AppTheme.border,
                                          width: isThisSelected ? 1.5 : 1.0,
                                        ),
                                      ),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Row(
                                                  children: [
                                                    Flexible(
                                                      child: Text(
                                                        'Bill #${b.billNumber}',
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: const TextStyle(
                                                          fontSize: 13,
                                                          fontWeight:
                                                              FontWeight.bold,
                                                          color: Color(
                                                            0xFF0F172A,
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                    const SizedBox(width: 6),
                                                    Container(
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                            horizontal: 5,
                                                            vertical: 1,
                                                          ),
                                                      decoration: BoxDecoration(
                                                        color:
                                                            AppTheme.getBusinessLightColor(
                                                              b.businessName,
                                                            ),
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              4,
                                                            ),
                                                        border: Border.all(
                                                          color:
                                                              AppTheme.getBusinessBorderColor(
                                                                b.businessName,
                                                              ),
                                                          width: 0.8,
                                                        ),
                                                      ),
                                                      child: Text(
                                                        b.businessName ==
                                                                'Purva Enterprises'
                                                            ? 'PURVA'
                                                            : (b.businessName ==
                                                                      'Manas Sales'
                                                                  ? 'MANAS'
                                                                  : b.businessName),
                                                        style: TextStyle(
                                                          fontSize: 9,
                                                          color:
                                                              AppTheme.getBusinessTextColor(
                                                                b.businessName,
                                                              ),
                                                          fontWeight:
                                                              FontWeight.w800,
                                                          letterSpacing: 0.3,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                                const SizedBox(height: 2),
                                                Text(
                                                  'Billed: ${CurrencyFormatter.format(b.billTotal)}  •  Paid: ${CurrencyFormatter.format(b.totalCollected)}',
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    color: Colors
                                                        .blueGrey
                                                        .shade600,
                                                  ),
                                                ),
                                                Text(
                                                  'Due Balance: ${CurrencyFormatter.format(b.balanceDue)}',
                                                  style: const TextStyle(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.bold,
                                                    color: AppTheme
                                                        .balanceDueColor,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          ElevatedButton(
                                            style: ElevatedButton.styleFrom(
                                              backgroundColor: isThisSelected
                                                  ? const Color(0xFF0F172A)
                                                  : const Color(0xFFD97706),
                                              foregroundColor: Colors.white,
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 10,
                                                    vertical: 6,
                                                  ),
                                              minimumSize: Size.zero,
                                              tapTargetSize:
                                                  MaterialTapTargetSize
                                                      .shrinkWrap,
                                              elevation: 0,
                                            ),
                                            onPressed: () {
                                              setState(() {
                                                _billNoController.text =
                                                    b.billNumber;
                                                _billAmountController.text = b
                                                    .billTotal
                                                    .toStringAsFixed(0);
                                                _collectedAmountController
                                                    .text = b.balanceDue
                                                    .toStringAsFixed(0);
                                                _selectedBusiness =
                                                    b.businessName;
                                                _billDate = b.billDate;
                                              });
                                            },
                                            child: Text(
                                              isThisSelected
                                                  ? 'Selected'
                                                  : 'Pay Balance',
                                              style: const TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    );
                                  }),
                                ],
                              ),
                            );
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // Date Selection Card: Bill Date & Collection Date (Defaults to Today, customizable)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Row(
                              children: [
                                Icon(
                                  Icons.calendar_month_outlined,
                                  size: 16,
                                  color: AppTheme.primary,
                                ),
                                SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    'DATES',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 11,
                                      letterSpacing: 0.8,
                                      color: Colors.blueGrey,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (!_isSameDay(_billDate, DateTime.now()) ||
                              !_isSameDay(_collectionDate, DateTime.now()))
                            InkWell(
                              onTap: () {
                                setState(() {
                                  _billDate = DateTime.now();
                                  _collectionDate = DateTime.now();
                                });
                              },
                              borderRadius: BorderRadius.circular(4),
                              child: const Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.restart_alt,
                                      size: 13,
                                      color: AppTheme.secondary,
                                    ),
                                    SizedBox(width: 3),
                                    Text(
                                      'Today',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: AppTheme.secondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: _buildDateTile(
                              title: 'Bill Date',
                              subtitle: !_isSameDay(_billDate, DateTime.now())
                                  ? 'Custom date'
                                  : 'Tap to change',
                              date: _billDate,
                              icon: Icons.receipt_long_outlined,
                              onTap: () => _pickDate(isBillDate: true),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _buildDateTile(
                              title: 'Collection Date',
                              subtitle:
                                  !_isSameDay(_collectionDate, DateTime.now())
                                  ? 'Custom date'
                                  : 'Tap to change',
                              date: _collectionDate,
                              icon: Icons.event_available_outlined,
                              onTap: () => _pickDate(isBillDate: false),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // Invoice Details with Partial Payment Computation
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'INVOICE & COLLECTION AMOUNTS',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 11,
                          letterSpacing: 0.8,
                          color: Colors.blueGrey,
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        controller: _billNoController,
                        decoration: const InputDecoration(
                          labelText: 'Invoice / Bill Number *',
                          hintText: 'e.g. PE-4081',
                          prefixIcon: Icon(Icons.receipt_outlined, size: 20),
                        ),
                        onChanged: (val) => setState(() {}),
                        validator: (val) {
                          if (val == null || val.trim().isEmpty) {
                            return 'Please enter invoice number';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 14),

                      // Bill Total Amount
                      TextFormField(
                        controller: _billAmountController,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText: 'Total Bill Amount (₹) *',
                          hintText: 'e.g. 40000',
                          prefixIcon: const Icon(
                            Icons.currency_rupee,
                            size: 18,
                          ),
                          suffixIcon: TextButton(
                            onPressed: () => _applyFullPayment(provider),
                            child: const Text(
                              'Full / Due',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ),
                        onChanged: (val) => setState(() {}),
                        validator: (val) {
                          if (val == null || val.trim().isEmpty) {
                            return 'Please enter total bill amount';
                          }
                          final num = double.tryParse(val.trim());
                          if (num == null || num <= 0) {
                            return 'Enter a valid amount';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 14),

                      // Collected Amount
                      TextFormField(
                        controller: _collectedAmountController,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Collected Amount Today (₹) *',
                          hintText: 'e.g. 10000 or 30000',
                          prefixIcon: Icon(
                            Icons.payments_outlined,
                            color: AppTheme.cashColor,
                            size: 20,
                          ),
                        ),
                        onChanged: (val) => setState(() {}),
                        validator: (val) {
                          if (val == null || val.trim().isEmpty) {
                            return 'Please enter collected amount';
                          }
                          final num = double.tryParse(val.trim());
                          if (num == null || num <= 0) {
                            return 'Enter a valid amount';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 12),

                      // Real-time Balance Status Card
                      Builder(
                        builder: (context) {
                          final existing = _getExistingBill(provider);
                          final priorPaid = existing?.totalCollected ?? 0.0;
                          final effectiveTotal =
                              existing != null &&
                                  existing.billTotal > _billAmount
                              ? existing.billTotal
                              : _billAmount;
                          final currentEntry = _collectedAmount;
                          final totalPaidAfter = priorPaid + currentEntry;
                          final remainingAfter =
                              (effectiveTotal - totalPaidAfter) > 0
                              ? (effectiveTotal - totalPaidAfter)
                              : 0.0;
                          final isPaid100 =
                              effectiveTotal > 0 &&
                              remainingAfter <= 0 &&
                              currentEntry > 0;

                          if (effectiveTotal <= 0 && currentEntry <= 0) {
                            return const SizedBox.shrink();
                          }

                          return Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: isPaid100
                                  ? AppTheme.cashColor.withValues(alpha: 0.08)
                                  : AppTheme.chequeColor.withValues(
                                      alpha: 0.08,
                                    ),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: isPaid100
                                    ? AppTheme.cashColor.withValues(alpha: 0.3)
                                    : AppTheme.chequeColor.withValues(
                                        alpha: 0.3,
                                      ),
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
                                            isPaid100
                                                ? Icons.check_circle_outline
                                                : Icons.pending_outlined,
                                            size: 18,
                                            color: isPaid100
                                                ? AppTheme.cashColor
                                                : AppTheme.chequeColor,
                                          ),
                                          const SizedBox(width: 6),
                                          Flexible(
                                            child: Text(
                                              isPaid100
                                                  ? 'Settled'
                                                  : 'Partial / Pending',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontWeight: FontWeight.w700,
                                                fontSize: 13,
                                                color: isPaid100
                                                    ? AppTheme.cashColor
                                                    : AppTheme.chequeColor,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isPaid100
                                            ? AppTheme.cashColor
                                            : AppTheme.chequeColor,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        isPaid100 ? 'PAID' : 'PENDING',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 11,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const Divider(height: 16),
                                if (priorPaid > 0) ...[
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          'Prior Paid:',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: Colors.blueGrey.shade700,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        CurrencyFormatter.format(priorPaid),
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                ],
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'Collecting:',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: Colors.blueGrey.shade700,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      CurrencyFormatter.format(currentEntry),
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        color: AppTheme.primary,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        isPaid100
                                            ? 'Remaining:'
                                            : 'Balance Due:',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.bold,
                                          color: isPaid100
                                              ? AppTheme.cashColor
                                              : AppTheme.balanceDueColor,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      isPaid100
                                          ? '₹0 (Cleared)'
                                          : CurrencyFormatter.format(
                                              remainingAfter,
                                            ),
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w900,
                                        color: isPaid100
                                            ? AppTheme.cashColor
                                            : AppTheme.balanceDueColor,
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
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // Payment Mode Selection Card
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'PAYMENT METHOD',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 11,
                          letterSpacing: 0.8,
                          color: Colors.blueGrey,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: PaymentMode.values.map((mode) {
                          final isSelected = _selectedMode == mode;
                          Color chipColor;
                          switch (mode) {
                            case PaymentMode.cash:
                              chipColor = AppTheme.cashColor;
                              break;
                            case PaymentMode.upi:
                              chipColor = AppTheme.upiColor;
                              break;
                            case PaymentMode.cheque:
                              chipColor = AppTheme.chequeColor;
                              break;
                            case PaymentMode.netBanking:
                              chipColor = AppTheme.netBankingColor;
                              break;
                          }

                          return ChoiceChip(
                            label: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  mode.icon,
                                  size: 16,
                                  color: isSelected
                                      ? Colors.white
                                      : Colors.blueGrey.shade800,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  mode.label,
                                  style: TextStyle(
                                    fontWeight: isSelected
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: isSelected
                                        ? Colors.white
                                        : Colors.blueGrey.shade900,
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                            selected: isSelected,
                            selectedColor: chipColor,
                            backgroundColor: Colors.grey.shade100,
                            onSelected: (val) {
                              if (val) {
                                setState(() {
                                  if (_selectedMode != mode) {
                                    _clearCashCounterCounts();
                                  }
                                  _selectedMode = mode;
                                  _syncReceivingBank();
                                });
                              }
                            },
                          );
                        }).toList(),
                      ),

                      if (_selectedMode == PaymentMode.cash) ...[
                        const SizedBox(height: 14),
                        CashCounterCard(
                          cardKey: const ValueKey('record_coll_cash_counter'),
                          totalKey: const ValueKey(
                            'record_coll_cash_counter_total',
                          ),
                          fieldKeyPrefix:
                              'record_coll_cash_denomination_count_',
                          returnedFieldKeyPrefix:
                              'record_coll_cash_return_denomination_count_',
                          controllers: _cashCountCtrls,
                          returnedControllers: _cashReturnCtrls,
                          cashAmount: _collectedAmount,
                          targetBillAmount: _billAmount > 0
                              ? _billAmount
                              : null,
                          onChanged: _updateAmountFromCashCounts,
                        ),
                      ],

                      // Receiving bank is used for the debit ledger in Tally.
                      // Keep it separate from the issuing bank printed on a
                      // cheque; the latter is stored in remarks below.
                      if (_selectedMode != PaymentMode.cash) ...[
                        const SizedBox(height: 14),
                        DropdownButtonFormField<String>(
                          value: _selectedReceivingBank,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Receiving bank',
                            prefixIcon: Icon(Icons.account_balance_outlined),
                            border: OutlineInputBorder(),
                          ),
                          items: _receivingBanks()
                              .map(
                                (bank) => DropdownMenuItem(
                                  value: bank,
                                  child: Text(bank),
                                ),
                              )
                              .toList(),
                          onChanged: (bank) =>
                              setState(() => _selectedReceivingBank = bank),
                          validator: (value) => value == null || value.isEmpty
                              ? 'Select the receiving bank'
                              : null,
                        ),
                      ],

                      // Conditional Cheque Fields
                      if (_selectedMode == PaymentMode.cheque) ...[
                        const SizedBox(height: 14),
                        OutlinedButton.icon(
                          onPressed: _isReadingCheque ? null : _scanChequePhoto,
                          icon: _isReadingCheque
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(
                                  Icons.document_scanner_outlined,
                                  size: 18,
                                ),
                          label: Text(
                            _isReadingCheque
                                ? 'Reading cheque…'
                                : (_photoBase64 == null
                                      ? 'Capture cheque photo'
                                      : 'Retake cheque photo'),
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _chequeNoController,
                          decoration: const InputDecoration(
                            labelText: 'Cheque Number *',
                            hintText: 'e.g. 402911',
                            prefixIcon: Icon(Icons.numbers_outlined, size: 20),
                          ),
                          validator: (val) {
                            if (_selectedMode == PaymentMode.cheque &&
                                (val == null || val.trim().isEmpty)) {
                              return 'Please enter cheque number';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _bankNameController,
                          decoration: const InputDecoration(
                            labelText: 'Bank Name *',
                            hintText: 'e.g. HDFC Bank, SBI',
                            prefixIcon: Icon(
                              Icons.account_balance_outlined,
                              size: 20,
                            ),
                          ),
                          validator: (val) {
                            if (_selectedMode == PaymentMode.cheque &&
                                (val == null || val.trim().isEmpty)) {
                              return 'Please enter bank name';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.event_outlined, size: 18),
                          label: Text(
                            _chequeDate == null
                                ? 'Cheque Date (optional)'
                                : DateFormat(
                                    'dd MMM yyyy',
                                  ).format(_chequeDate!),
                          ),
                          onPressed: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: _chequeDate ?? DateTime.now(),
                              firstDate: DateTime(2000),
                              lastDate: DateTime.now().add(
                                const Duration(days: 3650),
                              ),
                            );
                            if (picked != null && mounted) {
                              setState(() => _chequeDate = picked);
                            }
                          },
                        ),
                      ],

                      // UPI / Net Banking Bank & QR Quick Share
                      if (_selectedMode == PaymentMode.upi ||
                          _selectedMode == PaymentMode.netBanking) ...[
                        const SizedBox(height: 12),
                        Builder(
                          builder: (ctx) {
                            final accounts =
                                FirmDetailsHelper.getAccountsForFirm(
                                  _selectedBusiness,
                                );
                            final primaryInfo = accounts.first;
                            final shop = _selectedShopId != null
                                ? provider.getShopById(_selectedShopId!)
                                : null;
                            final isNetBanking =
                                _selectedMode == PaymentMode.netBanking;

                            return Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: isNetBanking
                                    ? const Color(0xFFF0FDF4)
                                    : const Color(0xFFEFF6FF),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: isNetBanking
                                      ? const Color(0xFFBBF7D0)
                                      : const Color(0xFFBFDBFE),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.all(6),
                                        decoration: BoxDecoration(
                                          color:
                                              (isNetBanking
                                                      ? const Color(0xFF16A34A)
                                                      : const Color(0xFF2563EB))
                                                  .withValues(alpha: 0.12),
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                        ),
                                        child: Icon(
                                          isNetBanking
                                              ? Icons.account_balance
                                              : Icons.qr_code_2_rounded,
                                          color: isNetBanking
                                              ? const Color(0xFF16A34A)
                                              : const Color(0xFF2563EB),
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
                                              isNetBanking
                                                  ? '${primaryInfo.shortName} Bank Details (NEFT/RTGS)'
                                                  : '${primaryInfo.shortName} UPI & Bank Accounts',
                                              style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.bold,
                                                color: isNetBanking
                                                    ? const Color(0xFF166534)
                                                    : const Color(0xFF1E3A8A),
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            for (final acc in accounts) ...[
                                              Text(
                                                '${acc.accountType}: A/c ${acc.accountNumber} • IFSC: ${acc.ifscCode}',
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w700,
                                                  color:
                                                      Colors.blueGrey.shade800,
                                                ),
                                              ),
                                              Text(
                                                '${acc.bankName} (${acc.branch}) • UPI: ${acc.upiId}',
                                                style: TextStyle(
                                                  fontSize: 10.5,
                                                  color:
                                                      Colors.blueGrey.shade700,
                                                ),
                                              ),
                                              if (acc != accounts.last)
                                                const SizedBox(height: 4),
                                            ],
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
                                                ? 'Send to ${shop.name}'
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
                                              recipientMobile:
                                                  shop?.mobileNumber,
                                              recipientName: shop?.name,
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
                                          foregroundColor: isNetBanking
                                              ? const Color(0xFF166534)
                                              : AppTheme.primary,
                                          side: BorderSide(
                                            color: isNetBanking
                                                ? const Color(0xFF86EFAC)
                                                : AppTheme.border,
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

                      // Conditional UPI / Netbanking Reference
                      if (_selectedMode == PaymentMode.upi ||
                          _selectedMode == PaymentMode.netBanking) ...[
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: _refNoController,
                          decoration: InputDecoration(
                            labelText: _selectedMode == PaymentMode.upi
                                ? 'UPI UTR / Transaction Reference (Optional)'
                                : 'NEFT / RTGS Reference Number (Optional)',
                            hintText: 'e.g. 308192837192',
                            prefixIcon: const Icon(
                              Icons.tag_outlined,
                              size: 20,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // Document / Photo Proof
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'BILL / RECEIPT PHOTO',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 11,
                                letterSpacing: 0.8,
                                color: Colors.blueGrey,
                              ),
                            ),
                          ),
                          if (_photoBase64 != null)
                            TextButton.icon(
                              icon: const Icon(
                                Icons.delete_outline,
                                size: 16,
                                color: AppTheme.balanceDueColor,
                              ),
                              label: const Text(
                                'Remove',
                                style: TextStyle(
                                  color: AppTheme.balanceDueColor,
                                  fontSize: 12,
                                ),
                              ),
                              onPressed: () =>
                                  setState(() => _photoBase64 = null),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (_photoBase64 == null)
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.grey.shade50,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.grey.shade300),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: ElevatedButton.icon(
                                      icon: const Icon(
                                        Icons.camera_alt_rounded,
                                        size: 18,
                                      ),
                                      label: const Text(
                                        'Open Camera',
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13.5,
                                        ),
                                      ),
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: const Color(
                                          0xFF0F172A,
                                        ),
                                        foregroundColor: Colors.white,
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 13,
                                        ),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                        ),
                                        elevation: 1,
                                      ),
                                      onPressed: _openCamera,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      icon: const Icon(
                                        Icons.photo_library_outlined,
                                        size: 18,
                                      ),
                                      label: const Text(
                                        'From Gallery',
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13.5,
                                        ),
                                      ),
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: AppTheme.primary,
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 13,
                                        ),
                                        side: const BorderSide(
                                          color: AppTheme.primary,
                                          width: 1.2,
                                        ),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                        ),
                                      ),
                                      onPressed: _openGallery,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        )
                      else
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            InkWell(
                              onTap: () {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => FullScreenImageViewer(
                                      imageBase64: _photoBase64!,
                                      title: 'Invoice Photo Preview',
                                      subtitle:
                                          _billNoController.text.isNotEmpty
                                          ? 'Bill No: ${_billNoController.text}'
                                          : null,
                                    ),
                                  ),
                                );
                              },
                              borderRadius: BorderRadius.circular(8),
                              child: Stack(
                                children: [
                                  Builder(
                                    builder: (ctx) {
                                      final bytes =
                                          ImageCompressHelper.safeBase64Decode(
                                            _photoBase64,
                                          );
                                      if (bytes == null) {
                                        return Container(
                                          height: 120,
                                          color: Colors.grey.shade200,
                                          child: const Center(
                                            child: Icon(
                                              Icons.broken_image,
                                              size: 36,
                                              color: Colors.blueGrey,
                                            ),
                                          ),
                                        );
                                      }
                                      return ClipRRect(
                                        borderRadius: BorderRadius.circular(8),
                                        child: Image.memory(
                                          bytes,
                                          height: 160,
                                          width: double.infinity,
                                          fit: BoxFit.cover,
                                        ),
                                      );
                                    },
                                  ),
                                  Positioned(
                                    bottom: 8,
                                    left: 8,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.black.withValues(
                                          alpha: 0.75,
                                        ),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: const [
                                          Icon(
                                            Icons.zoom_in,
                                            size: 14,
                                            color: Colors.white,
                                          ),
                                          SizedBox(width: 4),
                                          Text(
                                            'Tap to Zoom & Verify',
                                            style: TextStyle(
                                              color: Colors.white,
                                              fontSize: 11,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: OutlinedButton.icon(
                                    icon: const Icon(
                                      Icons.camera_alt_outlined,
                                      size: 16,
                                    ),
                                    label: const Text(
                                      'Retake',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    style: OutlinedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 9,
                                      ),
                                      side: BorderSide(
                                        color: Colors.grey.shade400,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                    ),
                                    onPressed: _openCamera,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: OutlinedButton.icon(
                                    icon: const Icon(
                                      Icons.photo_library_outlined,
                                      size: 16,
                                    ),
                                    label: const Text(
                                      'Gallery',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    style: OutlinedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 9,
                                      ),
                                      side: BorderSide(
                                        color: Colors.grey.shade400,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                    ),
                                    onPressed: _openGallery,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // Remarks
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: TextFormField(
                    controller: _remarksController,
                    decoration: const InputDecoration(
                      labelText: 'Collection Notes / Remarks (Optional)',
                      hintText: 'e.g. Balance promised next week',
                      prefixIcon: Icon(Icons.notes_outlined, size: 20),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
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
            child: ElevatedButton.icon(
              icon: _isSaving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        color: Colors.white,
                        strokeWidth: 2,
                      ),
                    )
                  : const Icon(Icons.save_outlined, size: 20),
              label: Text(
                _isSaving ? 'Saving Record...' : 'Confirm & Save Entry',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primary,
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(48),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: _isSaving || _isReadingCheque ? null : _submit,
            ),
          ),
        ),
      ),
    );
  }
}
