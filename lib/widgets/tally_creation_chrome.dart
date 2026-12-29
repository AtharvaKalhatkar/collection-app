import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'desktop_keyboard_workspace.dart';

import '../utils/marathi_search_helper.dart';

/// Authentic Tally Prime Silver visual palette used across Creation/Alteration screens.
class TallyPalette {
  TallyPalette._();

  static const Color navyHeader = Color(0xFF1D4B8F);
  static const Color subHeaderIce = Color(0xFFBBD7F0);
  static const Color paperBg = Color(0xFFFAFAFC);
  static const Color focusGold = Color(0xFFF6CF7D);
  static const Color focusGoldSoft = Color(0xFFFEF3C7);
  static const Color listPanelBg = Color(0xFFDDEAF7);
  static const Color listPanelHeader = Color(0xFF2B6EB5);
  static const Color fKeyPanelBg = Color(0xFFE9F2FB);
  static const Color borderSlate = Color(0xFFCBD5E1);
  static const Color textDark = Color(0xFF0F172A);
  static const Color textMuted = Color(0xFF475569);
}

class TallySelectionOption {
  final String label;
  final String? value;
  final String? subtitle;
  final bool isPrimaryMarker;

  const TallySelectionOption({
    required this.label,
    this.value,
    this.subtitle,
    this.isPrimaryMarker = false,
  });

  String get effectiveValue => value ?? label;
}

class TallySelectionListSpec {
  final String title;
  final List<TallySelectionOption> options;
  final String selectedValue;
  final ValueChanged<String> onSelected;
  final VoidCallback? onCreateNew;
  final String createLabel;
  final String? filterHint;

  const TallySelectionListSpec({
    required this.title,
    required this.options,
    required this.selectedValue,
    required this.onSelected,
    this.onCreateNew,
    this.createLabel = 'Create',
    this.filterHint,
  });
}

class TallyFKeyAction {
  final Key? buttonKey;
  final String keyCode;
  final String label;
  final VoidCallback? onPressed;
  final bool enabled;
  final bool highlighted;

  const TallyFKeyAction({
    this.buttonKey,
    required this.keyCode,
    required this.label,
    this.onPressed,
    this.enabled = true,
    this.highlighted = false,
  });
}

/// Shared Tally Prime Silver Creation / Alteration shell mirroring the classic
/// 3-pane desktop layout (Form + Contextual Selection List Panel + Right F-Key Rail)
/// while gracefully stacking on compact mobile viewports.
class TallyPrimeCreationShell extends StatefulWidget {
  static const double wideBreakpoint = 900.0;

  final String title;
  final String firmLabel;
  final Key? firmToggleKey;
  final VoidCallback? onToggleFirm;
  final VoidCallback onQuit;
  final VoidCallback onAccept;
  final VoidCallback? onDelete;
  final Key? acceptButtonKey;
  final Key? deleteButtonKey;
  final FocusNode? acceptFocusNode;
  final String acceptLabel;
  final bool isSaving;
  final TallySelectionListSpec? selectionPanel;
  final List<TallyFKeyAction> sideActions;
  final Widget? topHeaderFields;
  final Widget leftColumn;
  final Widget rightColumn;
  final Widget? bottomStrip;
  final Widget? extraBottomNotice;
  final Widget? wideRightFallback;

  const TallyPrimeCreationShell({
    super.key,
    required this.title,
    required this.firmLabel,
    this.firmToggleKey,
    this.onToggleFirm,
    required this.onQuit,
    required this.onAccept,
    this.onDelete,
    this.acceptButtonKey,
    this.deleteButtonKey,
    this.acceptFocusNode,
    this.acceptLabel = 'A: Accept',
    this.isSaving = false,
    this.selectionPanel,
    this.sideActions = const [],
    this.topHeaderFields,
    required this.leftColumn,
    required this.rightColumn,
    this.bottomStrip,
    this.extraBottomNotice,
    this.wideRightFallback,
  });

  @override
  State<TallyPrimeCreationShell> createState() =>
      _TallyPrimeCreationShellState();
}

class _TallyPrimeCreationShellState extends State<TallyPrimeCreationShell> {
  bool _confirmingQuit = false;
  Future<void> _requestQuit() async {
    if (widget.isSaving || _confirmingQuit) return;
    _confirmingQuit = true;
    try {
      if (await confirmKeyboardDiscard(context) && mounted && !widget.isSaving) {
        widget.onQuit();
      }
    } finally {
      _confirmingQuit = false;
    }
  }
  Widget _buildTopMenuBar(bool isWide) {
    final topMenus = isWide
        ? const ['K: Company', 'Y: Data', 'Z: Exchange']
        : const ['K: Firm'];
    final rightMenus = isWide
        ? const ['O: Import', 'E: Export', 'M: Share', 'P: Print', 'F1: Help']
        : const ['F1: Help'];

    return Container(
      color: TallyPalette.navyHeader,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      child: Row(
        children: [
          const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Purva & Manas',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                  color: Colors.white,
                  height: 1.0,
                ),
              ),
              Text(
                'BILLING ERP',
                style: TextStyle(
                  fontSize: 7.5,
                  letterSpacing: 1.1,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF93C5FD),
                ),
              ),
            ],
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 3,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final m in topMenus)
                    InkWell(
                      onTap: m.startsWith('K:') ? widget.onToggleFirm : null,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 2,
                        ),
                        child: Text(
                          m,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(3),
            ),
            child: const Text(
              'G: Go To',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: TallyPalette.navyHeader,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            flex: 3,
            child: Align(
              alignment: Alignment.centerRight,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final r in rightMenus)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Text(
                          r,
                          style: const TextStyle(
                            fontSize: 10.5,
                            color: Color(0xFFDBEAFE),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSubHeaderStrip() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: const BoxDecoration(
        color: TallyPalette.subHeaderIce,
        border: Border(
          bottom: BorderSide(color: Color(0xFF93C5FD), width: 1),
        ),
      ),
      child: Row(
        children: [
          Flexible(
            flex: 3,
            child: Text(
              widget.title,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: TallyPalette.textDark,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 4,
            child: Center(
              child: InkWell(
                key: widget.firmToggleKey,
                onTap: widget.onToggleFirm,
                borderRadius: BorderRadius.circular(4),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  child: Text(
                    widget.firmLabel,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: TallyPalette.navyHeader,
                    ),
                  ),
                ),
              ),
            ),
          ),
          InkWell(
            onTap: widget.isSaving ? null : _requestQuit,
            child: const Padding(
              padding: EdgeInsets.all(2),
              child: Icon(Icons.close_rounded, size: 17, color: TallyPalette.textDark),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomBar() {
    return Container(
      decoration: const BoxDecoration(
        color: TallyPalette.fKeyPanelBg,
        border: Border(
          top: BorderSide(color: Color(0xFF94A3B8), width: 1),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              InkWell(
                onTap: widget.isSaving ? null : _requestQuit,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(3),
                    border: Border.all(color: const Color(0xFF94A3B8)),
                  ),
                  child: const Text(
                    'Q: Quit',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: TallyPalette.textDark,
                    ),
                  ),
                ),
              ),
              if (widget.onDelete != null) ...[
                const SizedBox(width: 8),
                InkWell(
                  key: widget.deleteButtonKey,
                  onTap: widget.isSaving ? null : widget.onDelete,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(3),
                      border: Border.all(color: const Color(0xFFFCA5A5)),
                    ),
                    child: const Text(
                      'D: Delete',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFB91C1C),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.extraBottomNotice != null) ...[
                widget.extraBottomNotice!,
                const SizedBox(width: 10),
              ],
              ElevatedButton(
                key: widget.acceptButtonKey,
                focusNode: widget.acceptFocusNode,
                onPressed: widget.isSaving ? null : widget.onAccept,
                style: ButtonStyle(
                  backgroundColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.focused)) {
                      return const Color(0xFF0F766E);
                    }
                    return TallyPalette.navyHeader;
                  }),
                  foregroundColor: WidgetStateProperty.all(Colors.white),
                  side: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.focused)) {
                      return const BorderSide(
                        color: TallyPalette.focusGold,
                        width: 2.2,
                      );
                    }
                    return BorderSide.none;
                  }),
                  padding: WidgetStateProperty.all(
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  ),
                  shape: WidgetStateProperty.all(
                    RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  visualDensity: VisualDensity.compact,
                ),
                child: widget.isSaving
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Text(
                        widget.acceptLabel,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  VoidCallback? _sideHandler(String keyCode) {
    final target = keyCode.toUpperCase();
    for (final a in widget.sideActions) {
      if (a.enabled && a.keyCode.toUpperCase() == target) {
        return a.onPressed;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final f4 = _sideHandler('F4');
    final f5 = _sideHandler('F5');
    final f6 = _sideHandler('F6');
    final f7 = _sideHandler('F7');
    final keyL = _sideHandler('L');
    final keyI = _sideHandler('I');

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false): _requestQuit,
        const SingleActivator(LogicalKeyboardKey.keyQ, alt: true, includeRepeats: false): _requestQuit,
        if (widget.onDelete != null)
          const SingleActivator(LogicalKeyboardKey.keyD, alt: true): () {
            if (!widget.isSaving) widget.onDelete!();
          },
        const SingleActivator(LogicalKeyboardKey.keyA, control: true): () {
          if (!widget.isSaving) widget.onAccept();
        },
        const SingleActivator(LogicalKeyboardKey.keyA, alt: true): () {
          if (!widget.isSaving) widget.onAccept();
        },
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): () {
          if (!widget.isSaving) widget.onAccept();
        },
        const SingleActivator(LogicalKeyboardKey.enter, control: true): () {
          if (!widget.isSaving) widget.onAccept();
        },
        if (widget.onToggleFirm != null)
          const SingleActivator(LogicalKeyboardKey.f3): widget.onToggleFirm!,
        const SingleActivator(LogicalKeyboardKey.f4): ?f4,
        const SingleActivator(LogicalKeyboardKey.f5): ?f5,
        const SingleActivator(LogicalKeyboardKey.f6): ?f6,
        const SingleActivator(LogicalKeyboardKey.f7): ?f7,
        const SingleActivator(LogicalKeyboardKey.keyL, alt: true): ?keyL,
        const SingleActivator(LogicalKeyboardKey.keyI, alt: true): ?keyI,
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isWide =
              constraints.maxWidth >= TallyPrimeCreationShell.wideBreakpoint;
          final twoCol = constraints.maxWidth >= 560;

          final formContent = Container(
            color: TallyPalette.paperBg,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.topHeaderFields != null) ...[
                    widget.topHeaderFields!,
                    const Divider(height: 14, color: Color(0xFF94A3B8)),
                  ],
                  if (twoCol)
                    IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(flex: 10, child: widget.leftColumn),
                          Container(
                            width: 1,
                            color: TallyPalette.borderSlate,
                            margin: const EdgeInsets.symmetric(horizontal: 12),
                          ),
                          Expanded(flex: 12, child: widget.rightColumn),
                        ],
                      ),
                    )
                  else ...[
                    widget.leftColumn,
                    const Divider(height: 18, color: TallyPalette.borderSlate),
                    widget.rightColumn,
                  ],
                  if (widget.bottomStrip != null) ...[
                    const Divider(height: 16, color: Color(0xFF94A3B8)),
                    widget.bottomStrip!,
                  ],
                ],
              ),
            ),
          );

          return Column(
            mainAxisSize: MainAxisSize.max,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildTopMenuBar(isWide),
              _buildSubHeaderStrip(),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: formContent),
                    if (isWide)
                      if (widget.selectionPanel != null)
                        TallySelectionSidePane(spec: widget.selectionPanel!)
                      else if (widget.wideRightFallback != null)
                        widget.wideRightFallback!,
                    if (isWide && widget.sideActions.isNotEmpty)
                      TallyFKeyRailPane(sideActions: widget.sideActions),
                  ],
                ),
              ),
              _buildBottomBar(),
            ],
          );
        },
      ),
    );
  }
}

/// Docked right-side contextual selection list panel (`List of Accounts`,
/// `List of Stock Items`, `List of Groups`, etc.) shared across Creation and
/// Voucher screens.
class TallySelectionSidePane extends StatefulWidget {
  final TallySelectionListSpec spec;
  final double width;

  const TallySelectionSidePane({
    super.key,
    required this.spec,
    this.width = 224,
  });

  @override
  State<TallySelectionSidePane> createState() => _TallySelectionSidePaneState();
}

class _TallySelectionSidePaneState extends State<TallySelectionSidePane> {
  final TextEditingController _listFilterCtrl = TextEditingController();
  final FocusNode _listFilterSkipFocus = FocusNode(skipTraversal: true);
  final ScrollController _listScrollCtrl = ScrollController();
  String _listQuery = '';

  @override
  void didUpdateWidget(covariant TallySelectionSidePane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.spec.title != widget.spec.title) {
      _listQuery = '';
      _listFilterCtrl.clear();
    }
    if (oldWidget.spec.selectedValue != widget.spec.selectedValue ||
        oldWidget.spec.title != widget.spec.title) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_listScrollCtrl.hasClients) return;
        final spec = widget.spec;
        final idx = spec.options.indexWhere(
          (o) =>
              o.effectiveValue.trim().toLowerCase() ==
                  spec.selectedValue.trim().toLowerCase() ||
              o.label.trim().toLowerCase() ==
                  spec.selectedValue.trim().toLowerCase(),
        );
        if (idx >= 0) {
          final target = (idx * 22.0 - 80.0).clamp(
            0.0,
            _listScrollCtrl.position.maxScrollExtent,
          );
          _listScrollCtrl.animateTo(
            target,
            duration: const Duration(milliseconds: 90),
            curve: Curves.easeOut,
          );
        }
      });
    }
  }

  @override
  void dispose() {
    _listFilterCtrl.dispose();
    _listFilterSkipFocus.dispose();
    _listScrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final spec = widget.spec;
    final q = _listQuery.trim().toLowerCase();
    final filtered = q.isEmpty
        ? spec.options
        : spec.options
            .where(
              (o) =>
                  o.label.toLowerCase().contains(q) ||
                  (o.subtitle?.toLowerCase().contains(q) ?? false) ||
                  MarathiSearchHelper.matches(o.label, q) ||
                  (o.subtitle != null &&
                      MarathiSearchHelper.matches(o.subtitle!, q)),
            )
            .toList();

    return Container(
      width: widget.width,
      decoration: const BoxDecoration(
        color: TallyPalette.listPanelBg,
        border: Border(
          left: BorderSide(color: Color(0xFF94A3B8), width: 1),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: TallyPalette.listPanelHeader,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    spec.title,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
                if (spec.onCreateNew != null)
                  InkWell(
                    onTap: spec.onCreateNew,
                    child: Text(
                      spec.createLabel,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                        decoration: TextDecoration.underline,
                        decorationColor: Colors.white,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (spec.options.length > 6)
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 5, 6, 4),
              child: SizedBox(
                height: 26,
                child: TextField(
                  controller: _listFilterCtrl,
                  focusNode: _listFilterSkipFocus,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                  decoration: InputDecoration(
                    hintText: spec.filterHint ?? 'Filter...',
                    hintStyle: const TextStyle(fontSize: 10.5),
                    filled: true,
                    fillColor: Colors.white,
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(3),
                      borderSide: const BorderSide(color: Color(0xFF94A3B8)),
                    ),
                  ),
                  onChanged: (v) => setState(() => _listQuery = v),
                ),
              ),
            ),
          Expanded(
            child: ExcludeFocus(
              child: ListView.builder(
                controller: _listScrollCtrl,
                padding: const EdgeInsets.symmetric(vertical: 2),
                itemCount: filtered.length,
                itemBuilder: (ctx, idx) {
                  final opt = filtered[idx];
                  final isSel = spec.selectedValue.trim().isNotEmpty &&
                      (opt.effectiveValue.trim().toLowerCase() ==
                              spec.selectedValue.trim().toLowerCase() ||
                          opt.label.trim().toLowerCase() ==
                              spec.selectedValue.trim().toLowerCase());
                  return InkWell(
                    onTap: () => spec.onSelected(opt.effectiveValue),
                    child: Container(
                      color: isSel ? TallyPalette.focusGold : Colors.transparent,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2.2,
                      ),
                      child: Row(
                        children: [
                          if (opt.isPrimaryMarker)
                            const Text(
                              '◆ ',
                              style: TextStyle(
                                fontSize: 9,
                                color: TallyPalette.navyHeader,
                              ),
                            ),
                          Expanded(
                            child: Text(
                              opt.label,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.5,
                                height: 1.15,
                                fontWeight:
                                    isSel ? FontWeight.w800 : FontWeight.w500,
                                color: TallyPalette.textDark,
                              ),
                            ),
                          ),
                          if (opt.subtitle != null && opt.subtitle!.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(left: 4),
                              child: Text(
                                opt.subtitle!,
                                style: const TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w600,
                                  color: TallyPalette.textMuted,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Vertical Function-Key action bar (`F2`, `F3`, `F8`, `F9`, `F12`, `Alt+P`, etc.)
/// docked on the right side of desktop Voucher & Creation workspaces.
class TallyFKeyRailPane extends StatelessWidget {
  final List<TallyFKeyAction> sideActions;
  final double width;

  const TallyFKeyRailPane({
    super.key,
    required this.sideActions,
    this.width = 112,
  });

  @override
  Widget build(BuildContext context) {
    return ExcludeFocus(
      child: Container(
        width: width,
        decoration: const BoxDecoration(
          color: TallyPalette.fKeyPanelBg,
          border: Border(
            left: BorderSide(color: Color(0xFF94A3B8), width: 1),
          ),
        ),
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          children: [
            for (final a in sideActions)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: InkWell(
                  key: a.buttonKey,
                  onTap: a.enabled ? a.onPressed : null,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
                    decoration: BoxDecoration(
                      color:
                          a.highlighted ? TallyPalette.focusGold : Colors.white,
                      borderRadius: BorderRadius.circular(2),
                      border: Border.all(
                        color: a.enabled
                            ? const Color(0xFF93C5FD)
                            : const Color(0xFFE2E8F0),
                      ),
                    ),
                    child: Text.rich(
                      TextSpan(
                        style: TextStyle(
                          fontSize: 10,
                          color: a.enabled
                              ? TallyPalette.textDark
                              : const Color(0xFF94A3B8),
                        ),
                        children: [
                          TextSpan(
                            text: '${a.keyCode}: ',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              color: a.enabled
                                  ? TallyPalette.navyHeader
                                  : const Color(0xFF94A3B8),
                            ),
                          ),
                          TextSpan(
                            text: a.label,
                            style: const TextStyle(fontWeight: FontWeight.w500),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Underlined bold Tally section heading (e.g. `Mailing Details`, `Statutory Details`).
class TallySectionTitle extends StatelessWidget {
  final String title;
  final EdgeInsetsGeometry padding;

  const TallySectionTitle(
    this.title, {
    super.key,
    this.padding = const EdgeInsets.only(top: 8, bottom: 4),
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: Text(
        title,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w800,
          color: TallyPalette.textDark,
          decoration: TextDecoration.underline,
          decorationThickness: 1.2,
        ),
      ),
    );
  }
}

/// Classic Tally `: <value>` aligned field row.
class TallyFieldRow extends StatelessWidget {
  final String label;
  final double labelWidth;
  final Widget valueWidget;
  final bool italicSubLabel;
  final String? subHint;

  const TallyFieldRow({
    super.key,
    required this.label,
    required this.valueWidget,
    this.labelWidth = 148,
    this.italicSubLabel = false,
    this.subHint,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: labelWidth,
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    fontStyle:
                        italicSubLabel ? FontStyle.italic : FontStyle.normal,
                    color: TallyPalette.textDark,
                  ),
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  ':',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: TallyPalette.textMuted,
                  ),
                ),
              ),
              Expanded(child: valueWidget),
            ],
          ),
          if (subHint != null && subHint!.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(left: labelWidth + 14, top: 1),
              child: Text(
                subHint!,
                style: const TextStyle(
                  fontSize: 10.5,
                  fontStyle: FontStyle.italic,
                  color: TallyPalette.textMuted,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Tally gold-highlight text field used inside [TallyFieldRow].
class TallyInlineTextField extends StatefulWidget {
  final Key? fieldKey;
  final TextEditingController controller;
  final FocusNode? focusNode;
  final bool autofocus;
  final String? hintText;
  final TextInputType keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final TextCapitalization textCapitalization;
  final int maxLines;
  final String? suffixText;
  final String? prefixText;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onFieldSubmitted;
  final FormFieldValidator<String>? validator;
  final VoidCallback? onFocusGained;
  final VoidCallback? onNextFocus;
  final VoidCallback? onPreviousFocus;

  const TallyInlineTextField({
    super.key,
    this.fieldKey,
    required this.controller,
    this.focusNode,
    this.autofocus = false,
    this.hintText,
    this.keyboardType = TextInputType.text,
    this.inputFormatters,
    this.textCapitalization = TextCapitalization.none,
    this.maxLines = 1,
    this.suffixText,
    this.prefixText,
    this.onChanged,
    this.onFieldSubmitted,
    this.validator,
    this.onFocusGained,
    this.onNextFocus,
    this.onPreviousFocus,
  });

  @override
  State<TallyInlineTextField> createState() => _TallyInlineTextFieldState();
}

class _TallyInlineTextFieldState extends State<TallyInlineTextField> {
  FocusNode? _ownedNode;
  bool _focused = false;

  FocusNode get _effectiveNode =>
      widget.focusNode ?? (_ownedNode ??= FocusNode());

  @override
  void initState() {
    super.initState();
    _effectiveNode.addListener(_handleFocus);
  }

  @override
  void didUpdateWidget(covariant TallyInlineTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode?.removeListener(_handleFocus);
      _effectiveNode.addListener(_handleFocus);
    }
  }

  void _handleFocus() {
    final next = _effectiveNode.hasFocus;
    if (next != _focused) {
      setState(() => _focused = next);
    }
    if (next) {
      widget.onFocusGained?.call();
      if (widget.controller.text.isNotEmpty && widget.maxLines == 1) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_effectiveNode.hasFocus) return;
          widget.controller.selection = TextSelection(
            baseOffset: 0,
            extentOffset: widget.controller.text.length,
          );
        });
      }
    }
  }

  @override
  void dispose() {
    _effectiveNode.removeListener(_handleFocus);
    _ownedNode?.dispose();
    super.dispose();
  }

  KeyEventResult _handleFieldKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final k = event.logicalKey;
    if (widget.maxLines == 1) {
      if (k == LogicalKeyboardKey.arrowDown && widget.onNextFocus != null) {
        widget.onNextFocus!();
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.arrowUp && widget.onPreviousFocus != null) {
        widget.onPreviousFocus!();
        return KeyEventResult.handled;
      }
    }
    if ((k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) &&
        event is KeyDownEvent &&
        widget.onNextFocus != null &&
        !HardwareKeyboard.instance.isShiftPressed) {
      widget.onFieldSubmitted?.call(widget.controller.text);
      widget.onNextFocus!();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      skipTraversal: true,
      onKeyEvent: _handleFieldKey,
      child: TextFormField(
        key: widget.fieldKey,
        controller: widget.controller,
        focusNode: _effectiveNode,
        autofocus: widget.autofocus,
        keyboardType:
            widget.maxLines > 1 && widget.keyboardType == TextInputType.text
                ? TextInputType.multiline
                : widget.keyboardType,
        inputFormatters: widget.inputFormatters,
        textCapitalization: widget.textCapitalization,
        textInputAction:
            widget.maxLines > 1 ? TextInputAction.newline : TextInputAction.next,
        maxLines: widget.maxLines,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: TallyPalette.textDark,
        ),
        onChanged: widget.onChanged,
        onFieldSubmitted: (v) {
          widget.onFieldSubmitted?.call(v);
          widget.onNextFocus?.call();
        },
        validator: widget.validator,
        decoration: InputDecoration(
          isDense: true,
          hintText: widget.hintText,
          hintStyle: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w400,
            color: Color(0xFF94A3B8),
          ),
          prefixText: widget.prefixText,
          suffixText: widget.suffixText,
          suffixStyle: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: TallyPalette.textDark,
          ),
          filled: true,
          fillColor: _focused ? TallyPalette.focusGold : Colors.white,
          contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
          border: const OutlineInputBorder(
            borderRadius: BorderRadius.zero,
            borderSide: BorderSide(color: Color(0xFFE2E8F0)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.zero,
            borderSide: BorderSide(
              color: _focused ? const Color(0xFFD97706) : const Color(0xFFE2E8F0),
            ),
          ),
          focusedBorder: const OutlineInputBorder(
            borderRadius: BorderRadius.zero,
            borderSide: BorderSide(color: Color(0xFFB45309), width: 1.3),
          ),
        ),
      ),
    );
  }
}

/// Keyboard-native Tally selector box (`Focus` + gold focus highlight):
/// supports `↑`/`↓` to cycle list or toggle Yes/No, `Enter` to commit & advance,
/// `Space` to open picker / toggle, and mouse tap.
class TallySelectorBox extends StatefulWidget {
  final Key? boxKey;
  final FocusNode? focusNode;
  final String value;
  final bool isFocused;
  final bool showPrimaryDiamond;
  final VoidCallback onTap;
  final VoidCallback? onFocusGained;
  final VoidCallback? onNextFocus;
  final VoidCallback? onPreviousFocus;
  final ValueChanged<int>? onArrowStep;
  final VoidCallback? onSpaceOrToggle;

  const TallySelectorBox({
    super.key,
    this.boxKey,
    this.focusNode,
    required this.value,
    required this.isFocused,
    this.showPrimaryDiamond = false,
    required this.onTap,
    this.onFocusGained,
    this.onNextFocus,
    this.onPreviousFocus,
    this.onArrowStep,
    this.onSpaceOrToggle,
  });

  @override
  State<TallySelectorBox> createState() => _TallySelectorBoxState();
}

class _TallySelectorBoxState extends State<TallySelectorBox> {
  FocusNode? _ownedNode;
  bool _hasKeyFocus = false;

  FocusNode get _effectiveNode =>
      widget.focusNode ?? (_ownedNode ??= FocusNode());

  @override
  void initState() {
    super.initState();
    _effectiveNode.addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(covariant TallySelectorBox oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode?.removeListener(_onFocusChanged);
      _effectiveNode.addListener(_onFocusChanged);
    }
  }

  void _onFocusChanged() {
    final next = _effectiveNode.hasFocus;
    if (next != _hasKeyFocus) {
      setState(() => _hasKeyFocus = next);
    }
    if (next) widget.onFocusGained?.call();
  }

  @override
  void dispose() {
    _effectiveNode.removeListener(_onFocusChanged);
    _ownedNode?.dispose();
    super.dispose();
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final k = event.logicalKey;
    if (k == LogicalKeyboardKey.arrowDown) {
      if (widget.onArrowStep != null) {
        widget.onArrowStep!(1);
      } else {
        widget.onNextFocus?.call();
      }
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowUp) {
      if (widget.onArrowStep != null) {
        widget.onArrowStep!(-1);
      } else {
        widget.onPreviousFocus?.call();
      }
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.tab &&
        HardwareKeyboard.instance.isShiftPressed &&
        widget.onPreviousFocus != null) {
      widget.onPreviousFocus!();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
      if (event is KeyRepeatEvent) return KeyEventResult.handled;
      if (widget.onNextFocus != null) {
        widget.onNextFocus!();
      } else {
        widget.onTap();
      }
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.space) {
      if (widget.onSpaceOrToggle != null) {
        widget.onSpaceOrToggle!();
      } else {
        widget.onTap();
      }
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.keyY || k == LogicalKeyboardKey.keyN) {
      if (widget.onSpaceOrToggle != null) {
        widget.onSpaceOrToggle!();
        if (widget.onNextFocus != null) widget.onNextFocus!();
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final active = _hasKeyFocus || widget.isFocused;
    return GestureDetector(
      key: widget.boxKey,
      onTap: () {
        _effectiveNode.requestFocus();
        widget.onTap();
      },
      child: Focus(
        focusNode: _effectiveNode,
        onKeyEvent: _handleKey,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
          decoration: BoxDecoration(
            color: active ? TallyPalette.focusGold : Colors.white,
            border: Border.all(
              color: active ? const Color(0xFFB45309) : const Color(0xFFE2E8F0),
              width: active ? 1.2 : 1.0,
            ),
          ),
          child: Row(
            children: [
              if (widget.showPrimaryDiamond)
                const Text(
                  '◆ ',
                  style: TextStyle(fontSize: 9.5, color: TallyPalette.navyHeader),
                ),
              Expanded(
                child: Text(
                  widget.value.isEmpty ? ' ' : widget.value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: TallyPalette.textDark,
                  ),
                ),
              ),
              const Icon(
                Icons.arrow_drop_down_rounded,
                size: 16,
                color: TallyPalette.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens a compact Tally-styled selection dialog on narrow screens where the
/// desktop contextual right selection panel isn't docked inline.
Future<String?> showTallyMobileSelectionModal(
  BuildContext context,
  TallySelectionListSpec spec,
) {
  return showDialog<String>(
    context: context,
    builder: (ctx) {
      String query = '';
      return StatefulBuilder(
        builder: (stCtx, setDlg) {
          final q = query.trim().toLowerCase();
          final filtered = q.isEmpty
              ? spec.options
              : spec.options
                  .where((o) => o.label.toLowerCase().contains(q))
                  .toList();
          return Dialog(
            shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 340, maxHeight: 460),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    color: TallyPalette.listPanelHeader,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            spec.title,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        if (spec.onCreateNew != null)
                          TextButton(
                            onPressed: () {
                              Navigator.pop(ctx);
                              spec.onCreateNew?.call();
                            },
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.white,
                              visualDensity: VisualDensity.compact,
                            ),
                            child: Text(
                              spec.createLabel,
                              style: const TextStyle(
                                decoration: TextDecoration.underline,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (spec.options.length > 5)
                    Padding(
                      padding: const EdgeInsets.all(6),
                      child: TextField(
                        autofocus: true,
                        decoration: const InputDecoration(
                          isDense: true,
                          hintText: 'Search...',
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                        ),
                        onChanged: (v) => setDlg(() => query = v),
                      ),
                    ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: filtered.length,
                      itemBuilder: (_, idx) {
                        final opt = filtered[idx];
                        final isSel = opt.effectiveValue.trim().toLowerCase() ==
                            spec.selectedValue.trim().toLowerCase();
                        return InkWell(
                          onTap: () => Navigator.pop(ctx, opt.effectiveValue),
                          child: Container(
                            color: isSel ? TallyPalette.focusGold : TallyPalette.listPanelBg,
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    opt.label,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: isSel ? FontWeight.w800 : FontWeight.w600,
                                      color: TallyPalette.textDark,
                                    ),
                                  ),
                                ),
                                if (opt.subtitle != null && opt.subtitle!.isNotEmpty)
                                  Text(
                                    opt.subtitle!,
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      color: TallyPalette.textMuted,
                                    ),
                                  ),
                              ],
                            ),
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
