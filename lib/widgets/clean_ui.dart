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
        errorBuilder: (_, _, _) => Icon(Icons.inventory_2_outlined, size: iconSize, color: iconColor),
      );
    }
    final url = photoUrl?.trim() ?? '';
    if (url.startsWith('asset:')) {
      final assetPath = url.substring('asset:'.length);
      return Image.asset(
        assetPath,
        fit: fit,
        cacheWidth: cacheWidth,
        errorBuilder: (_, _, _) => Icon(Icons.inventory_2_outlined, size: iconSize, color: iconColor),
      );
    }
    if (url.isNotEmpty) {
      return Image.network(
        url,
        fit: fit,
        cacheWidth: cacheWidth,
        errorBuilder: (_, _, _) => Icon(Icons.inventory_2_outlined, size: iconSize, color: iconColor),
      );
    }
    return Icon(Icons.inventory_2_outlined, size: iconSize, color: iconColor);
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
