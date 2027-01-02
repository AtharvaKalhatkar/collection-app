import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/collection_provider.dart';
import '../utils/image_compress_helper.dart';
import '../utils/theme.dart';

/// Crisp uppercase section heading with an optional compact trailing action.
class CleanSectionHeader extends StatelessWidget {
  final String title;
  final Widget? trailing;

  const CleanSectionHeader({
    super.key,
    required this.title,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            title.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.8,
              color: AppTheme.textSecondary,
            ),
          ),
        ),
        ?trailing,
      ],
    );
  }
}

/// Sharp operational action button with single-line label (no subheadings).
class CleanActionTile extends StatelessWidget {
  final String title;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  final String? badge;
  final bool filled;

  const CleanActionTile({
    super.key,
    required this.title,
    required this.icon,
    required this.color,
    required this.onTap,
    this.badge,
    this.filled = false,
  });

  @override
  Widget build(BuildContext context) {
    if (filled) {
      return Material(
        color: color,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: color),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(icon, color: Colors.white, size: 19),
                    ),
                    if (badge != null && badge!.isNotEmpty)
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            badge!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 14.5,
                          letterSpacing: -0.1,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.arrow_forward_rounded,
                      size: 16,
                      color: Colors.white.withValues(alpha: 0.85),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.border),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, color: color, size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    if (badge != null && badge!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        badge!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: color,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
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

/// Crisp status pill with optional Material icon (zero emojis).
class CleanStatusBadge extends StatelessWidget {
  final String label;
  final Color color;
  final IconData? icon;

  const CleanStatusBadge({
    super.key,
    required this.label,
    required this.color,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 11, color: color),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: color,
                letterSpacing: 0.3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Centers content on wide tablets/desktops up to [maxWidth] while using
/// 100% of phone screen width on mobile devices.
class ResponsiveContent extends StatelessWidget {
  final Widget child;
  final double maxWidth;

  const ResponsiveContent({
    super.key,
    required this.child,
    this.maxWidth = 920,
  });

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    if (screenWidth <= maxWidth) return child;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    );
  }
}

/// Bottom clearance helper so scrollable lists remain clear of FABs and bottom bars.
double responsiveListBottomPadding(BuildContext context, {double extra = 88}) {
  return MediaQuery.paddingOf(context).bottom + extra;
}

/// Shared, zero-egress-friendly product image renderer supporting:
/// 1. Inline base64 thumbnails (`photoBase64`)
/// 2. Bundled local asset paths prefixed with `asset:`
/// 3. Cloud HTTP/HTTPS URLs
class CatalogProductImage extends StatelessWidget {
  final String? photoBase64;
  final String? photoUrl;
  final BoxFit fit;
  final double iconSize;
  final int? cacheWidth;
  final Color iconColor;

  const CatalogProductImage({
    super.key,
    this.photoBase64,
    this.photoUrl,
    this.fit = BoxFit.cover,
    this.iconSize = 26,
    this.cacheWidth = 180,
    this.iconColor = const Color(0xFF94A3B8),
  });

  @override
  Widget build(BuildContext context) {
    final base64Bytes = ImageCompressHelper.safeBase64Decode(photoBase64);
    if (base64Bytes != null) {
      return Image.memory(
        base64Bytes,
        fit: fit,
        cacheWidth: cacheWidth,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => Icon(Icons.inventory_2_outlined, size: iconSize, color: iconColor),
      );
    }
    final url = photoUrl?.trim() ?? '';
    if (url.startsWith('auto:')) {
      return _AutoGeneratedProductArt(encoded: url.substring(5), fit: fit);
    }
    if (url.startsWith('asset:')) {
      final assetPath = url.substring('asset:'.length);
      return Image.asset(
        assetPath,
        fit: fit,
        cacheWidth: cacheWidth,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => Icon(Icons.inventory_2_outlined, size: iconSize, color: iconColor),
      );
    }
    if (url.isNotEmpty) {
      return Image.network(
        url,
        fit: fit,
        cacheWidth: cacheWidth,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => Icon(Icons.inventory_2_outlined, size: iconSize, color: iconColor),
      );
    }
    return Icon(Icons.inventory_2_outlined, size: iconSize, color: iconColor);
  }
}

class _AutoGeneratedProductArt extends StatelessWidget {
  final String encoded;
  final BoxFit fit;

  const _AutoGeneratedProductArt({
    required this.encoded,
    this.fit = BoxFit.cover,
  });

  static const List<List<Color>> _palettes = [
    [Color(0xFF0F766E), Color(0xFF14B8A6)],
    [Color(0xFF1D4ED8), Color(0xFF38BDF8)],
    [Color(0xFF9333EA), Color(0xFFC084FC)],
    [Color(0xFFD97706), Color(0xFFFBBF24)],
    [Color(0xFFBE123C), Color(0xFFFB7185)],
    [Color(0xFF15803D), Color(0xFF4ADE80)],
  ];

  @override
  Widget build(BuildContext context) {
    final parts = encoded.split('|');
    final name = parts.isNotEmpty ? Uri.decodeComponent(parts[0]) : 'Product';
    final company = parts.length > 1 ? Uri.decodeComponent(parts[1]) : '';
    final category = parts.length > 2 ? Uri.decodeComponent(parts[2]) : '';

    final palette = _palettes[name.toLowerCase().hashCode.abs() % _palettes.length];
    final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final initials = words.isEmpty
        ? 'SKU'
        : (words.length == 1
            ? words.first.substring(0, words.first.length.clamp(0, 3)).toUpperCase()
            : '${words[0][0]}${words[1][0]}'.toUpperCase());

    final lowerName = '${name.toLowerCase()} ${category.toLowerCase()}';
    IconData icon = Icons.inventory_2_rounded;
    if (lowerName.contains('oil') || lowerName.contains('shampoo') || lowerName.contains('syrup')) {
      icon = Icons.local_drink_rounded;
    } else if (lowerName.contains('soap') || lowerName.contains('wash') || lowerName.contains('hc')) {
      icon = Icons.cleaning_services_rounded;
    } else if (lowerName.contains('tea') || lowerName.contains('masala') || lowerName.contains('fc')) {
      icon = Icons.restaurant_rounded;
    } else if (lowerName.contains('cream') || lowerName.contains('gel') || lowerName.contains('pc')) {
      icon = Icons.spa_rounded;
    }

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: palette,
        ),
        borderRadius: BorderRadius.circular(8),
      ),
      padding: const EdgeInsets.all(6),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: 72,
          height: 72,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (company.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    company.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 8,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
              const SizedBox(height: 3),
              Icon(icon, color: Colors.white, size: 22),
              const SizedBox(height: 2),
              Text(
                initials,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                ),
              ),
              if (category.isNotEmpty)
                Text(
                  category.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 7.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Global 1-tap corner toggle switching displayed outlet / route / customer names
/// between original Marathi script and readable phonetic English without modifying stored DB values.
class OutletLanguageToggleButton extends StatelessWidget {
  final bool compact;

  const OutletLanguageToggleButton({
    super.key,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CollectionProvider>();
    final isEn = provider.preferEnglishOutlets;
    return Tooltip(
      message: isEn
          ? 'Switch outlet names back to Marathi (मराठी)'
          : 'Convert outlet names to English',
      child: Material(
        color: isEn ? AppTheme.primary : const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          key: const ValueKey('outlet_language_toggle_button'),
          onTap: () => provider.togglePreferEnglishOutlets(),
          borderRadius: BorderRadius.circular(999),
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 8 : 10,
              vertical: compact ? 4.5 : 6,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: isEn ? AppTheme.primary : const Color(0xFFCBD5E1),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.translate_rounded,
                  size: compact ? 13 : 14,
                  color: isEn ? Colors.white : const Color(0xFF334155),
                ),
                const SizedBox(width: 4),
                Text(
                  isEn ? 'EN' : 'मर → EN',
                  style: TextStyle(
                    fontSize: compact ? 10.5 : 11,
                    fontWeight: FontWeight.w800,
                    color: isEn ? Colors.white : const Color(0xFF0F172A),
                    letterSpacing: 0.2,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Defers [action] until the current route transition animation finishes so
/// background network syncs or heavy work never drops frames mid-slide.
void runAfterRouteTransition(BuildContext context, VoidCallback action) {
  final routeAnim = ModalRoute.of(context)?.animation;
  if (routeAnim == null || routeAnim.isCompleted) {
    action();
    return;
  }
  void listener(AnimationStatus status) {
    if (status == AnimationStatus.completed ||
        status == AnimationStatus.dismissed) {
      routeAnim.removeStatusListener(listener);
      if (context.mounted && status == AnimationStatus.completed) {
        action();
      }
    }
  }

  routeAnim.addStatusListener(listener);
}

/// Lazy-mounted IndexedStack with a crisp 160ms directional fade+glide on tab
/// switches. Unvisited tabs stay unbuilt until first opened (faster startup),
/// while visited tabs keep their scroll/filter/draft state intact.
class SmoothTabStack extends StatefulWidget {
  final int index;
  final List<WidgetBuilder> builders;
  final bool lazy;

  const SmoothTabStack({
    super.key,
    required this.index,
    required this.builders,
    this.lazy = true,
  });

  @override
  State<SmoothTabStack> createState() => _SmoothTabStackState();
}

class _SmoothTabStackState extends State<SmoothTabStack>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 160),
    value: 1.0,
  );
  late final CurvedAnimation _curved = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );
  late final Animation<double> _fade = Tween<double>(
    begin: 0.86,
    end: 1.0,
  ).animate(_curved);
  final Set<int> _visited = {};
  int _direction = 1;

  int get _clampedIndex => widget.builders.isEmpty
      ? 0
      : widget.index.clamp(0, widget.builders.length - 1);

  @override
  void initState() {
    super.initState();
    _visited.add(_clampedIndex);
  }

  @override
  void didUpdateWidget(covariant SmoothTabStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextIdx = _clampedIndex;
    _visited.add(nextIdx);
    if (!kIsWeb && oldWidget.index != widget.index) {
      _direction = widget.index >= oldWidget.index ? 1 : -1;
      _controller.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _curved.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final activeIdx = _clampedIndex;
    final children = List<Widget>.generate(widget.builders.length, (i) {
      if (!widget.lazy || _visited.contains(i) || i == activeIdx) {
        return TickerMode(
          enabled: i == activeIdx,
          child: RepaintBoundary(child: widget.builders[i](context)),
        );
      }
      return const SizedBox.shrink();
    });

    final stack = IndexedStack(index: activeIdx, children: children);
    // Avoid full-screen WebGL FadeTransition saveLayer overhead on iPhone/Web tabs.
    if (kIsWeb) return stack;

    final slide = Tween<Offset>(
      begin: Offset(_direction * 0.02, 0.0),
      end: Offset.zero,
    ).animate(_curved);

    return FadeTransition(
      opacity: _fade,
      child: SlideTransition(position: slide, child: stack),
    );
  }
}
