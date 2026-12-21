import 'dart:math';

/// Batch 314 (#28): random-episode draw logic.
///
/// Candidates are assembled by the page from the user's
/// own shelves (anime collectibles + watch history, film
/// favorites); this file owns only the filtering and the
/// draw so both are unit-testable without storage.
enum RandomZone { all, anime, film }

class RandomCandidate {
  const RandomCandidate({
    required this.zone,
    required this.title,
    required this.coverUrl,
    required this.episodeCount,
    required this.collectType,
    this.watchedEpisodes = const {},
  });

  /// 'anime' or 'film'.
  final String zone;
  final String title;
  final String coverUrl;

  /// Known episode count; 0 = unknown (draw then picks
  /// episode 1 rather than inventing a count).
  final int episodeCount;

  /// Anime collect type (1 在看 / 2 想看 / 3 搁置 /
  /// 4 看过 / 5 抛弃); film favorites use 1.
  final int collectType;

  /// Episodes already watched (from history progress).
  final Set<int> watchedEpisodes;

  bool get finished =>
      collectType == 4 ||
      (episodeCount > 0 && watchedEpisodes.length >= episodeCount);
}

class RandomDraw {
  const RandomDraw({required this.candidate, required this.episode});

  final RandomCandidate candidate;

  /// 1-based episode to open.
  final int episode;
}

abstract final class RandomEpisodePicker {
  /// Filters [pool] by zone and the exclude-finished
  /// toggle. Abandoned (type 5) works never enter the
  /// pool — the user explicitly dropped them.
  static List<RandomCandidate> filter(
    List<RandomCandidate> pool, {
    required RandomZone zone,
    required bool excludeFinished,
  }) {
    return [
      for (final c in pool)
        if (c.collectType != 5 &&
            (zone == RandomZone.all || c.zone == zone.name) &&
            (!excludeFinished || !c.finished))
          c,
    ];
  }

  /// Draws one candidate + episode. Unwatched episodes
  /// are preferred when the count is known; a fully
  /// watched work (only reachable with excludeFinished
  /// off) draws any episode. Returns null on empty pool.
  static RandomDraw? draw(
    List<RandomCandidate> pool, {
    required RandomZone zone,
    required bool excludeFinished,
    Random? random,
  }) {
    final candidates = filter(
      pool,
      zone: zone,
      excludeFinished: excludeFinished,
    );
    if (candidates.isEmpty) return null;
    final rng = random ?? Random();
    final candidate = candidates[rng.nextInt(candidates.length)];
    return RandomDraw(
      candidate: candidate,
      episode: pickEpisode(candidate, rng),
    );
  }

  static int pickEpisode(RandomCandidate candidate, Random rng) {
    final count = candidate.episodeCount;
    if (count <= 0) return 1;
    final unwatched = [
      for (var ep = 1; ep <= count; ep++)
        if (!candidate.watchedEpisodes.contains(ep)) ep,
    ];
    final options = unwatched.isEmpty
        ? [for (var ep = 1; ep <= count; ep++) ep]
        : unwatched;
    return options[rng.nextInt(options.length)];
  }
}
