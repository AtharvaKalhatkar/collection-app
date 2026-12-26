import 'package:flutter/material.dart';

import '../utils/image_compress_helper.dart';
import 'fullscreen_image_viewer.dart';

/// Displays an outlet's saved storefront photo (Cloudflare R2 URL or offline
/// base64) with a safe fallback and optional tap-to-open [FullScreenImageViewer].
class StorePhotoThumbnail extends StatelessWidget {
  final String? photoSource;
  final double width;
  final double height;
  final BorderRadius borderRadius;
  final Widget fallback;
  final String viewerTitle;
  final String? viewerSubtitle;
  final bool openViewerOnTap;

  const StorePhotoThumbnail({
    super.key,
    required this.photoSource,
    required this.width,
    required this.height,
    required this.fallback,
    this.borderRadius = const BorderRadius.all(Radius.circular(8)),
    this.viewerTitle = 'Store Photo',
    this.viewerSubtitle,
    this.openViewerOnTap = true,
  });

  static bool isNetworkSource(String source) =>
      source.startsWith('http://') || source.startsWith('https://');

  @override
  Widget build(BuildContext context) {
    final trimmed = photoSource?.trim() ?? '';
    if (trimmed.isEmpty) return fallback;

    Widget? image;
    if (isNetworkSource(trimmed)) {
      image = Image.network(
        trimmed,
        width: width,
        height: height,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => fallback,
      );
    } else {
      final bytes = ImageCompressHelper.safeBase64Decode(trimmed);
      if (bytes != null && bytes.isNotEmpty) {
        image = Image.memory(
          bytes,
          width: width,
          height: height,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => fallback,
        );
      }
    }

    if (image == null) return fallback;

    final clipped = ClipRRect(
      borderRadius: borderRadius,
      child: SizedBox(width: width, height: height, child: image),
    );

    if (!openViewerOnTap) return clipped;

    return GestureDetector(
      onTap: () => openViewer(
        context,
        photoSource: trimmed,
        title: viewerTitle,
        subtitle: viewerSubtitle,
      ),
      child: clipped,
    );
  }

  static void openViewer(
    BuildContext context, {
    required String photoSource,
    required String title,
    String? subtitle,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => FullScreenImageViewer(
          imageBase64: photoSource,
          title: title,
          subtitle: subtitle,
        ),
      ),
    );
  }
}
