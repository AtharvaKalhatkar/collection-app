import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/debit_credit_note.dart';
import '../models/erp_billing_models.dart';
import '../models/order_model.dart';
import '../providers/collection_provider.dart';
import '../services/debit_credit_note_pdf_service.dart';
import '../services/order_catalog_service.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/theme.dart';
import 'tally_creation_chrome.dart';
import 'tally_voucher_widgets.dart';

enum _NoteMode { newVoucher, register }

const List<String> _gstReturnReasons = [
  '01-Sales Return',
  '02-Post Sale Discount',
  '03-Deficiency in services',
  '04-Correction in Invoice',
  '05-Change in POS',
  '06-Finalization of Provisional assessment',
  '07-Others',
];

class _NotePartyOption {
  final String name;
  final String? shopId;
  final String gstin;
  final String subtitle;

  const _NotePartyOption({
    required this.name,
    this.shopId,
    this.gstin = '',
    this.subtitle = '',
  });
}

class _NoteBillOption {
  final String id;
  final String billNumber;
  final DateTime date;
  final double amount;
  final bool isPurchase;
  final List<ErpBillLineItem> items;

  const _NoteBillOption({
    required this.id,
    required this.billNumber,
    required this.date,
    required this.amount,
    required this.isPurchase,
    required this.items,
  });
}

/// Tally Prime style Debit / Credit Note voucher workspace for the Billing ERP.
///
/// Mirrors Tally Prime:
///   Credit Note (Alt+F6) = Sales Return  -> goods come back to us -> stock IN
///   Debit Note  (Alt+F5) = Purchase Return -> goods go to supplier -> stock OUT
///   Original Invoice Details + Type of Ref (Agst Ref / New Ref)
///   Sales / Purchase ledger, GST reason for return, item allocation, narration.
class ErpDebitCreditNotePanel extends StatefulWidget {
  final ValueNotifier<String>? firmNotifier;
  final ValueNotifier<String?>? typeTriggerNotifier;

  const ErpDebitCreditNotePanel({
    super.key,
    this.firmNotifier,
    this.typeTriggerNotifier,
  });

  @override
  State<ErpDebitCreditNotePanel> createState() =>
      _ErpDebitCreditNotePanelState();
}

class _ErpDebitCreditNotePanelState extends State<ErpDebitCreditNotePanel>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  CollectionProvider get _provider => context.read<CollectionProvider>();

  _NoteMode _mode = _NoteMode.newVoucher;
  String _firm = OrderCatalogService.purva;
  bool _isDebit = false;
  DateTime _noteDate = DateTime.now();
  String _ledger = TallyLedgerCatalog.autoLedger;
  String _reason = _gstReturnReasons.first;

  final TextEditingController _dateCtrl = TextEditingController();
  final FocusNode _dateFocus = FocusNode();
  final TextEditingController _partyCtrl = TextEditingController();
  final FocusNode _partyFocus = FocusNode();
  String? _partyId;
  String _partyName = '';

  bool _agstRef = true;
  final TextEditingController _refBillCtrl = TextEditingController();
  final FocusNode _refBillFocus = FocusNode();
  SalesBillModel? _refSalesBill;
  PurchaseBillModel? _refPurchaseBill;

  final List<ErpBillLineItem> _items = [];
  final Set<String> _tickedKeys = {};
  final Map<String, TextEditingController> _qtyCtrs = {};
  final Map<String, FocusNode> _qtyFocus = {};
  final Map<String, int> _originalQty = {};
  final FocusNode _itemSearchFocus = FocusNode();

  final TextEditingController _narrationCtrl = TextEditingController();
  final FocusNode _narrationFocus = FocusNode();

  final FocusNode _firmFocus = FocusNode();
  final FocusNode _refTypeFocus = FocusNode();
  final FocusNode _ledgerFocus = FocusNode();
  final FocusNode _reasonFocus = FocusNode();

  bool _saving = false;
  String? _lastTypeTrigger;

  @override
  void initState() {
    super.initState();
    final initialFirm = widget.firmNotifier?.value;
    if (initialFirm != null && initialFirm.isNotEmpty) {
      _firm = initialFirm;
    }
    _noteDate = _provider.effectiveVoucherDateForFirm(_firm);
    _dateCtrl.text = TallyDateParser.formatDisplay(_noteDate);
    widget.firmNotifier?.addListener(_onExternalFirmChanged);
    widget.typeTriggerNotifier?.addListener(_onExternalTypeTriggered);
    final initialType = widget.typeTriggerNotifier?.value;
    if (initialType != null && initialType.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onExternalTypeTriggered();
      });
    }
  }

  @override
  void dispose() {
    widget.firmNotifier?.removeListener(_onExternalFirmChanged);
    widget.typeTriggerNotifier?.removeListener(_onExternalTypeTriggered);
    _dateCtrl.dispose();
    _dateFocus.dispose();
    _partyCtrl.dispose();
    _partyFocus.dispose();
    _refBillCtrl.dispose();
    _refBillFocus.dispose();
    _itemSearchFocus.dispose();
    _narrationCtrl.dispose();
    _narrationFocus.dispose();
    _firmFocus.dispose();
    _refTypeFocus.dispose();
    _ledgerFocus.dispose();
    _reasonFocus.dispose();
    _clearItems(notify: false);
    super.dispose();
  }

  void _onExternalFirmChanged() {
    final next = widget.firmNotifier?.value;
    if (!mounted || next == null || next == _firm) return;
    setState(() {
      _firm = next;
      _resetVoucherFields();
    });
  }

  void _onExternalTypeTriggered() {
    final raw = widget.typeTriggerNotifier?.value;
    if (!mounted || raw == null || raw.isEmpty || raw == _lastTypeTrigger) {
      return;
    }
    _lastTypeTrigger = raw;
    final type = raw.split('#').first;
    if (type == 'debit') {
      _setVoucherType(true);
    } else if (type == 'credit') {
      _setVoucherType(false);
    }
  }

  List<ErpBillLineItem> get _tickedItems =>
      _items.where((i) => _tickedKeys.contains(i.itemKey)).toList();

  double get _taxable =>
      _tickedItems.fold(0.0, (s, i) => s + i.taxableAmount);
  double get _gstTotal =>
      _tickedItems.fold(0.0, (s, i) => s + i.gstAmount);
  double get _grandTotal => _taxable + _gstTotal;
  int get _totalUnits => _tickedItems.fold(
        0,
        (s, i) => s + (i.isSchemeFree ? 0 : i.totalUnits),
      );

  List<DebitCreditNoteModel> get _registerNotes => (_isDebit
          ? _provider.debitNotes
          : _provider.creditNotes)
      .where((n) => n.firm == _firm)
      .toList()
    ..sort((a, b) => b.noteDate.compareTo(a.noteDate));

  bool _matchesParty(String text, String query) {
    if (query.isEmpty) return true;
    final l = text.toLowerCase();
    return l.contains(query) || MarathiSearchHelper.matches(text, query);
  }

  List<_NotePartyOption> _partyOptions(String raw) {
    final q = raw.trim().toLowerCase();
    final out = <_NotePartyOption>[];
    final seen = <String>{};
    if (_isDebit) {
      for (final p in _provider.allKnownPurchaseParties) {
        if (p.firm.isNotEmpty && p.firm != _firm) continue;
        if (!_matchesParty(p.name, q)) continue;
        final key = p.name.trim().toLowerCase();
        if (key.isEmpty || !seen.add(key)) continue;
        out.add(
          _NotePartyOption(
            name: p.name,
            gstin: p.gstin,
            subtitle: 'Supplier A/c${p.gstin.isNotEmpty ? ' • GSTIN ${p.gstin}' : ''}',
          ),
        );
      }
      for (final b in _provider.purchaseBills) {
        if (b.firm != _firm) continue;
        final key = b.supplierName.trim().toLowerCase();
        if (key.isEmpty || !seen.add(key) || !_matchesParty(b.supplierName, q)) {
          continue;
        }
        out.add(
          _NotePartyOption(
            name: b.supplierName,
            subtitle: 'Supplier A/c (from purchase bills)',
          ),
        );
      }
    } else {
      for (final s in _provider.shops) {
        if (!_matchesParty(s.name, q) &&
            !_matchesParty(s.routeName, q) &&
            !_matchesParty(s.ownerName ?? '', q)) {
          continue;
        }
        final key = s.name.trim().toLowerCase();
        if (key.isEmpty || !seen.add(key)) continue;
        out.add(
          _NotePartyOption(
            name: s.name,
            shopId: s.id,
            subtitle: 'Outlet • ${s.routeName}',
          ),
        );
      }
      for (final b in _provider.salesBills) {
        if (b.firm != _firm) continue;
        final key = b.shopName.trim().toLowerCase();
        if (key.isEmpty || !seen.add(key) || !_matchesParty(b.shopName, q)) {
          continue;
        }
        out.add(
          _NotePartyOption(
            name: b.shopName,
            shopId: b.shopId,
            subtitle: 'Customer A/c (from sales bills)',
          ),
        );
      }
    }
    out.sort((a, b) {
      final an = a.name.toLowerCase();
      final bn = b.name.toLowerCase();
      final ap = q.isNotEmpty && an.startsWith(q) ? 0 : 1;
      final bp = q.isNotEmpty && bn.startsWith(q) ? 0 : 1;
      if (ap != bp) return ap - bp;
      return an.compareTo(bn);
    });
    return out.take(40).toList();
  }

  List<_NoteBillOption> _billOptions(String raw) {
    final q = raw.trim().toLowerCase();
    if (_partyName.trim().isEmpty) return const [];
    final out = <_NoteBillOption>[];
    if (_isDebit) {
      for (final b in _provider.purchaseBills) {
        if (b.firm != _firm || b.supplierName != _partyName) continue;
        if (q.isNotEmpty && !b.billNumber.toLowerCase().contains(q)) continue;
        out.add(
          _NoteBillOption(
            id: b.id,
            billNumber: b.billNumber,
            date: b.purchaseDate,
            amount: b.grandTotal,
            isPurchase: true,
            items: b.items,
          ),
        );
      }
    } else {
      final pendingSalesBillIds = _provider.pendingBills
          .where((pending) => !pending.isPaid && pending.balanceDue > 0.50)
          .map((pending) => pending.id)
          .toSet();
      for (final b in _provider.salesBills) {
        if (b.firm != _firm) continue;
        if (!pendingSalesBillIds.contains(b.pendingBillId)) continue;
        final sameParty = (_partyId != null && _partyId!.isNotEmpty)
            ? b.shopId == _partyId
            : b.shopName == _partyName;
        if (!sameParty) continue;
        if (q.isNotEmpty && !b.billNumber.toLowerCase().contains(q)) continue;
        out.add(
          _NoteBillOption(
            id: b.id,
            billNumber: b.billNumber,
            date: b.billDate,
            amount: b.grandTotal,
            isPurchase: false,
            items: b.items,
          ),
        );
      }
    }
    out.sort((a, b) => b.date.compareTo(a.date));
    return out.take(40).toList();
  }

  void _setVoucherType(bool debit) {
    if (_isDebit == debit) return;
    setState(() {
      _isDebit = debit;
      _ledger = TallyLedgerCatalog.autoLedger;
      _reason = _gstReturnReasons.first;
      _resetVoucherFields(keepDate: true);
    });
  }

  void _resetVoucherFields({bool keepDate = false}) {
    _partyCtrl.clear();
    _partyId = null;
    _partyName = '';
    _refBillCtrl.clear();
    _refSalesBill = null;
    _refPurchaseBill = null;
    _narrationCtrl.clear();
    _agstRef = true;
    if (!keepDate) {
      _noteDate = _provider.effectiveVoucherDateForFirm(_firm);
      _dateCtrl.text = TallyDateParser.formatDisplay(_noteDate);
    }
    _clearItems(notify: false);
  }

  void _clearItems({bool notify = true}) {
    for (final c in _qtyCtrs.values) {
      c.dispose();
    }
    for (final f in _qtyFocus.values) {
      f.dispose();
    }
    _qtyCtrs.clear();
    _qtyFocus.clear();
    _originalQty.clear();
    _tickedKeys.clear();
    _items.clear();
    if (notify && mounted) setState(() {});
  }

  void _onPartySelected(_NotePartyOption opt) {
    setState(() {
      _partyId = opt.shopId;
      _partyName = opt.name;
      _refBillCtrl.clear();
      _refSalesBill = null;
      _refPurchaseBill = null;
      _clearItems(notify: false);
    });
    if (_agstRef) {
      _refBillFocus.requestFocus();
    } else {
      _itemSearchFocus.requestFocus();
    }
  }

  void _onPartyCleared() {
    setState(() {
      _partyId = null;
      _partyName = '';
      _refBillCtrl.clear();
      _refSalesBill = null;
      _refPurchaseBill = null;
      _clearItems(notify: false);
    });
  }

  void _onBillSelected(_NoteBillOption opt) {
    setState(() {
      _refSalesBill = null;
      _refPurchaseBill = null;
      if (opt.isPurchase) {
        for (final b in _provider.purchaseBills) {
          if (b.id == opt.id) {
            _refPurchaseBill = b;
            break;
          }
        }
        if (_refPurchaseBill == null) return;
      } else {
        for (final b in _provider.salesBills) {
          if (b.id == opt.id) {
            _refSalesBill = b;
            break;
          }
        }
        if (_refSalesBill == null) return;
      }
      _agstRef = true;
      _clearItems(notify: false);
      for (final it in opt.items) {
        if (it.isSchemeFree) continue;
        final key = it.itemKey;
        if (_items.any((e) => e.itemKey == key)) continue;
        final units = it.totalUnits;
        _items.add(it.copyWith(cases: 0, units: units));
        _originalQty[key] = units;
        _qtyCtrs[key] = TextEditingController(text: '$units');
        _qtyFocus[key] = FocusNode();
      }
    });
    _itemSearchFocus.requestFocus();
  }

  void _addItem(CatalogProduct product, ProductPackVariant? variant) {
    final resolved = product.resolveVariant(variant);
    final item = ErpBillLineItem(
      productId: product.id,
      productName: product.name,
      variantLabel: variant?.label,
      company: product.company,
      category: product.category,
      subcategory: product.subcategory,
      packing: resolved.packing,
      unit: resolved.defaultUnit,
      unitsPerCase: resolved.unitsPerCase,
      cases: 0,
      units: 1,
      mrp: resolved.mrp,
      rate: resolved.rate,
      gstPercent: resolved.gstPercent,
      hsnCode: resolved.hsnCode,
    );
    if (_items.any((e) => e.itemKey == item.itemKey)) {
      _error('${item.tallyBillDisplayName} is already added.');
      return;
    }
    setState(() {
      _items.add(item);
      _tickedKeys.add(item.itemKey);
      _qtyCtrs[item.itemKey] = TextEditingController(text: '1');
      _qtyFocus[item.itemKey] = FocusNode();
    });
  }

  void _removeItemAt(int index) {
    final key = _items[index].itemKey;
    _qtyCtrs.remove(key)?.dispose();
    _qtyFocus.remove(key)?.dispose();
    _originalQty.remove(key);
    _tickedKeys.remove(key);
    setState(() => _items.removeAt(index));
    _itemSearchFocus.requestFocus();
  }

  void _syncQty(int index) {
    final key = _items[index].itemKey;
    final ctrl = _qtyCtrs[key];
    if (ctrl == null) return;
    final n = (int.tryParse(ctrl.text.trim()) ?? 0).clamp(0, 1000000);
    setState(() {
      _items[index] = _items[index].copyWith(units: n, cases: 0);
    });
  }

  void _applyLedger(String value) {
    final fixed = TallyLedgerCatalog.fixedGstForLedger(value);
    setState(() {
      _ledger = value;
      if (fixed != null) {
        for (var i = 0; i < _items.length; i++) {
          _items[i] = _items[i].copyWith(gstPercent: fixed);
        }
      }
    });
  }

  void _error(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: AppTheme.error),
    );
  }

  Future<void> _accept() async {
    if (_saving) return;
    if (_mode != _NoteMode.newVoucher) return;
    final parsedDate = TallyDateParser.parse(_dateCtrl.text.trim());
    if (parsedDate == null) {
      _error('Enter a valid Voucher Date first.');
      _dateFocus.requestFocus();
      return;
    }
    _noteDate = parsedDate;
    final minAllowed = _provider.minWorkingDateForFirm(_firm);
    if (minAllowed != null &&
        DateTime(parsedDate.year, parsedDate.month, parsedDate.day)
            .isBefore(minAllowed)) {
      _error(
        'Date cannot be earlier than ${TallyDateParser.formatDisplay(minAllowed)} for $_firm.',
      );
      _dateFocus.requestFocus();
      return;
    }
    if (_partyName.trim().isEmpty) {
      _error('Select Party A/c Name (type and choose from the list).');
      _partyFocus.requestFocus();
      return;
    }
    if (_tickedItems.isEmpty) {
      _error('Tick at least one item to return, then Accept.');
      _itemSearchFocus.requestFocus();
      return;
    }
    if (_agstRef) {
      final hasBill = _isDebit ? _refPurchaseBill != null : _refSalesBill != null;
      if (!hasBill) {
        _error(
          'With Ref: select the Original Invoice No., or change Type of Ref to Without Ref.',
        );
        _refBillFocus.requestFocus();
        return;
      }
    }
    for (final it in _tickedItems) {
      if (it.totalUnits <= 0) {
        _error('Qty must be greater than zero for ${it.tallyBillDisplayName}.');
        return;
      }
      final max = _originalQty[it.itemKey];
      if (max != null && it.totalUnits > max) {
        _error(
          '${it.tallyBillDisplayName}: return qty ${it.totalUnits} exceeds original billed qty $max.',
        );
        return;
      }
    }

    final unitsMoved = _totalUnits;
    setState(() => _saving = true);
    try {
      final notes =
          _narrationCtrl.text.trim().isEmpty ? null : _narrationCtrl.text.trim();
      final DebitCreditNoteModel note;
      if (_isDebit) {
        note = await _provider.addDebitNote(
          partyId: _partyId ?? '',
          partyName: _partyName.trim(),
          referencePendingBillId: _refPurchaseBill?.id,
          referenceBillNumber: _refPurchaseBill?.billNumber,
          items: List.unmodifiable(_tickedItems),
          subtotal: _taxable,
          totalGst: _gstTotal,
          roundOff: 0.0,
          grandTotal: _grandTotal,
          notes: notes,
          returnReason: _reason,
          ledger: _ledger,
          noteDate: _noteDate,
          firm: _firm,
        );
      } else {
        note = await _provider.addCreditNote(
          partyId: _partyId ?? '',
          partyName: _partyName.trim(),
          referencePendingBillId: _refSalesBill?.id,
          referenceBillNumber: _refSalesBill?.billNumber,
          items: List.unmodifiable(_tickedItems),
          subtotal: _taxable,
          totalGst: _gstTotal,
          roundOff: 0.0,
          grandTotal: _grandTotal,
          notes: notes,
          returnReason: _reason,
          ledger: _ledger,
          noteDate: _noteDate,
          firm: _firm,
        );
      }
      if (!mounted) return;
      await _provider.lockFirmForwardDateIfNeeded(_firm, note.noteDate);
      if (!mounted) return;
      final label = _isDebit ? 'Debit Note' : 'Credit Note';
      final stockEffect = _isDebit
          ? 'Stock decreased by $unitsMoved UT'
          : 'Stock increased by $unitsMoved UT';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF15803D),
          content: Text('$label ${note.noteNumber} accepted • $stockEffect'),
        ),
      );
      setState(() {
        _saving = false;
        _mode = _NoteMode.newVoucher;
        _resetVoucherFields();
        _reason = _gstReturnReasons.first;
        _ledger = TallyLedgerCatalog.autoLedger;
      });
      _showNotePrintDialog(note);
    } catch (e) {
      setState(() => _saving = false);
      _error('Save failed: $e');
    }
  }

  void _showNotePrintDialog(DebitCreditNoteModel note) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(2),
          side: const BorderSide(color: TallyPalette.navyHeader),
        ),
        child: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                color: TallyPalette.navyHeader,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Text(
                  '${note.isCredit ? 'Credit Note' : 'Debit Note'} ${note.noteNumber} accepted',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w900,
                    color: TallyPalette.focusGold,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Text(
                  'Voucher saved and stock updated. Print the voucher now, or reprint it later from the Register.',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: const Text('Close'),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        DebitCreditNotePdfService.printNote(context, note);
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: TallyPalette.navyHeader,
                        foregroundColor: Colors.white,
                        visualDensity: VisualDensity.compact,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      icon: const Icon(Icons.print_outlined, size: 15),
                      label: const Text(
                        'Print Voucher',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _cancelNote(DebitCreditNoteModel note) async {
    if (note.isCancelled) return;
    final sign = note.isCredit ? '-' : '+';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Cancel ${note.isCredit ? 'Credit' : 'Debit'} Note?',
        ),
        content: Text(
          'Cancel ${note.noteNumber} for ${note.partyName}?\n\n'
          'Stock will be reversed by $sign${note.totalUnits} UT '
          '(${note.isCredit ? 'goods removed from stock' : 'goods added back to stock'}). '
          'The voucher stays in the register marked CANCELLED.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('No'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFB91C1C),
            ),
            child: const Text('Cancel Voucher'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final cancelled = await _provider.cancelDebitCreditNote(note.id);
    if (!mounted) return;
    if (cancelled == null) {
      _error('Could not find that voucher.');
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: const Color(0xFFB91C1C),
        content: Text(
          '${note.noteNumber} cancelled • stock reversed by $sign${note.totalUnits} UT',
        ),
      ),
    );
  }

  Future<void> _deleteNote(DebitCreditNoteModel note) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Delete ${note.isCredit ? 'Credit' : 'Debit'} Note?',
        ),
        content: Text(
          'Permanently delete ${note.noteNumber} for ${note.partyName}?'
          '${note.isCancelled ? "" : " Any posted stock will be reversed."}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF991B1B),
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final deleted = await _provider.deleteDebitCreditNote(note.id);
    if (!mounted || !deleted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: const Color(0xFF991B1B),
        content: Text('${note.noteNumber} deleted permanently.'),
      ),
    );
  }

  TextStyle get _ribbonText => const TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w800,
        color: Colors.white,
      );

  Widget _voucherTypeChip(String label, bool active, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        decoration: BoxDecoration(
          color: active ? TallyPalette.focusGold : Colors.transparent,
          border: Border.all(
            color: active ? TallyPalette.focusGold : Colors.white54,
          ),
          borderRadius: BorderRadius.circular(2),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w900,
            color: active ? const Color(0xFF0F172A) : Colors.white,
          ),
        ),
      ),
    );
  }

  Widget _buildModeBar() {
    final count = _registerNotes.length;
    return Container(
      decoration: BoxDecoration(
        color: TallyPalette.listPanelBg,
        border: Border.all(color: TallyPalette.navyHeader, width: 0.9),
        borderRadius: BorderRadius.circular(2),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SegmentedButton<_NoteMode>(
            style: ButtonStyle(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            segments: [
              const ButtonSegment(
                value: _NoteMode.newVoucher,
                icon: Icon(Icons.edit_note_rounded, size: 15),
                label: Text(
                  'New Voucher',
                  style: TextStyle(fontSize: 11.5),
                ),
              ),
              ButtonSegment(
                value: _NoteMode.register,
                icon: const Icon(Icons.receipt_long_rounded, size: 15),
                label: Text(
                  'Register ($count)',
                  style: const TextStyle(fontSize: 11.5),
                ),
              ),
            ],
            selected: {_mode},
            onSelectionChanged: (s) => setState(() => _mode = s.first),
          ),
          const SizedBox(width: 10),
          _voucherTypeChip(
            'Debit Note (Alt+F5)',
            _isDebit,
            () => _setVoucherType(true),
          ),
          const SizedBox(width: 5),
          _voucherTypeChip(
            'Credit Note (Alt+F6)',
            !_isDebit,
            () => _setVoucherType(false),
          ),
          Text(
            'Type of Ref: With Ref links the Original Invoice • Without Ref stands alone',
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: TallyPalette.navyHeader.withValues(alpha: 0.9),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRibbon() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: const BoxDecoration(
        color: Color(0xFF1D4B8F),
        borderRadius: BorderRadius.vertical(top: Radius.circular(2)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: const Color(0xFFFACC15),
              borderRadius: BorderRadius.circular(2),
            ),
            child: Text(
              _isDebit ? 'Alt+F5 : DEBIT NOTE' : 'Alt+F6 : CREDIT NOTE',
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w900,
                color: Color(0xFF0F172A),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _isDebit
                  ? 'Purchase Return — goods return to supplier (stock OUT)'
                  : 'Sales Return — goods return from customer (stock IN)',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _ribbonText,
            ),
          ),
          const Tooltip(
            message:
                'Keyboard: Alt+F5=Debit Note • Alt+F6=Credit Note • F2=Date • F4=Original Invoice • F5=Party • F6=Item • Ctrl+A=Accept • Alt+D=Delete Row',
            child: Icon(
              Icons.keyboard_outlined,
              size: 16,
              color: Color(0xFFBAE6FD),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            TallyDateParser.formatDisplay(_noteDate),
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: Color(0xFFDBEAFE),
            ),
          ),
          if (_items.isNotEmpty) ...[
            const SizedBox(width: 4),
            TextButton.icon(
              onPressed: () => _clearItems(),
              icon: const Icon(
                Icons.delete_sweep_outlined,
                size: 13,
                color: Color(0xFFFEE2E2),
              ),
              label: const Text(
                'Clear Lines',
                style: TextStyle(fontSize: 10.5, color: Color(0xFFFEE2E2)),
              ),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                minimumSize: Size.zero,
                padding: const EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 3,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildHeaderFields() {
    final refTypeItems = const <bool>[true, false];
    final ledgers = _isDebit
        ? TallyLedgerCatalog.purchaseLedgers
        : TallyLedgerCatalog.salesLedgers;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: const BoxDecoration(
        color: Color(0xFFF1F5F9),
        border: Border(bottom: BorderSide(color: Color(0xFF94A3B8))),
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: 165,
            child: TallyKeyboardDropdown<String>(
              fieldKey: ValueKey('note_firm_$_firm'),
              focusNode: _firmFocus,
              value: _firm,
              items: const ['Purva Enterprises', 'Manas Sales'],
              labelText: 'Billing Firm',
              itemLabel: (v) => v,
              compactAccountingStyle: true,
              onChanged: (v) {
                setState(() {
                  _firm = v;
                  _resetVoucherFields();
                });
                widget.firmNotifier?.value = v;
              },
              onAdvanceFocus: () => _dateFocus.requestFocus(),
            ),
          ),
          SizedBox(
            width: 136,
            child: TallyKeyboardDateField(
              fieldKey: const ValueKey('note_date_field'),
              controller: _dateCtrl,
              focusNode: _dateFocus,
              labelText: 'Voucher Date',
              hintText: 'DD-MM-YYYY',
              allowEmpty: false,
              sharpAccountingStyle: true,
              pickerInitialDate: _noteDate,
              minDate: _provider.minWorkingDateForFirm(_firm),
              onDateChanged: (d) {
                if (d != null) setState(() => _noteDate = d);
              },
              onDateCommitted: (d) =>
                  unawaited(_provider.lockFirmForwardDateIfNeeded(_firm, d)),
              onSubmittedFocus: () => _partyFocus.requestFocus(),
              onPreviousFocus: () => _firmFocus.requestFocus(),
            ),
          ),
          Container(
            width: 128,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: const Color(0xFFCBD5E1)),
              borderRadius: BorderRadius.circular(2),
            ),
            child: const Text(
              'Voucher No: Auto',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: Color(0xFF64748B),
              ),
            ),
          ),
          SizedBox(
            width: 260,
            child: TallyAutoDropdownAutocomplete<_NotePartyOption>(
              fieldKey: const ValueKey('note_party_field'),
              controller: _partyCtrl,
              focusNode: _partyFocus,
              labelText: _isDebit
                  ? 'Party A/c Name (Supplier)'
                  : 'Party A/c Name (Customer)',
              hintText: 'Type outlet / supplier name...',
              dropdownWidth: 340,
              sharpAccountingStyle: true,
              displayStringForOption: (o) => o.name,
              optionsBuilder: _partyOptions,
              onSelected: _onPartySelected,
              onCleared: _onPartyCleared,
              onFocusGained: () {},
              onAdvanceFocus: () {
                if (_agstRef) {
                  _refBillFocus.requestFocus();
                } else {
                  _itemSearchFocus.requestFocus();
                }
              },
              itemBuilder: (ctx, opt, highlighted) => Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      opt.name,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (opt.subtitle.isNotEmpty || opt.gstin.isNotEmpty)
                      Text(
                        [
                          if (opt.subtitle.isNotEmpty) opt.subtitle,
                          if (opt.gstin.isNotEmpty) 'GSTIN: ${opt.gstin}',
                        ].join(' • '),
                        style: const TextStyle(
                          fontSize: 10.5,
                          color: Color(0xFF64748B),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          SizedBox(
            width: 188,
            child: TallyKeyboardDropdown<bool>(
              fieldKey: const ValueKey('note_ref_type_field'),
              focusNode: _refTypeFocus,
              value: _agstRef,
              items: refTypeItems,
              labelText: 'Type of Ref',
              itemLabel: (v) => v ? 'With Ref' : 'Without Ref',
              compactAccountingStyle: true,
              onChanged: (v) {
                setState(() {
                  _agstRef = v;
                  _refBillCtrl.clear();
                  _refSalesBill = null;
                  _refPurchaseBill = null;
                  _clearItems(notify: false);
                });
              },
              onAdvanceFocus: () {
                if (_agstRef) {
                  _refBillFocus.requestFocus();
                } else {
                  _itemSearchFocus.requestFocus();
                }
              },
            ),
          ),
          SizedBox(
            width: 180,
            child: TallyKeyboardDropdown<String>(
              fieldKey: ValueKey('note_ledger_$_ledger'),
              focusNode: _ledgerFocus,
              value: _ledger,
              items: ledgers,
              labelText: _isDebit ? 'Purchase Ledger' : 'Sales Ledger',
              itemLabel: (v) => v,
              compactAccountingStyle: true,
              onChanged: _applyLedger,
              onAdvanceFocus: () {
                if (_agstRef) {
                  _refBillFocus.requestFocus();
                } else {
                  _itemSearchFocus.requestFocus();
                }
              },
            ),
          ),
          if (_agstRef)
            SizedBox(
              width: 268,
              child: TallyAutoDropdownAutocomplete<_NoteBillOption>(
                fieldKey: const ValueKey('note_original_invoice_field'),
                controller: _refBillCtrl,
                focusNode: _refBillFocus,
                labelText: 'Original Invoice No. (Agst Ref)',
                hintText: _partyName.isEmpty
                    ? 'Select Party A/c first...'
                    : 'Type or pick the original bill...',
                dropdownWidth: 400,
                sharpAccountingStyle: true,
                displayStringForOption: (o) => o.billNumber,
                optionsBuilder: _billOptions,
                onSelected: _onBillSelected,
                onFocusGained: () {},
                onAdvanceFocus: () => _itemSearchFocus.requestFocus(),
                onPreviousFocus: () => _partyFocus.requestFocus(),
                itemBuilder: (ctx, opt, highlighted) => Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.receipt_long_outlined,
                        size: 15,
                        color: Color(0xFF1D4B8F),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        opt.billNumber,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        DateFormat('dd-MMM-yy').format(opt.date),
                        style: const TextStyle(
                          fontSize: 10.5,
                          color: Color(0xFF64748B),
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '\u20B9${opt.amount.toStringAsFixed(2)}',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (_agstRef && (_refSalesBill != null || _refPurchaseBill != null))
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFFDCFCE7),
                border: Border.all(color: const Color(0xFF16A34A)),
                borderRadius: BorderRadius.circular(2),
              ),
              child: Text(
                '${_isDebit ? 'Bill' : 'Invoice'} '
                '${_isDebit ? _refPurchaseBill!.billNumber : _refSalesBill!.billNumber} • '
                '${DateFormat('dd-MMM-yy').format(_isDebit ? _refPurchaseBill!.purchaseDate : _refSalesBill!.billDate)} • '
                '\u20B9${(_isDebit ? _refPurchaseBill!.grandTotal : _refSalesBill!.grandTotal).toStringAsFixed(2)}',
                style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF166534),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildStockBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      color: TallyPalette.paperBg,
      child: TallyStockItemAutocompleteBar(
        isSales: !_isDebit,
        preferredFirm: _firm,
        focusNode: _itemSearchFocus,
        refocusOnSelect: true,
        showCatalogPane: false,
        accentLabel: _isDebit
            ? 'Name of Item — Purchase Return (stock out)'
            : 'Name of Item — Sales Return (stock in)',
        onItemSelected: _addItem,
        onEmptyEnter: _items.isEmpty ? null : _accept,
        onPreviousFocus: () {
          if (_agstRef) {
            _refBillFocus.requestFocus();
          } else {
            _partyFocus.requestFocus();
          }
        },
      ),
    );
  }

  Widget _buildItemGrid() {
    if (_items.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.playlist_add_rounded,
                size: 32,
                color: Color(0xFF94A3B8),
              ),
              const SizedBox(height: 6),
              const Text(
                'No items entered',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                  color: AppTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                _agstRef
                    ? 'Pick the Original Invoice above to auto-load all billed items.'
                    : 'Type the stock item name in the bar above.',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
          ),
        ),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.all(8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          headingRowHeight: 32,
          dataRowMinHeight: 42,
          dataRowMaxHeight: 56,
          columnSpacing: 10,
          horizontalMargin: 8,
          border: TableBorder.all(
            color: const Color(0xFFCBD5E1),
            width: 0.7,
          ),
          headingRowColor: WidgetStateProperty.all(TallyPalette.listPanelBg),
          showCheckboxColumn: true,
          onSelectAll: (value) {
            setState(() {
              _tickedKeys.clear();
              if (value == true) {
                _tickedKeys.addAll(_items.map((i) => i.itemKey));
              }
            });
          },
          columns: const [
            DataColumn(
              label: Text(
                '#',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
              ),
            ),
            DataColumn(
              label: Text(
                'Name of Item / Particulars',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
              ),
            ),
            DataColumn(
              label: Text(
                'Orig Qty',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
              ),
            ),
            DataColumn(
              label: Text(
                'Qty (UT)',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
              ),
            ),
            DataColumn(
              label: Text(
                'Rate \u20B9',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
              ),
            ),
            DataColumn(
              label: Text(
                'GST%',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
              ),
            ),
            DataColumn(
              label: Text(
                'Amount \u20B9',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
              ),
            ),
            DataColumn(label: Text('', style: TextStyle(fontSize: 11))),
          ],
          rows: List.generate(_items.length, (idx) {
            final item = _items[idx];
            final key = item.itemKey;
            final qtyCtrl = _qtyCtrs[key];
            final qtyFocus = _qtyFocus[key];
            final max = _originalQty[key];
            final overLimit = max != null && item.totalUnits > max;
            final ticked = _tickedKeys.contains(key);
            if (qtyCtrl == null || qtyFocus == null) {
              return DataRow(
                selected: ticked,
                onSelectChanged: (v) => setState(() {
                  if (v == true) {
                    _tickedKeys.add(key);
                  } else {
                    _tickedKeys.remove(key);
                  }
                }),
                cells: [
                  DataCell(Text('${idx + 1}')),
                  DataCell(Text(item.tallyBillDisplayName)),
                  const DataCell(Text('-')),
                  const DataCell(Text('-')),
                  DataCell(Text(item.rate.toStringAsFixed(2))),
                  DataCell(Text('${item.gstPercent}')),
                  DataCell(Text(item.lineTotal.toStringAsFixed(2))),
                  DataCell(IconButton(
                    icon: const Icon(Icons.close_rounded, size: 15),
                    onPressed: () => _removeItemAt(idx),
                  )),
                ],
              );
            }
            final prev = idx > 0 ? _items[idx - 1].itemKey : null;
            final next =
                idx + 1 < _items.length ? _items[idx + 1].itemKey : null;
            return DataRow(
              selected: ticked,
              color: ticked
                  ? null
                  : WidgetStateProperty.all(const Color(0xFFF8FAFC)),
              onSelectChanged: (v) => setState(() {
                if (v == true) {
                  _tickedKeys.add(key);
                } else {
                  _tickedKeys.remove(key);
                }
              }),
              cells: [
                DataCell(
                  Text('${idx + 1}', style: const TextStyle(fontSize: 11.5)),
                ),
                DataCell(
                  SizedBox(
                    width: 230,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.tallyBillDisplayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                          ),
                        ),
                        Text(
                          '${item.company} • ${item.packing} • HSN ${item.hsnCode}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 10,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                        if (overLimit)
                          const Text(
                            'Return qty exceeds original billed qty',
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFFB91C1C),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                DataCell(
                  Text(
                    max != null ? '$max' : '-',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: overLimit
                          ? const Color(0xFFB91C1C)
                          : const Color(0xFF475569),
                    ),
                  ),
                ),
                DataCell(
                  Opacity(
                    opacity: ticked ? 1.0 : 0.45,
                    child: TallyGridNumField(
                      controller: qtyCtrl,
                      focusNode: qtyFocus,
                      width: 66,
                      warnZero: true,
                      onChanged: () => _syncQty(idx),
                      onAdvance: () => _itemSearchFocus.requestFocus(),
                      onPrevious: () => _itemSearchFocus.requestFocus(),
                      onMoveUp: prev != null && _qtyFocus[prev] != null
                          ? () => _qtyFocus[prev]!.requestFocus()
                          : null,
                      onMoveDown: next != null && _qtyFocus[next] != null
                          ? () => _qtyFocus[next]!.requestFocus()
                          : () => _itemSearchFocus.requestFocus(),
                      onDeleteRow: () => _removeItemAt(idx),
                    ),
                  ),
                ),
                DataCell(
                  Text(
                    item.rate.toStringAsFixed(2),
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ),
                DataCell(
                  Text(
                    item.gstPercent == item.gstPercent.roundToDouble()
                        ? '${item.gstPercent.toInt()}%'
                        : '${item.gstPercent.toStringAsFixed(1)}%',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ),
                DataCell(
                  Text(
                    item.lineTotal.toStringAsFixed(2),
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                DataCell(
                  IconButton(
                    tooltip: 'Delete row',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 15,
                      color: Color(0xFFB91C1C),
                    ),
                    onPressed: () => _removeItemAt(idx),
                  ),
                ),
              ],
            );
          }),
        ),
      ),
    );
  }

  Widget _buildFooter() {
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFFF8FAFC),
        border: Border(top: BorderSide(color: Color(0xFF94A3B8))),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 3),
            child: Row(
              children: [
                const Icon(
                  Icons.fact_check_outlined,
                  size: 14,
                  color: Color(0xFF15803D),
                ),
                const SizedBox(width: 5),
                const Text(
                  'Provide GST Details',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 260,
                  child: TallyKeyboardDropdown<String>(
                    fieldKey: ValueKey('note_reason_$_reason'),
                    focusNode: _reasonFocus,
                    value: _reason,
                    items: _gstReturnReasons,
                    labelText: 'Reason for Return',
                    itemLabel: (v) => v,
                    compactAccountingStyle: true,
                    onChanged: (v) => setState(() => _reason = v),
                    onAdvanceFocus: () => _narrationFocus.requestFocus(),
                  ),
                ),
                const Spacer(),
                if (_tickedItems.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: _isDebit
                          ? const Color(0xFFFEE2E2)
                          : const Color(0xFFDCFCE7),
                      border: Border.all(
                        color: _isDebit
                            ? const Color(0xFFDC2626)
                            : const Color(0xFF16A34A),
                      ),
                      borderRadius: BorderRadius.circular(2),
                    ),
                    child: Text(
                      _isDebit
                          ? 'Stock OUT: -$_totalUnits UT'
                          : 'Stock IN: +$_totalUnits UT',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w900,
                        color: _isDebit
                            ? const Color(0xFF991B1B)
                            : const Color(0xFF166534),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 5),
            child: Row(
              children: [
                const SizedBox(
                  width: 70,
                  child: Text(
                    'Narration',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: TallyPalette.textMuted,
                    ),
                  ),
                ),
                Expanded(
                  child: TextFormField(
                    controller: _narrationCtrl,
                    focusNode: _narrationFocus,
                    style: const TextStyle(fontSize: 12),
                    onFieldSubmitted: (_) => _accept(),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: 'Reason / remarks (optional)',
                      hintStyle: const TextStyle(fontSize: 11.5),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 7,
                      ),
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Container(
            decoration: const BoxDecoration(
              color: TallyPalette.focusGold,
              border: Border(top: BorderSide(color: Color(0xFFB45309))),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              children: [
                _totalCell('Taxable', _taxable),
                const SizedBox(width: 18),
                _totalCell('GST', _gstTotal),
                const SizedBox(width: 18),
                _totalCell('Total', _grandTotal, emphasized: true),
                const SizedBox(width: 18),
                Text(
                  '$_totalUnits UT',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF7C2D12),
                  ),
                ),
                const Spacer(),
                if (_saving)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 14),
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                else
                  ElevatedButton(
                    onPressed: _accept,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: TallyPalette.navyHeader,
                      foregroundColor: Colors.white,
                      visualDensity: VisualDensity.compact,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(2),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 8,
                      ),
                    ),
                    child: Text(
                      'Ctrl+A: Accept ${_isDebit ? 'Debit' : 'Credit'} Note',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _totalCell(String label, double value, {bool emphasized = false}) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w700,
            color: Color(0xFF7C2D12),
          ),
        ),
        Text(
          '\u20B9${value.toStringAsFixed(2)}',
          style: TextStyle(
            fontSize: emphasized ? 13.5 : 12.5,
            fontWeight: FontWeight.w900,
            color: TallyPalette.textDark,
          ),
        ),
      ],
    );
  }

  Widget _buildNewVoucher() {
    return Container(
      decoration: BoxDecoration(
        color: TallyPalette.paperBg,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: const Color(0xFF94A3B8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildRibbon(),
          _buildHeaderFields(),
          _buildStockBar(),
          Expanded(child: _buildItemGrid()),
          _buildFooter(),
        ],
      ),
    );
  }

  Widget _buildRegister() {
    final notes = _registerNotes;
    final activeNotes = notes.where((n) => !n.isCancelled).toList();
    final totalValue =
        activeNotes.fold<double>(0.0, (s, n) => s + n.grandTotal);
    final totalQty = activeNotes.fold<int>(0, (s, n) => s + n.totalUnits);
    return Container(
      decoration: BoxDecoration(
        color: TallyPalette.paperBg,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: const Color(0xFF94A3B8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: const BoxDecoration(
              color: Color(0xFF1D4B8F),
              borderRadius: BorderRadius.vertical(top: Radius.circular(2)),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFACC15),
                    borderRadius: BorderRadius.circular(2),
                  ),
                  child: Text(
                    _isDebit ? 'DEBIT NOTE REGISTER' : 'CREDIT NOTE REGISTER',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _firm,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
                const Spacer(),
                Text(
                  '${activeNotes.length} active • ${notes.length} vouchers • $totalQty UT • \u20B9${totalValue.toStringAsFixed(2)}',
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFDBEAFE),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: notes.isEmpty
                ? Center(
                    child: Text(
                      _isDebit
                          ? 'No debit notes recorded for $_firm yet.'
                          : 'No credit notes recorded for $_firm yet.',
                      style: const TextStyle(
                        fontSize: 12,
                        color: TallyPalette.textMuted,
                      ),
                    ),
                  )
                : SingleChildScrollView(
                    padding: const EdgeInsets.all(8),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        headingRowHeight: 32,
                        dataRowMinHeight: 30,
                        dataRowMaxHeight: 40,
                        columnSpacing: 12,
                        horizontalMargin: 8,
                        border: TableBorder.all(
                          color: const Color(0xFFCBD5E1),
                          width: 0.7,
                        ),
                        headingRowColor:
                            WidgetStateProperty.all(TallyPalette.listPanelBg),
                        columns: const [
                          DataColumn(
                            label: Text(
                              'Date',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          DataColumn(
                            label: Text(
                              'Voucher No.',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          DataColumn(
                            label: Text(
                              'Party A/c Name',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          DataColumn(
                            label: Text(
                              'Original Invoice',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          DataColumn(
                            label: Text(
                              'Reason',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          DataColumn(
                            label: Text(
                              'Qty',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          DataColumn(
                            label: Text(
                              'Taxable \u20B9',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          DataColumn(
                            label: Text(
                              'GST \u20B9',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          DataColumn(
                            label: Text(
                              'Total \u20B9',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          DataColumn(
                            label: Text(
                              'Status',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          DataColumn(
                            label: Text(
                              'Actions',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                        rows: notes
                            .map(
                              (n) => DataRow(
                                color: n.isCancelled
                                    ? WidgetStateProperty.all(
                                        const Color(0xFFF1F5F9),
                                      )
                                    : null,
                                cells: [
                                  DataCell(
                                    Text(
                                      DateFormat('dd-MMM-yy')
                                          .format(n.noteDate),
                                      style: const TextStyle(fontSize: 11),
                                    ),
                                  ),
                                  DataCell(
                                    Text(
                                      n.noteNumber,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        decoration: n.isCancelled
                                            ? TextDecoration.lineThrough
                                            : null,
                                      ),
                                    ),
                                  ),
                                  DataCell(
                                    SizedBox(
                                      width: 180,
                                      child: Text(
                                        n.partyName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 11),
                                      ),
                                    ),
                                  ),
                                  DataCell(
                                    Text(
                                      n.referenceBillNumber ?? '-',
                                      style: const TextStyle(fontSize: 11),
                                    ),
                                  ),
                                  DataCell(
                                    Text(
                                      n.returnReason ?? '-',
                                      style: const TextStyle(fontSize: 10.5),
                                    ),
                                  ),
                                  DataCell(
                                    Text(
                                      '${n.totalUnits}',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  DataCell(
                                    Text(
                                      n.subtotal.toStringAsFixed(2),
                                      style: const TextStyle(fontSize: 11),
                                    ),
                                  ),
                                  DataCell(
                                    Text(
                                      n.totalGst.toStringAsFixed(2),
                                      style: const TextStyle(fontSize: 11),
                                    ),
                                  ),
                                  DataCell(
                                    Text(
                                      n.grandTotal.toStringAsFixed(2),
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                  DataCell(
                                    n.isCancelled
                                        ? const Text(
                                            'CANCELLED',
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w900,
                                              color: Color(0xFFB91C1C),
                                            ),
                                          )
                                        : const Text(
                                            'OPEN',
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w800,
                                              color: Color(0xFF15803D),
                                            ),
                                          ),
                                  ),
                                  DataCell(
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          tooltip: 'Print voucher',
                                          visualDensity: VisualDensity.compact,
                                          onPressed: () =>
                                              DebitCreditNotePdfService
                                                  .printNote(context, n),
                                          icon: const Icon(
                                            Icons.print_outlined,
                                            size: 15,
                                          ),
                                        ),
                                        if (!n.isCancelled)
                                          IconButton(
                                            tooltip:
                                                'Cancel voucher & reverse stock',
                                            visualDensity:
                                                VisualDensity.compact,
                                            onPressed: () => _cancelNote(n),
                                            icon: const Icon(
                                              Icons.cancel_outlined,
                                              size: 15,
                                              color: Color(0xFFB91C1C),
                                            ),
                                          ),
                                        IconButton(
                                          key: ValueKey('delete_note_${n.id}'),
                                          tooltip: 'Delete voucher permanently',
                                          visualDensity: VisualDensity.compact,
                                          onPressed: () => _deleteNote(n),
                                          icon: const Icon(
                                            Icons.delete_outline_rounded,
                                            size: 15,
                                            color: Color(0xFF991B1B),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            )
                            .toList(),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    context.watch<CollectionProvider>();
    return CallbackShortcuts(
      bindings: {
        if (_mode != _NoteMode.register)
          const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false): () {
            if (!_saving) setState(() => _mode = _NoteMode.register);
          },
        const SingleActivator(LogicalKeyboardKey.f2): () =>
            _dateFocus.requestFocus(),
        const SingleActivator(LogicalKeyboardKey.f4): () {
          if (_agstRef) _refBillFocus.requestFocus();
        },
        const SingleActivator(LogicalKeyboardKey.f5): () =>
            _partyFocus.requestFocus(),
        const SingleActivator(LogicalKeyboardKey.f6): () =>
            _itemSearchFocus.requestFocus(),
        const SingleActivator(LogicalKeyboardKey.keyA, control: true): () {
          if (!_saving) _accept();
        },
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): () {
          if (!_saving) _accept();
        },
        const SingleActivator(LogicalKeyboardKey.digit1, alt: true): () =>
            setState(() => _mode = _NoteMode.newVoucher),
        const SingleActivator(LogicalKeyboardKey.digit2, alt: true): () =>
            setState(() => _mode = _NoteMode.register),
        const SingleActivator(LogicalKeyboardKey.keyD, alt: true): () {
          if (_items.isNotEmpty) _removeItemAt(_items.length - 1);
        },
        const SingleActivator(LogicalKeyboardKey.f5, alt: true): () =>
            _setVoucherType(true),
        const SingleActivator(LogicalKeyboardKey.f6, alt: true): () =>
            _setVoucherType(false),
      },
      child: FocusScope(
        autofocus: true,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(5, 3, 5, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildModeBar(),
              const SizedBox(height: 4),
              Expanded(
                child: IndexedStack(
                  index: _mode.index,
                  children: [
                    _buildNewVoucher(),
                    _buildRegister(),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
