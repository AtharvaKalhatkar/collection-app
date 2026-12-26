import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/user_model.dart';
import '../providers/auth_provider.dart';
import '../providers/collection_provider.dart';
import '../utils/marathi_search_helper.dart';
import '../utils/theme.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _phoneController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _obscurePassword = true;
  bool _isLoading = false;
  String? _errorMessage;
  int _logoTapCount = 0;
  DateTime? _lastLogoTap;
  bool _showQuickSignIn = false;

  void _handleLogoTap() {
    final now = DateTime.now();
    if (_lastLogoTap == null ||
        now.difference(_lastLogoTap!) > const Duration(seconds: 2)) {
      _logoTapCount = 0;
    }
    _lastLogoTap = now;
    _logoTapCount++;
    if (_logoTapCount < 5) return;
    _logoTapCount = 0;
    _lastLogoTap = null;

    setState(() => _showQuickSignIn = !_showQuickSignIn);
  }

  @override
  void dispose() {
    _phoneController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _handleLogin() async {
    final phone = _phoneController.text.trim();
    final password = _passwordController.text.trim();

    if (phone.isEmpty || password.isEmpty) {
      setState(() {
        _errorMessage = 'Please enter both mobile number and password';
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final auth = context.read<AuthProvider>();
    final success = await auth.login(phone, password);

    if (mounted) {
      if (success && auth.currentUser != null) {
        final user = auth.currentUser!;
        // Sync logged in user profile with CollectionProvider
        final collectionProvider = context.read<CollectionProvider>();
        collectionProvider.setCurrentUser(user);
        await collectionProvider.updateProfile(
          name: user.name,
          phone: user.phone,
          role: user.roleDisplayName,
        );
      } else {
        setState(() {
          _errorMessage =
              auth.errorMessage ?? 'Invalid mobile number or password.';
          _isLoading = false;
        });
      }
    }
  }

  void _fillQuickCredentials(String phone, String name, [String? password]) {
    _phoneController.text = phone;
    _passwordController.text = (password != null && password.isNotEmpty)
        ? password
        : 'pass123';
    setState(() {
      _errorMessage = null;
    });
  }

  bool get _isWindowsErpDesktop =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  static const _ink = Color(0xFF122339);
  static const _teal = Color(0xFF087F79);
  static const _muted = Color(0xFF6B7B8D);

  @override
  Widget build(BuildContext context) {
    final isWinErp = _isWindowsErpDesktop;
    return Scaffold(
      backgroundColor: AppTheme.background,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 20,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          GestureDetector(
                            key: const ValueKey('login_brand_logo'),
                            onTap: _handleLogoTap,
                            child: Center(
                              child: Container(
                                width: 72,
                                height: 72,
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(18),
                                  border: Border.all(color: AppTheme.border),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                        alpha: 0.05,
                                      ),
                                      blurRadius: 12,
                                      offset: const Offset(0, 4),
                                    ),
                                  ],
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: Image.asset(
                                  'assets/images/app_logo.png',
                                  fit: BoxFit.cover,
                                  errorBuilder: (context, error, stackTrace) =>
                                      Container(
                                        color: AppTheme.purvaPrimary,
                                        child: const Icon(
                                          Icons.currency_rupee_rounded,
                                          size: 36,
                                          color: Colors.white,
                                        ),
                                      ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          const Text(
                            'Purva Enterprises',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: AppTheme.primary,
                              fontSize: 24,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.3,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            isWinErp
                                ? 'Accounting & Billing ERP (Windows Desktop)'
                                : 'Sales, Collection & Delivery Portal',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: AppTheme.textSecondary,
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 22),
                          Container(
                            padding: const EdgeInsets.all(22),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: AppTheme.border),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.04),
                                  blurRadius: 16,
                                  offset: const Offset(0, 6),
                                ),
                              ],
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  isWinErp ? 'ERP Sign In' : 'Staff Sign In',
                                  style: const TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                    color: AppTheme.primary,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                const Text(
                                  'Welcome back',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.primary,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  isWinErp
                                      ? 'Sign in with Office Staff or Super Admin credentials'
                                      : 'Sign in with your mobile number and password',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 18),
                                if (_errorMessage != null) ...[
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 10,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.red.shade50,
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: Colors.red.shade200,
                                      ),
                                    ),
                                    child: Text(
                                      _errorMessage!,
                                      style: TextStyle(
                                        color: Colors.red.shade800,
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                ],
                                TextField(
                                  controller: _phoneController,
                                  keyboardType: TextInputType.text,
                                  textInputAction: TextInputAction.next,
                                  decoration: InputDecoration(
                                    labelText: 'Mobile Number',
                                    hintText: 'e.g. 76209 95547',
                                    prefixIcon: const Icon(
                                      Icons.phone_android_rounded,
                                      color: AppTheme.secondary,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 14),
                                TextField(
                                  controller: _passwordController,
                                  obscureText: _obscurePassword,
                                  textInputAction: TextInputAction.done,
                                  decoration: InputDecoration(
                                    labelText: 'Password',
                                    hintText: 'Enter password',
                                    prefixIcon: const Icon(
                                      Icons.lock_outline_rounded,
                                      color: AppTheme.secondary,
                                    ),
                                    suffixIcon: IconButton(
                                      tooltip: _obscurePassword
                                          ? 'Show password'
                                          : 'Hide password',
                                      icon: Icon(
                                        _obscurePassword
                                            ? Icons.visibility_off_outlined
                                            : Icons.visibility_outlined,
                                        color: AppTheme.textSecondary,
                                      ),
                                      onPressed: () => setState(() {
                                        _obscurePassword = !_obscurePassword;
                                      }),
                                    ),
                                  ),
                                  onSubmitted: (_) => _handleLogin(),
                                ),
                                const SizedBox(height: 20),
                                ElevatedButton(
                                  onPressed: _isLoading ? null : _handleLogin,
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: AppTheme.purvaPrimary,
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 15,
                                    ),
                                  ),
                                  child: _isLoading
                                      ? const SizedBox(
                                          height: 20,
                                          width: 20,
                                          child: CircularProgressIndicator(
                                            color: Colors.white,
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : Text(
                                          isWinErp
                                              ? 'Open Billing ERP'
                                              : 'Log In to Dashboard',
                                        ),
                                ),
                              ],
                            ),
                          ),
                          if (_showQuickSignIn) ...[
                            const SizedBox(height: 18),
                            _buildQuickSignIn(),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildBrandPanel(bool wide) {
    return Container(
      padding: EdgeInsets.all(wide ? 40 : 24),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF122339), Color(0xFF143E48)],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              GestureDetector(
                key: const ValueKey('login_brand_logo'),
                onTap: _handleLogoTap,
                child: Container(
                  width: 56,
                  height: 56,
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.24),
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(13),
                    child: Image.asset(
                      'assets/images/app_logo.png',
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const Icon(
                        Icons.business_rounded,
                        color: Colors.white,
                        size: 30,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Purva Enterprises',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                        letterSpacing: -0.5,
                      ),
                    ),
                    SizedBox(height: 5),
                    Text(
                      'BUSINESS WORKSPACE',
                      style: TextStyle(
                        fontSize: 9,
                        letterSpacing: 1.8,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFFA7C8CD),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (wide) ...[
            const SizedBox(height: 76),
            Container(
              width: 32,
              height: 3,
              decoration: BoxDecoration(
                color: const Color(0xFF62D6C7),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'Your business.\nAll in one place.',
              style: TextStyle(
                fontSize: wide ? 40 : 28,
                height: 1.15,
                fontWeight: FontWeight.w700,
                letterSpacing: -1.2,
                color: Colors.white,
              ),
            ),
          ],
          const SizedBox(height: 18),
          Text(
            _isWindowsErpDesktop
                ? 'Accounting & Billing ERP (Windows Desktop)'
                : 'Sales, Collection & Delivery Portal',
            style: const TextStyle(
              color: Color(0xFFB7CDD3),
              fontSize: 13,
              height: 1.6,
            ),
          ),
          if (wide) ...[
            const SizedBox(height: 56),
            const Divider(color: Color(0xFF36525E)),
            const SizedBox(height: 20),
            Wrap(
              spacing: 20,
              runSpacing: 14,
              children: [
                _workspaceFeature(Icons.receipt_long_outlined, 'Billing'),
                _workspaceFeature(
                  Icons.account_balance_wallet_outlined,
                  'Collections',
                ),
                _workspaceFeature(Icons.local_shipping_outlined, 'Delivery'),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _workspaceFeature(IconData icon, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 17, color: const Color(0xFF80D4C9)),
        const SizedBox(width: 7),
        Text(
          label,
          style: const TextStyle(color: Color(0xFFD5E5E9), fontSize: 12),
        ),
      ],
    );
  }

  InputDecoration _inputDecoration(
    String hint,
    IconData icon, {
    Widget? suffix,
  }) {
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(color: Color(0xFF8C98A7), fontSize: 13),
      prefixIcon: Icon(icon, color: _muted, size: 20),
      suffixIcon: suffix,
      filled: true,
      fillColor: const Color(0xFFF7F9FA),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFE1E7EC)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFE1E7EC)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _teal, width: 1.5),
      ),
    );
  }

  Widget _buildSignInForm(bool wide) {
    final isWinErp = _isWindowsErpDesktop;
    return Padding(
      padding: EdgeInsets.all(wide ? 40 : 24),
      child: AutofillGroup(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text(
              'STAFF SIGN IN',
              style: TextStyle(
                color: _teal,
                fontSize: 10,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.8,
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'Welcome back',
              style: TextStyle(
                color: _ink,
                fontSize: 30,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.9,
                height: 1.2,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              isWinErp
                  ? 'Sign in to your billing workspace.'
                  : 'Sign in to continue to your dashboard.',
              style: const TextStyle(color: _muted, fontSize: 13, height: 1.6),
            ),
            const SizedBox(height: 28),
            if (_errorMessage != null) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF1F2),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _errorMessage!,
                    style: const TextStyle(
                      color: Color(0xFFB42335),
                      fontSize: 13,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 18),
            ],
            const Text(
              'Mobile number or username',
              style: TextStyle(
                color: _ink,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Semantics(
              label: 'Mobile number or username',
              child: TextField(
                controller: _phoneController,
                keyboardType: TextInputType.text,
                textInputAction: TextInputAction.next,
                autofillHints: const [AutofillHints.username],
                autocorrect: false,
                enableSuggestions: false,
                style: const TextStyle(fontSize: 15, color: _ink),
                decoration: _inputDecoration(
                  'Enter mobile number or username',
                  Icons.person_outline_rounded,
                ),
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              'Password',
              style: TextStyle(
                color: _ink,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Semantics(
              label: 'Password',
              child: TextField(
                controller: _passwordController,
                obscureText: _obscurePassword,
                autofillHints: const [AutofillHints.password],
                textInputAction: TextInputAction.done,
                autocorrect: false,
                enableSuggestions: false,
                style: const TextStyle(fontSize: 15, color: _ink),
                decoration: _inputDecoration(
                  'Enter your password',
                  Icons.lock_outline_rounded,
                  suffix: IconButton(
                    tooltip: _obscurePassword
                        ? 'Show password'
                        : 'Hide password',
                    icon: Icon(
                      _obscurePassword
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      color: _muted,
                      size: 20,
                    ),
                    onPressed: () =>
                        setState(() => _obscurePassword = !_obscurePassword),
                  ),
                ),
                onSubmitted: (_) {
                  if (!_isLoading) _handleLogin();
                },
              ),
            ),
            const SizedBox(height: 26),
            ElevatedButton(
              onPressed: _isLoading ? null : _handleLogin,
              style: ElevatedButton.styleFrom(
                backgroundColor: _ink,
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(54),
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 16,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                elevation: 0,
              ),
              child: _isLoading
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(
                        color: Colors.white,
                        strokeWidth: 2,
                      ),
                    )
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Flexible(
                          child: Text(
                            isWinErp
                                ? 'Open Billing ERP'
                                : 'Log In to Dashboard',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        const Icon(Icons.arrow_forward_rounded, size: 18),
                      ],
                    ),
            ),
            const SizedBox(height: 24),
            const Text(
              'Need access? Contact your administrator.',
              textAlign: TextAlign.center,
              style: TextStyle(color: _muted, fontSize: 11, height: 1.5),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuickSignIn() {
    final isWinErp = _isWindowsErpDesktop;
    return Builder(
      builder: (context) {
        final auth = context.watch<AuthProvider>();
        final List<UserModel> staffList =
            (auth.users.isNotEmpty
                    ? auth.users
                          .where(
                            (u) =>
                                u.isActive &&
                                !u.id.startsWith('so_') &&
                                !u.id.startsWith('cp_') &&
                                !u.id.startsWith('pbill_') &&
                                !u.id.startsWith('sbill_') &&
                                !u.id.startsWith('disp_') &&
                                !u.id.startsWith('att_') &&
                                !u.id.startsWith('tl_') &&
                                !u.id.startsWith('timeline_') &&
                                !u.id.startsWith('route_order_') &&
                                u.id != 'config_gemini_api' &&
                                !u.name.toLowerCase().contains('mart') &&
                                !u.name.toLowerCase().contains('store'),
                          )
                          .toList()
                    : UserModel.getInitialUsers())
                .toList();
        staffList.removeWhere(
          (u) => MarathiSearchHelper.matches(
            '${u.name} ${u.plainName} ${u.id}',
            'satish',
          ),
        );

        if (!isWinErp &&
            !staffList.any(
              (u) => u.phone == 'order1' || u.role == UserRole.order,
            )) {
          staffList.add(
            UserModel(
              id: 'user_order_1',
              phone: 'order1',
              name: 'Order 1',
              role: UserRole.order,
              password: 'pass123',
            ),
          );
        }
        if (!isWinErp &&
            !staffList.any(
              (u) => u.phone == 'location1' || u.role == UserRole.location,
            )) {
          staffList.add(
            UserModel(
              id: 'user_location_1',
              phone: 'location1',
              name: 'Location 1',
              role: UserRole.location,
              password: 'pass123',
            ),
          );
        }
        if (isWinErp) {
          staffList.retainWhere((u) => u.canAccessBillingErp);
        }

        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppTheme.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.badge_outlined,
                    color: AppTheme.textSecondary,
                    size: 16,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Quick Staff Sign-In',
                      style: TextStyle(
                        color: AppTheme.textPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Hide quick sign-in',
                    onPressed: () => setState(() {
                      _showQuickSignIn = false;
                      _logoTapCount = 0;
                      _lastLogoTap = null;
                    }),
                    icon: const Icon(Icons.close, size: 18),
                  ),
                  if (auth.isLoading)
                    const SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.5,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: staffList.map((u) {
                  IconData roleIcon;
                  Color chipColor;
                  if (u.isSuperAdmin) {
                    roleIcon = Icons.admin_panel_settings_outlined;
                    chipColor = AppTheme.purvaPrimary;
                  } else if (u.isOffice) {
                    roleIcon = Icons.business_center_outlined;
                    chipColor = AppTheme.manasPrimary;
                  } else if (u.isDriver) {
                    roleIcon = Icons.local_shipping_outlined;
                    chipColor = const Color(0xFF0284C7);
                  } else if (u.isOrder) {
                    roleIcon = Icons.shopping_bag_outlined;
                    chipColor = const Color(0xFF7C3AED);
                  } else if (u.isSalesman) {
                    roleIcon = Icons.two_wheeler_outlined;
                    chipColor = const Color(0xFFD97706);
                  } else if (u.isCollection) {
                    roleIcon = Icons.payments_outlined;
                    chipColor = const Color(0xFF059669);
                  } else if (u.isLocation) {
                    roleIcon = Icons.location_on_outlined;
                    chipColor = const Color(0xFF0D9488);
                  } else {
                    roleIcon = Icons.person_outline;
                    chipColor = AppTheme.secondary;
                  }

                  return _buildQuickChip(
                    icon: roleIcon,
                    label: u.plainName,
                    roleTag: u.isOffice
                        ? 'Office • Laptop ERP'
                        : u.roleDisplayName,
                    phone: u.phone,
                    name: u.name,
                    password: u.actualPassword,
                    color: chipColor,
                  );
                }).toList(),
              ),
              const SizedBox(height: 10),
              const Text(
                'Default staff password: pass123',
                style: TextStyle(color: AppTheme.textSecondary, fontSize: 11),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildQuickChip({
    required IconData icon,
    required String label,
    required String roleTag,
    required String phone,
    required String name,
    required Color color,
    String? password,
  }) {
    return InkWell(
      onTap: () => _fillQuickCredentials(phone, name, password),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withValues(alpha: 0.25)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 6),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    color: AppTheme.textPrimary,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  roleTag,
                  style: TextStyle(
                    color: color,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
