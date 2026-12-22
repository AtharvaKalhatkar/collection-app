import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../models/user_model.dart';
import '../providers/collection_provider.dart';
import '../providers/auth_provider.dart';
import '../utils/confirm_delete_helper.dart';
import '../utils/currency_formatter.dart';
import '../utils/firm_details.dart';
import '../utils/theme.dart';
import '../widgets/payment_qr_dialog.dart';
import '../widgets/offline_storage_backup_dialog.dart';
import 'statement_screen.dart';
import 'cash_handover_screen.dart';
import 'user_management_screen.dart';
import 'live_staff_locations_screen.dart';
import 'admin_products_screen.dart';
import 'order_dashboard_screen.dart';
import 'all_orders_screen.dart';
import '../widgets/assign_routes_dialog.dart';
import '../widgets/whatsapp_official_setup_dialog.dart';
import '../services/bill_ocr_service.dart';
import '../services/sms_gateway_service.dart';
import '../services/whatsapp_cloud_service.dart';
import '../services/whatsapp_free_service.dart';

class ProfileScreen extends StatelessWidget {
  final VoidCallback? onBackToOverview;

  const ProfileScreen({super.key, this.onBackToOverview});

  void _showEditProfileDialog(
    BuildContext context,
    CollectionProvider provider,
  ) {
    final nameCtrl = TextEditingController(text: provider.salesmanName);
    final phoneCtrl = TextEditingController(text: provider.salesmanPhone);
    final roleCtrl = TextEditingController(text: provider.salesmanRole);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 20,
          bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Edit Officer Profile',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(ctx),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              controller: nameCtrl,
              decoration: InputDecoration(
                labelText: 'Officer Name',
                hintText: 'e.g. Akash',
                prefixIcon: const Icon(Icons.person_outline),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: phoneCtrl,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(
                labelText: 'Mobile Number',
                hintText: 'e.g. 9822012345',
                prefixIcon: const Icon(Icons.phone_outlined),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: roleCtrl,
              decoration: InputDecoration(
                labelText: 'Designation / Role',
                hintText: 'e.g. Collection & Sales Executive',
                prefixIcon: const Icon(Icons.badge_outlined),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
            const SizedBox(height: 20),
            ElevatedButton(
              onPressed: () async {
                await provider.updateProfile(
                  name: nameCtrl.text,
                  phone: phoneCtrl.text,
                  role: roleCtrl.text,
                );
                if (ctx.mounted) {
                  Navigator.pop(ctx);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Row(
                        children: [
                          Icon(
                            Icons.check_circle_outline,
                            color: Colors.white,
                            size: 18,
                          ),
                          SizedBox(width: 8),
                          Text('Profile updated successfully!'),
                        ],
                      ),
                      backgroundColor: Color(0xFF10B981),
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                }
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primary,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: const Text(
                'Save Changes',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmClearTransactions(
    BuildContext context,
    CollectionProvider provider,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Row(
          children: [
            Icon(
              Icons.cleaning_services_outlined,
              color: AppTheme.balanceDueColor,
            ),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Clear Transactions?',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        content: const Text(
          'Removes all bills, orders, collections, dispatches, and cash handovers across synced devices. Routes, Outlets, Products, Stock, and Staff are kept.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.balanceDueColor,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Clear & Start Fresh',
              style: TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true && context.mounted) {
      await provider.resetTransactions();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Transactions cleared! Routes and Outlets preserved.',
            ),
            backgroundColor: Color(0xFF10B981),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  void _showManageEmployeesDialog(
    BuildContext context,
    CollectionProvider provider,
  ) {
    final newEmployeeCtrl = TextEditingController();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final employees = provider.employees;
            return Padding(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                top: 16,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Row(
                          children: [
                            Icon(
                              Icons.badge_outlined,
                              color: Color(0xFF10B981),
                              size: 22,
                            ),
                            SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Manage Staff',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(
                    constraints: const BoxConstraints(maxHeight: 180),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppTheme.border),
                    ),
                    child: employees.isEmpty
                        ? const Center(
                            child: Padding(
                              padding: EdgeInsets.all(16.0),
                              child: Text('No employees added yet.'),
                            ),
                          )
                        : ListView.separated(
                            shrinkWrap: true,
                            itemCount: employees.length,
                            separatorBuilder: (context, index) =>
                                const Divider(height: 1),
                            itemBuilder: (_, idx) {
                              final e = employees[idx];
                              return ListTile(
                                dense: true,
                                leading: const Icon(
                                  Icons.person_outline,
                                  size: 20,
                                  color: Color(0xFF10B981),
                                ),
                                title: Text(
                                  e,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13.5,
                                  ),
                                ),
                                trailing: IconButton(
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    size: 18,
                                    color: Colors.redAccent,
                                  ),
                                  tooltip: 'Delete Employee',
                                  onPressed: () async {
                                    final ok = await confirmDeleteAction(
                                      ctx,
                                      title: 'Delete Employee?',
                                      message:
                                          'Remove "$e" from saved employees?',
                                    );
                                    if (!ok) return;
                                    await provider.deleteEmployee(e);
                                    setModalState(() {});
                                  },
                                ),
                              );
                            },
                          ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: newEmployeeCtrl,
                          textCapitalization: TextCapitalization.words,
                          decoration: InputDecoration(
                            labelText: 'New Employee Name',
                            hintText: 'e.g. Ramesh',
                            isDense: true,
                            prefixIcon: const Icon(
                              Icons.person_add_outlined,
                              size: 18,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton.icon(
                        icon: const Icon(Icons.add, size: 16),
                        label: const Text('Add'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF10B981),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        onPressed: () async {
                          final text = newEmployeeCtrl.text.trim();
                          if (text.isNotEmpty) {
                            await provider.addEmployee(text);
                            newEmployeeCtrl.clear();
                            setModalState(() {});
                          }
                        },
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _showGeminiKeyDialog(BuildContext context) async {
    final currentKey = await BillOcrService.getApiKey() ?? '';
    final ctrl = TextEditingController(text: currentKey);

    if (!context.mounted) return;

    showDialog(
      context: context,
      builder: (dlgCtx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: const Row(
            children: [
              Icon(Icons.auto_awesome, color: Color(0xFF8B5CF6), size: 22),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'AI Bill Scanner',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Auto-reads invoice #, date, amount, and party names from bill photos.',
                style: TextStyle(fontSize: 12.5, color: Colors.blueGrey),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: ctrl,
                decoration: InputDecoration(
                  labelText: 'Gemini API Key',
                  hintText: 'AIzaSy...',
                  prefixIcon: const Icon(Icons.key),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Synced automatically across all logins & devices via Supabase cloud.',
                style: TextStyle(
                  fontSize: 11,
                  color: Colors.green.shade700,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () async {
                final cloudKey = await BillOcrService.syncFromCloud();
                if (cloudKey != null && cloudKey.isNotEmpty) {
                  ctrl.text = cloudKey;
                  setDlgState(() {});
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Synced key from cloud!')),
                    );
                  }
                }
              },
              child: const Text('Pull Cloud Key'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dlgCtx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF8B5CF6),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              onPressed: () async {
                final newKey = ctrl.text.trim();
                await BillOcrService.saveApiKey(newKey);
                if (dlgCtx.mounted) {
                  Navigator.pop(dlgCtx);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Gemini API key saved & synced across all logins!',
                      ),
                      backgroundColor: Colors.green,
                    ),
                  );
                }
              },
              child: const Text(
                'Save & Cloud Sync',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final todayCollections = provider.getFilteredCollections();
    final totalCollected = todayCollections.fold<double>(
      0.0,
      (sum, c) => sum + c.collectedAmount,
    );
    final totalBills = todayCollections.length;
    final totalPendingDue = provider.pendingBills
        .where((b) => !b.isPaid)
        .fold<double>(0.0, (sum, b) => sum + b.balanceDue);
    final totalRoutes = provider.routes.length;
    final totalShops = provider.shops.length;

    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        title: const Text('My Profile'),
        leading: onBackToOverview != null || Navigator.canPop(context)
            ? IconButton(
                icon: const Icon(Icons.arrow_back),
                tooltip: 'Back to Overview',
                onPressed: () {
                  if (Navigator.canPop(context)) {
                    Navigator.pop(context);
                  } else if (onBackToOverview != null) {
                    onBackToOverview!();
                  }
                },
              )
            : null,
        backgroundColor: Colors.white,
        foregroundColor: AppTheme.primary,
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            tooltip: 'Edit Profile',
            onPressed: () => _showEditProfileDialog(context, provider),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 1. Officer Profile Header Card (Editable)
            _buildProfileHeaderCard(context, provider),

            const SizedBox(height: 16),

            // 2. Field Activity & Performance Overview
            _buildPerformanceStats(
              totalCollected: totalCollected,
              totalBills: totalBills,
              totalPendingDue: totalPendingDue,
              totalRoutes: totalRoutes,
              totalShops: totalShops,
            ),

            const SizedBox(height: 16),

            // 3. Quick Payment Tools Hub (QR & Bank details sharing)
            _buildPaymentHubCard(context),

            const SizedBox(height: 16),

            // 4. Reports & Diagnostic Tools
            _buildToolsCard(context, provider),

            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Widget _buildProfileHeaderCard(
    BuildContext context,
    CollectionProvider provider,
  ) {
    final auth = context.watch<AuthProvider>();
    final currentUser = auth.currentUser;

    final displayName = currentUser?.name ?? provider.salesmanName;
    final displayPhone = currentUser?.phone ?? provider.salesmanPhone;
    final displayRole =
        currentUser?.roleDisplayName ??
        (provider.salesmanRole.isNotEmpty
            ? provider.salesmanRole
            : 'Collection Executive');

    final initials = displayName.trim().isNotEmpty
        ? displayName.trim().substring(0, 1).toUpperCase()
        : 'A';

    Color roleBadgeColor = const Color(0xFFD97706);
    if (currentUser?.isSuperAdmin == true) {
      roleBadgeColor = const Color(0xFF3B82F6);
    } else if (currentUser?.isOffice == true) {
      roleBadgeColor = const Color(0xFF10B981);
    }

    return Container(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF1E293B), Color(0xFF0F172A)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 30,
                backgroundColor: roleBadgeColor,
                child: Text(
                  initials,
                  style: const TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          displayName,
                          style: const TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                            letterSpacing: 0.2,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: roleBadgeColor.withValues(alpha: 0.25),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: roleBadgeColor.withValues(alpha: 0.6),
                            ),
                          ),
                          child: Text(
                            displayRole,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: roleBadgeColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        const Icon(
                          Icons.phone,
                          size: 12,
                          color: Color(0xFF10B981),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          displayPhone,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: Colors.blueGrey.shade200,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                style: IconButton.styleFrom(
                  backgroundColor: Colors.white.withValues(alpha: 0.1),
                ),
                icon: const Icon(Icons.edit, size: 16, color: Colors.white),
                tooltip: 'Edit Profile Details',
                onPressed: () => _showEditProfileDialog(context, provider),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(color: Colors.white12, height: 1),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _buildMiniStatus(
                  icon: Icons.check_circle_rounded,
                  label: 'Status',
                  value: 'Active',
                  color: const Color(0xFF10B981),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _buildMiniStatus(
                  icon: Icons.alt_route_rounded,
                  label: 'Routes',
                  value: '${provider.routes.length} Routes',
                  color: AppTheme.secondary,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _buildMiniStatus(
                  icon: Icons.storefront_rounded,
                  label: 'Outlets',
                  value: '${provider.shops.length} Outlets',
                  color: const Color(0xFFF59E0B),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMiniStatus({
    required IconData icon,
    required String label,
    required String value,
    required Color color,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 10,
            color: Colors.blueGrey.shade400,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 2),
        Row(
          children: [
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildPerformanceStats({
    required double totalCollected,
    required int totalBills,
    required double totalPendingDue,
    required int totalRoutes,
    required int totalShops,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.border),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: const [
              Text(
                'ACTIVITY SUMMARY',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: Colors.blueGrey,
                  letterSpacing: 0.8,
                ),
              ),
              Icon(Icons.insights, size: 16, color: Colors.blueGrey),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _buildMetricTile(
                  label: 'Collected Today',
                  value: CurrencyFormatter.format(totalCollected),
                  icon: Icons.currency_rupee,
                  color: const Color(0xFF10B981),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildMetricTile(
                  label: 'Receipts',
                  value: '$totalBills',
                  icon: Icons.receipt_long_outlined,
                  color: AppTheme.secondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _buildMetricTile(
            label: 'Pending Due',
            value: CurrencyFormatter.format(totalPendingDue),
            icon: Icons.pending_actions_outlined,
            color: AppTheme.chequeColor,
          ),
        ],
      ),
    );
  }

  Widget _buildMetricTile({
    required String label,
    required String value,
    required IconData icon,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.15)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, color: color, size: 18),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.blueGrey.shade700,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    value,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: color,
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

  Widget _buildPaymentHubCard(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.border),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: const [
              Text(
                'PAYMENT TOOLS',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: Colors.blueGrey,
                  letterSpacing: 0.8,
                ),
              ),
              Icon(Icons.payment_outlined, size: 16, color: Colors.blueGrey),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () {
                    FirmDetailsHelper.showQuickShareModal(context);
                  },
                  icon: const Icon(Icons.send_rounded, size: 16),
                  label: const Text(
                    'Send Bank Info',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF10B981),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () {
                    PaymentQrDialog.show(context);
                  },
                  icon: const Icon(Icons.qr_code_2_rounded, size: 16),
                  label: const Text(
                    'Scan QR Code',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.primary,
                    side: const BorderSide(color: AppTheme.primary),
                    padding: const EdgeInsets.symmetric(vertical: 12),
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
    );
  }

  Widget _buildToolsCard(BuildContext context, CollectionProvider provider) {
    final auth = context.watch<AuthProvider>();
    final currentUser = auth.currentUser;

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.border),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: const [
              Text(
                'DATA & SETTINGS',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: Colors.blueGrey,
                  letterSpacing: 0.8,
                ),
              ),
              Icon(Icons.settings_outlined, size: 16, color: Colors.blueGrey),
            ],
          ),
          const SizedBox(height: 8),

          // 1. Staff & Role Management (Super Admin & Office)
          if (currentUser == null ||
              currentUser.isSuperAdmin ||
              currentUser.isOffice) ...[
            Material(
              color: Colors.transparent,
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppTheme.purvaLight,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.manage_accounts_rounded,
                    color: AppTheme.purvaPrimary,
                    size: 20,
                  ),
                ),
                title: const Text(
                  'Staff & Role Management',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                ),
                trailing: const Icon(
                  Icons.chevron_right,
                  size: 20,
                  color: AppTheme.textSecondary,
                ),
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const UserManagementScreen(),
                    ),
                  );
                },
              ),
            ),
            const Divider(height: 1),
            Material(
              color: Colors.transparent,
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppTheme.manasLight,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.share_location_outlined,
                    color: AppTheme.manasPrimary,
                    size: 20,
                  ),
                ),
                title: const Text(
                  'Live Staff Tracking',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                ),
                trailing: const Icon(
                  Icons.chevron_right,
                  size: 20,
                  color: AppTheme.textSecondary,
                ),
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const LiveStaffLocationsScreen(),
                    ),
                  );
                },
              ),
            ),
            const Divider(height: 1),
          ],

          if (currentUser?.isSuperAdmin == true) ...[
            Material(
              color: Colors.transparent,
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF3C7),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.inventory_2_outlined,
                    color: Color(0xFFD97706),
                    size: 20,
                  ),
                ),
                title: Text(
                  'Products & Schemes (${provider.customProducts.length})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                  ),
                ),
                trailing: const Icon(
                  Icons.chevron_right,
                  size: 20,
                  color: AppTheme.textSecondary,
                ),
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const AdminProductsScreen(),
                    ),
                  );
                },
              ),
            ),
            const Divider(height: 1),
          ],

          // Book Store Orders & All Booked Orders (Super Admin, Office, Sales & Collection, Sales)
          if (currentUser == null || currentUser.canAccessOrders) ...[
            Material(
              color: Colors.transparent,
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppTheme.purvaLight,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.shopping_bag_outlined,
                    color: AppTheme.purvaPrimary,
                    size: 20,
                  ),
                ),
                title: const Text(
                  'Book Orders',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                ),
                trailing: const Icon(
                  Icons.chevron_right,
                  size: 20,
                  color: AppTheme.textSecondary,
                ),
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const OrderDashboardScreen(),
                    ),
                  );
                },
              ),
            ),
            const Divider(height: 1),
            if (currentUser?.isOrder != true) ...[
              Material(
                color: Colors.transparent,
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppTheme.purvaLight,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(
                      Icons.receipt_long_outlined,
                      color: AppTheme.purvaPrimary,
                      size: 20,
                    ),
                  ),
                  title: const Text(
                    'All Booked Orders',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13.5,
                    ),
                  ),
                  trailing: const Icon(
                    Icons.chevron_right,
                    size: 20,
                    color: AppTheme.textSecondary,
                  ),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const AllOrdersScreen(),
                      ),
                    );
                  },
                ),
              ),
              const Divider(height: 1),
            ],
          ],

          // Route assignment (Super Admin, Office, and designated Akash account)
          if (currentUser?.canAssignRoutes == true) ...[
            Material(
              color: Colors.transparent,
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppTheme.manasLight,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.alt_route_rounded,
                    color: AppTheme.manasPrimary,
                    size: 20,
                  ),
                ),
                title: const Text(
                  'Assign Routes',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                ),
                trailing: const Icon(
                  Icons.chevron_right,
                  size: 20,
                  color: AppTheme.textSecondary,
                ),
                onTap: () => AssignRoutesDialog.show(context),
              ),
            ),
            const Divider(height: 1),
            Material(
              color: Colors.transparent,
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFCCFBF1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.add_location_alt_outlined,
                    color: Color(0xFF0D9488),
                    size: 20,
                  ),
                ),
                title: const Text(
                  'Location Login Outlets',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                ),
                trailing: const Icon(
                  Icons.chevron_right,
                  size: 20,
                  color: AppTheme.textSecondary,
                ),
                onTap: () => AssignRoutesDialog.show(
                  context,
                  initialRole: UserRole.location,
                ),
              ),
            ),
            const Divider(height: 1),
          ],

          // 2. Collection Statement & Ledger
          Material(
            color: Colors.transparent,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppTheme.secondary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.description_outlined,
                  color: AppTheme.secondary,
                  size: 20,
                ),
              ),
              title: const Text(
                'Statement & Ledger',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
              ),
              trailing: const Icon(
                Icons.chevron_right,
                size: 20,
                color: AppTheme.textSecondary,
              ),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const StatementScreen()),
                );
              },
            ),
          ),
          const Divider(height: 1),

          // Cash Handover & Denominations Counter
          Material(
            color: Colors.transparent,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppTheme.manasLight,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.payments_rounded,
                  color: AppTheme.manasPrimary,
                  size: 20,
                ),
              ),
              title: Text(
                (currentUser?.isCollection == true ||
                        currentUser?.isDriver == true)
                    ? 'Submit Report'
                    : 'Staff Reports',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
              ),
              trailing: const Icon(
                Icons.chevron_right,
                size: 20,
                color: AppTheme.textSecondary,
              ),
              onTap: () {
                final isField =
                    currentUser != null &&
                    !currentUser.isSuperAdmin &&
                    !currentUser.isOffice &&
                    !currentUser.isAkashUser;
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => CashHandoverScreen(
                      initialDate: provider.selectedDate,
                      initialBusiness: provider.filterBusiness,
                      initialStaffName: isField ? currentUser.plainName : null,
                      isSubmitReportFlow: isField,
                    ),
                  ),
                );
              },
            ),
          ),
          const Divider(height: 1),

          if (currentUser?.isCollection != true) ...[
            // Manage Employees / Staff
            Material(
              color: Colors.transparent,
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppTheme.manasLight,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.people_alt_outlined,
                    color: AppTheme.manasPrimary,
                    size: 20,
                  ),
                ),
                title: Text(
                  'Manage Employees (${provider.employees.length})',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                  ),
                ),
                trailing: const Icon(
                  Icons.chevron_right,
                  size: 20,
                  color: AppTheme.textSecondary,
                ),
                onTap: () => _showManageEmployeesDialog(context, provider),
              ),
            ),
            const Divider(height: 1),

            // Cloud AI Bill Scanner (Gemini API Key)
            Material(
              color: Colors.transparent,
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF8B5CF6).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.auto_awesome,
                    color: Color(0xFF8B5CF6),
                    size: 20,
                  ),
                ),
                title: const Text(
                  'AI Bill Scanner',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                ),
                trailing: const Icon(
                  Icons.chevron_right,
                  size: 20,
                  color: AppTheme.textSecondary,
                ),
                onTap: () => _showGeminiKeyDialog(context),
              ),
            ),
            const Divider(height: 1),
          ],

          if (currentUser?.isSuperAdmin == true ||
              currentUser?.isOffice == true) ...[
            StatefulBuilder(
              builder: (tileCtx, setTileState) => Material(
                color: Colors.transparent,
                child: ListTile(
                  key: const ValueKey('profile_whatsapp_official_tile'),
                  contentPadding: EdgeInsets.zero,
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF25D366).withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(
                      Icons.verified_outlined,
                      color: Color(0xFF15803D),
                      size: 20,
                    ),
                  ),
                  title: const Text(
                    'Auto-Receipt (WhatsApp / Free Bot / SMS)',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                  ),
                  subtitle: FutureBuilder<(WhatsAppOfficialConfig, FreeWhatsAppConfig, SmsGatewayConfig)>(
                    future: Future.wait([
                      WhatsAppCloudService.instance.loadConfig(syncCloud: false),
                      WhatsAppFreeService.instance.loadConfig(syncCloud: false),
                      SmsGatewayService.instance.loadConfig(),
                    ]).then(
                      (res) => (
                        res[0] as WhatsAppOfficialConfig,
                        res[1] as FreeWhatsAppConfig,
                        res[2] as SmsGatewayConfig,
                      ),
                    ),
                    builder: (_, snap) {
                      final wa = snap.data?.$1;
                      final freeWa = snap.data?.$2;
                      final sms = snap.data?.$3;
                      final active = <String>[
                        if (wa != null && wa.enabled && wa.isConfigured)
                          'Official WA',
                        if (freeWa != null &&
                            freeWa.enabled &&
                            freeWa.isConfigured)
                          'Free WA Bot',
                        if (sms != null && sms.enabled) 'Office SMS',
                      ];
                      final label = active.isNotEmpty
                          ? 'Active • ${active.join(" + ")}'
                          : 'Official WhatsApp, Free WA Bot or Office SMS';
                      return Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: active.isNotEmpty
                              ? const Color(0xFF15803D)
                              : Colors.blueGrey.shade600,
                        ),
                      );
                    },
                  ),
                  trailing: const Icon(
                    Icons.chevron_right,
                    size: 20,
                    color: AppTheme.textSecondary,
                  ),
                  onTap: () async {
                    await WhatsAppOfficialSetupDialog.show(context);
                    if (tileCtx.mounted) setTileState(() {});
                  },
                ),
              ),
            ),
            const Divider(height: 1),
          ],

          // 3. Offline Storage & Auto-Backup
          Material(
            color: Colors.transparent,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF0F766E).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.folder_copy_outlined,
                  color: Color(0xFF0F766E),
                  size: 20,
                ),
              ),
              title: Text(
                provider.isDesktopVaultActive
                    ? 'PC Backup & Bill Folders'
                    : 'Offline Backup & Restore',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 13.5,
                ),
              ),
              subtitle: Text(
                provider.isDesktopVaultActive
                    ? (provider.desktopBackupRootDirectoryPath ??
                          'Auto-saving bills & daily backups')
                    : 'Export or restore .json backup',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11),
              ),
              trailing: const Icon(
                Icons.chevron_right,
                size: 20,
                color: AppTheme.textSecondary,
              ),
              onTap: () => OfflineStorageBackupDialog.show(context),
            ),
          ),
          const Divider(height: 1),

          // 4. Automated Cloud Backup (Runs every 4 days)
          Material(
            color: Colors.transparent,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppTheme.manasLight,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.cloud_sync_rounded,
                  color: AppTheme.manasPrimary,
                  size: 20,
                ),
              ),
              title: const Text(
                'Cloud Backup',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
              ),
              subtitle: Text(
                provider.lastBackupTime != null
                    ? 'Last: ${DateFormat('dd MMM, hh:mm a').format(provider.lastBackupTime!)}'
                    : 'Auto-backup active',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11),
              ),
              trailing: ElevatedButton(
                onPressed: () async {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Creating backup snapshot...'),
                    ),
                  );
                  final ok = await provider.triggerManualBackup();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          ok
                              ? (provider.isDesktopVaultActive
                                    ? 'Backup saved to PC & synced!'
                                    : 'Backup completed & verified in cloud!')
                              : 'Backup failed. Check network.',
                        ),
                        backgroundColor: ok
                            ? Colors.green.shade700
                            : Colors.red.shade700,
                      ),
                    );
                  }
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.manasPrimary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  minimumSize: const Size(0, 32),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                child: const Text(
                  'Backup Now',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
          const Divider(height: 1),

          // 4. Start Fresh / Clear Transactions
          if (currentUser == null || currentUser.isSuperAdmin) ...[
            Material(
              color: Colors.transparent,
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppTheme.balanceDueColor.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.cleaning_services_outlined,
                    color: AppTheme.balanceDueColor,
                    size: 20,
                  ),
                ),
                title: const Text(
                  'Clear Transactions',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                    color: AppTheme.balanceDueColor,
                  ),
                ),
                trailing: const Icon(
                  Icons.chevron_right,
                  size: 20,
                  color: AppTheme.textSecondary,
                ),
                onTap: () => _confirmClearTransactions(context, provider),
              ),
            ),
            const Divider(height: 1),
          ],

          // 5. Staff Log Out
          Material(
            color: Colors.transparent,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.red.shade50,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.logout_rounded,
                  color: AppTheme.balanceDueColor,
                  size: 20,
                ),
              ),
              title: const Text(
                'Log Out',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 13.5,
                  color: AppTheme.balanceDueColor,
                ),
              ),
              trailing: const Icon(
                Icons.chevron_right,
                size: 20,
                color: Colors.grey,
              ),
              onTap: () {
                showDialog(
                  context: context,
                  builder: (dCtx) => AlertDialog(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    title: const Text('Log Out?'),
                    content: const Text(
                      'Are you sure you want to log out of your staff account?',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dCtx),
                        child: const Text('Cancel'),
                      ),
                      ElevatedButton(
                        onPressed: () {
                          Navigator.pop(dCtx);
                          auth.logout();
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.balanceDueColor,
                          foregroundColor: Colors.white,
                        ),
                        child: const Text('Log Out'),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),

          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  'App Version',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: Colors.blueGrey.shade600),
                ),
              ),
              const SizedBox(width: 8),
              const Flexible(
                child: Text(
                  'v1.0.0',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: Colors.blueGrey,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Storage Engine',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: Colors.blueGrey.shade600),
                ),
              ),
              const SizedBox(width: 8),
              const Flexible(
                child: Text(
                  'Offline + Cloud Sync',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF10B981),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
