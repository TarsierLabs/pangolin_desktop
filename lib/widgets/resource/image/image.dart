import 'dart:io';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:dahlia_shared/dahlia_shared.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:pangolin/widgets/resource/image/xpm.dart';
import 'package:path/path.dart' as p;

typedef ImageBuilder = Widget Function(
  BuildContext context,
  String resolvedResource,
  ImageResourceType resourceType,
  ImageErrorWidgetBuilder? errorBuilder,
  BoxFit? fit,
  double? width,
  double? height,
);

class ResourceImage extends StatefulWidget {
  final ImageResource resource;
  final ImageErrorWidgetBuilder? errorBuilder;
  final double? width;
  final double? height;
  final BoxFit? fit;

  const ResourceImage({
    required this.resource,
    this.errorBuilder,
    this.width,
    this.height,
    this.fit,
    super.key,
  });

  @override
  State<ResourceImage> createState() => _ResourceImageState();
}

class _ResourceImageState extends State<ResourceImage> {
  static const ImageBuilder builder =
      !kIsWeb ? _buildResourceIO : _buildResourceWeb;

  @override
  Widget build(BuildContext context) {
    return builder(
      context,
      widget.resource.resolve(),
      widget.resource.subtype,
      widget.errorBuilder,
      widget.fit,
      widget.width,
      widget.height,
    );
  }
}

Widget _buildResourceIO(
  BuildContext context,
  String resolvedResource,
  ImageResourceType resourceType,
  ImageErrorWidgetBuilder? errorBuilder,
  BoxFit? fit,
  double? width,
  double? height,
) {
  switch (resourceType) {
    case ImageResourceType.dahlia:
      return Image.asset(
        resolvedResource,
        width: width,
        height: height,
        fit: fit,
        errorBuilder: errorBuilder,
      );
    case ImageResourceType.network:
      return CachedNetworkImage(
        imageUrl: resolvedResource,
        fit: fit,
        cacheKey: resolvedResource,
        useOldImageOnUrlChange: true,
        width: width,
        height: height,
        errorWidget: errorBuilder != null
            ? (context, url, error) => errorBuilder(context, url, null)
            : null,
      );
    case ImageResourceType.file:
      final String path = resolvedResource;
      final String ext = p.extension(path);

      switch (ext) {
        case ".svg":
        case ".svgz":
          return _SvgFileRenderer(
            file: File(path),
            width: width,
            height: height,
            fit: fit,
          );
        case ".xpm":
          return XpmImage(
            File(path),
            width: width,
            height: height,
            fit: fit,
          );
        default:
          return Image.file(
            File(path),
            width: width,
            height: height,
            filterQuality: FilterQuality.medium,
            isAntiAlias: true,
            gaplessPlayback: true,
            fit: fit,
            errorBuilder: errorBuilder,
          );
      }
    default:
      return SizedBox(width: width, height: height);
  }
}

Widget _buildResourceWeb(
  BuildContext context,
  String resolvedResource,
  ImageResourceType resourceType,
  ImageErrorWidgetBuilder? errorBuilder,
  BoxFit? fit,
  double? width,
  double? height,
) {
  switch (resourceType) {
    case ImageResourceType.dahlia:
      return Image.asset(
        resolvedResource,
        width: width,
        height: height,
        fit: fit,
        errorBuilder: errorBuilder,
      );
    case ImageResourceType.network:
      return CachedNetworkImage(
        imageUrl: resolvedResource,
        fit: fit,
        cacheKey: resolvedResource,
        useOldImageOnUrlChange: true,
        width: width,
        height: height,
        errorWidget: errorBuilder != null
            ? (context, url, error) => errorBuilder(context, url, null)
            : null,
      );
    default:
      break;
  }

  return SizedBox(width: width, height: height);
}

class _SvgFileRenderer extends StatefulWidget {
  final File file;
  final BoxFit? fit;
  final double? width;
  final double? height;

  const _SvgFileRenderer({
    required this.file,
    this.fit,
    this.width,
    this.height,
  });

  @override
  State<_SvgFileRenderer> createState() => _SvgFileRendererState();
}

class _SvgFileRendererState extends State<_SvgFileRenderer> {
  // Icon themes are also read from ~/.local/share/icons, so a file may be
  // anything. Plain or gzip-compressed (.svgz), at most this big once
  // decompressed; anything else draws nothing.
  static const int _maxBytes = 4 * 1024 * 1024;

  Uint8List? image;

  @override
  void initState() {
    super.initState();
    _loadResource();
  }

  @override
  void didUpdateWidget(_SvgFileRenderer oldWidget) {
    if (widget.file.path != oldWidget.file.path) {
      _loadResource();
    }
    super.didUpdateWidget(oldWidget);
  }

  Future<void> _loadResource() async {
    final String path = widget.file.path;
    final Uint8List? bytes = await loadSvgBytes(widget.file, maxBytes: _maxBytes);
    if (!mounted || widget.file.path != path) return;
    setState(() => image = bytes);
  }

  @override
  Widget build(BuildContext context) {
    final Uint8List? bytes = image;
    return SizedBox(
      width: widget.width ?? double.infinity,
      height: widget.height ?? double.infinity,
      child: bytes == null
          ? null
          : SvgPicture.memory(
              bytes,
              width: widget.width,
              height: widget.height,
              fit: widget.fit ?? BoxFit.contain,
              // A file the parser rejects draws nothing, like a missing one.
              errorBuilder: (context, error, stackTrace) => const SizedBox.shrink(),
            ),
    );
  }
}

/// The SVG document in [file], decompressed when it is gzip-compressed
/// (.svgz). Null when the file cannot be read or is larger than [maxBytes],
/// before or after decompression.
@visibleForTesting
Future<Uint8List?> loadSvgBytes(File file, {required int maxBytes}) async {
  try {
    if (await file.length() > maxBytes) return null;
    final Uint8List raw = await file.readAsBytes();
    if (raw.length < 2 || raw[0] != 0x1f || raw[1] != 0x8b) return raw;
    // Stop as soon as the output passes the limit, so a small file cannot
    // expand into an arbitrarily large one in memory.
    final BytesBuilder out = BytesBuilder(copy: false);
    await for (final List<int> chunk in Stream<List<int>>.value(raw).transform(gzip.decoder)) {
      out.add(chunk);
      if (out.length > maxBytes) return null;
    }
    return out.takeBytes();
  } on FileSystemException {
    return null;
  } on FormatException {
    return null;
  }
}
