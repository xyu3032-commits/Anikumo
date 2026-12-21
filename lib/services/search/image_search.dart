import 'package:dio/dio.dart';
import 'package:anikumo/request/core/dio_factory.dart';

/// Batch 309 (#2): identify an anime from a screenshot
/// via a public scene-search API (trace.moe). The image
/// is uploaded to the service for matching — the UI
/// says so before picking. Results carry the work's
/// titles, episode, scene timestamps and similarity;
/// tapping one resolves the work in-app by title search.

class ImageSearchHit {
  const ImageSearchHit({
    required this.anilistId,
    required this.nativeTitle,
    required this.romajiTitle,
    required this.englishTitle,
    required this.episode,
    required this.fromSeconds,
    required this.toSeconds,
    required this.similarity,
    required this.previewImageUrl,
    required this.filename,
  });

  final int anilistId;
  final String nativeTitle;
  final String romajiTitle;
  final String englishTitle;

  /// Episode number when the index could parse one.
  final num? episode;
  final double fromSeconds;
  final double toSeconds;

  /// 0–1; below ~0.9 is usually a wrong match.
  final double similarity;
  final String previewImageUrl;
  final String filename;

  /// Best title to search in-app with: native first
  /// (Bangumi indexes Japanese titles), then romaji,
  /// then English.
  String get searchTitle {
    for (final title in [nativeTitle, romajiTitle, englishTitle]) {
      if (title.trim().isNotEmpty) return title.trim();
    }
    return filename;
  }

  String get displayTitle {
    for (final title in [nativeTitle, romajiTitle, englishTitle]) {
      if (title.trim().isNotEmpty) return title.trim();
    }
    return filename;
  }
}

enum ImageSearchFailure { network, quota, badImage, empty }

class ImageSearchException implements Exception {
  const ImageSearchException(this.failure, [this.message = '']);

  final ImageSearchFailure failure;
  final String message;

  @override
  String toString() => 'ImageSearchException($failure, $message)';
}

/// Parses a scene-search response body into hits,
/// best similarity first, duplicates (same work +
/// episode + scene) collapsed. Pure.
List<ImageSearchHit> parseImageSearchResponse(Object? body) {
  if (body is! Map) return const [];
  final error = body['error'];
  if (error is String && error.isNotEmpty) {
    throw ImageSearchException(
      error.toLowerCase().contains('quota')
          ? ImageSearchFailure.quota
          : ImageSearchFailure.badImage,
      error,
    );
  }
  final result = body['result'];
  if (result is! List) return const [];
  final hits = <ImageSearchHit>[];
  final seen = <String>{};
  for (final entry in result) {
    if (entry is! Map) continue;
    final anilist = entry['anilist'];
    var anilistId = 0;
    var native = '';
    var romaji = '';
    var english = '';
    if (anilist is num) {
      anilistId = anilist.toInt();
    } else if (anilist is Map) {
      anilistId = (anilist['id'] as num?)?.toInt() ?? 0;
      final title = anilist['title'];
      if (title is Map) {
        native = '${title['native'] ?? ''}';
        romaji = '${title['romaji'] ?? ''}';
        english = '${title['english'] ?? ''}';
      }
    }
    final episodeRaw = entry['episode'];
    final episode = episodeRaw is num
        ? episodeRaw
        : num.tryParse('${episodeRaw ?? ''}');
    final from = (entry['from'] as num?)?.toDouble() ?? 0;
    final hit = ImageSearchHit(
      anilistId: anilistId,
      nativeTitle: native,
      romajiTitle: romaji,
      englishTitle: english,
      episode: episode,
      fromSeconds: from,
      toSeconds: (entry['to'] as num?)?.toDouble() ?? from,
      similarity: (entry['similarity'] as num?)?.toDouble() ?? 0,
      previewImageUrl: '${entry['image'] ?? ''}',
      filename: '${entry['filename'] ?? ''}',
    );
    final key = '${hit.anilistId}|${hit.episode}|${hit.fromSeconds.round()}';
    if (!seen.add(key)) continue;
    hits.add(hit);
  }
  hits.sort((a, b) => b.similarity.compareTo(a.similarity));
  return hits;
}

abstract final class ImageSearchService {
  static const String _endpoint =
      'https://api.trace.moe/search?anilistInfo&cutBorders';

  /// Uploads [imageBytes] for scene matching. Throws
  /// [ImageSearchException] with a classified failure.
  static Future<List<ImageSearchHit>> searchByImage(
    List<int> imageBytes, {
    required String filename,
  }) async {
    if (imageBytes.isEmpty) {
      throw const ImageSearchException(ImageSearchFailure.badImage);
    }
    try {
      final response = await DioFactory.apiDio.post<Object?>(
        _endpoint,
        data: FormData.fromMap({
          'image': MultipartFile.fromBytes(imageBytes, filename: filename),
        }),
        options: Options(
          receiveTimeout: const Duration(seconds: 30),
          sendTimeout: const Duration(seconds: 30),
        ),
      );
      final hits = parseImageSearchResponse(response.data);
      if (hits.isEmpty) {
        throw const ImageSearchException(ImageSearchFailure.empty);
      }
      return hits;
    } on ImageSearchException {
      rethrow;
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status == 429 || status == 402) {
        throw const ImageSearchException(ImageSearchFailure.quota);
      }
      if (status == 400 || status == 413 || status == 415) {
        throw const ImageSearchException(ImageSearchFailure.badImage);
      }
      throw ImageSearchException(ImageSearchFailure.network, '$e');
    }
  }
}
