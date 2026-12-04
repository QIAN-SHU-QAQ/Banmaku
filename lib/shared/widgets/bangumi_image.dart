import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'dart:ui' as ui;
import '../../services/catalog_service_settings.dart';

const bangumiImageOrigins = ['https://bgmimg.anibt.net', 'https://lain.bgm.tv'];

bool _isBangumiImage(Uri? uri, List<String> origins) {
  if (uri == null ||
      (!uri.isScheme('https') && !uri.isScheme('http')) ||
      uri.userInfo.isNotEmpty) {
    return false;
  }
  final knownHost = bangumiImageOrigins.any(
    (origin) => Uri.parse(origin).host == uri.host,
  );
  if (knownHost && uri.port == (uri.isScheme('https') ? 443 : 80)) return true;
  return origins.any((origin) {
    final endpoint = Uri.parse(origin);
    return endpoint.scheme == uri.scheme &&
        endpoint.host == uri.host &&
        endpoint.port == uri.port;
  });
}

/// Mirror and original identify the same cached image, including old history URLs.
String bangumiImageCacheKey(
  String url, {
  List<String> origins = bangumiImageOrigins,
}) {
  final uri = Uri.tryParse(url);
  if (!_isBangumiImage(uri, origins)) return url;
  return uri!
      .replace(scheme: 'https', host: 'lain.bgm.tv', port: 443)
      .toString();
}

/// Only trusted image hosts are rewritten; third-party covers stay untouched.
List<String> bangumiImageCandidates(
  String url, {
  List<String> origins = bangumiImageOrigins,
}) {
  final uri = Uri.tryParse(url);
  if (!_isBangumiImage(uri, origins)) return [url];
  return [...origins, 'https://lain.bgm.tv']
      .map((origin) {
        final endpoint = Uri.parse(origin);
        return uri!
            .replace(
              scheme: endpoint.scheme,
              host: endpoint.host,
              port: endpoint.port,
            )
            .toString();
      })
      .toSet()
      .toList();
}

/// Tries the next image service only when decoding/loading actually fails.
/// Each fallback is a child of the failed image, so no setState occurs during
/// an error builder and removing the page also removes the fallback lifecycle.
class BangumiImage extends StatelessWidget {
  const BangumiImage({
    super.key,
    required this.imageUrl,
    this.fit,
    this.alignment = Alignment.center,
    this.width,
    this.height,
    this.placeholder,
    this.errorWidget,
    this.origins,
  });

  final String imageUrl;
  final BoxFit? fit;
  final Alignment alignment;
  final double? width;
  final double? height;
  final PlaceholderWidgetBuilder? placeholder;
  final LoadingErrorWidgetBuilder? errorWidget;
  final List<String>? origins;

  @override
  Widget build(BuildContext context) {
    if (origins != null) return _image(origins!);
    return ValueListenableBuilder<CatalogServiceSettings>(
      valueListenable: CatalogServiceSettings.current,
      builder: (context, settings, _) => _image(settings.imageOrigins),
    );
  }

  Widget _image(List<String> routes) {
    final candidates = bangumiImageCandidates(imageUrl, origins: routes);
    final cacheKey = bangumiImageCacheKey(imageUrl, origins: routes);

    Widget candidate(int index) => CachedNetworkImage(
      key: ValueKey(candidates[index]),
      imageUrl: candidates[index],
      cacheKey: cacheKey,
      fit: fit,
      alignment: alignment,
      width: width,
      height: height,
      placeholder: placeholder,
      // A request may finish after its page has been removed. Loading failures
      // are handled here rather than reported as unhandled framework errors.
      errorListener: (_) {},
      errorWidget:
          (context, _, error) => _ImageFallback(
            imageUrl: candidates[index],
            cacheKey: cacheKey,
            error: error,
            next:
                index + 1 < candidates.length
                    ? candidate(index + 1)
                    : errorWidget?.call(context, imageUrl, error) ??
                        const Icon(Icons.error),
            placeholder: placeholder?.call(context, imageUrl),
          ),
    );

    return candidate(0);
  }
}

class _ImageFallback extends StatefulWidget {
  const _ImageFallback({
    required this.imageUrl,
    required this.cacheKey,
    required this.error,
    required this.next,
    this.placeholder,
  });
  final String imageUrl;
  final String cacheKey;
  final Object error;
  final Widget next;
  final Widget? placeholder;

  @override
  State<_ImageFallback> createState() => _ImageFallbackState();
}

class _ImageFallbackState extends State<_ImageFallback> {
  late final Future<void> _ready = _removeCorruptCache();

  Future<void> _removeCorruptCache() async {
    // Decoder and I/O failures are Exceptions. A programmer Error or a custom
    // image stream failure does not establish that a disk file was involved.
    if (widget.error is! Exception) return;
    final manager = CachedNetworkImageProvider.defaultCacheManager;
    try {
      final cached = await manager.getFileFromCache(widget.cacheKey);
      if (cached == null || !mounted) return;
      try {
        final codec = await ui.instantiateImageCodec(
          await cached.file.readAsBytes(),
        );
        try {
          final frame = await codec.getNextFrame();
          frame.image.dispose();
        } finally {
          codec.dispose();
        }
      } catch (_) {
        if (!mounted) return;
        await manager.removeFile(widget.cacheKey);
        await CachedNetworkImageProvider(
          widget.imageUrl,
          cacheKey: widget.cacheKey,
        ).evict();
      }
    } catch (_) {
      // A cache lookup failure must not prevent the alternate service loading.
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
    future: _ready,
    builder:
        (context, snapshot) =>
            snapshot.connectionState == ConnectionState.done
                ? widget.next
                : widget.placeholder ?? const SizedBox.shrink(),
  );
}
