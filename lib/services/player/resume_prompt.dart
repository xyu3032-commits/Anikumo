import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/modules/history/history_module.dart';
import 'package:anikumo/navigation.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/library/user_library.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/player/history_playback_service.dart';
import 'package:anikumo/services/storage/storage.dart';

/// Batch 285 (#12): the cold-start resume prompt's
/// candidate — one half-watched episode of one work.
class ResumeCandidate {
  final int bangumiId;
  final String name;
  final int episode;
  final Duration progress;
  final DateTime lastWatchTime;

  const ResumeCandidate({
    required this.bangumiId,
    required this.name,
    required this.episode,
    required this.progress,
    required this.lastWatchTime,
  });

  /// Stable identity of this exact stopping point;
  /// dismissing the prompt records it so the same
  /// episode of the same work never prompts again.
  String get key => '$bangumiId:$episode';
}

/// Minimum in-episode progress for a record to count
/// as "in the middle of watching" rather than merely
/// opened. (History stores positions, not durations,
/// so a near-the-end position cannot be told apart
/// from a finished episode — 30 s in is the honest
/// signal available.)
const Duration resumeMinProgress = Duration(seconds: 30);

/// How long the last watch must have been left alone
/// before a cold start offers to resume it.
const Duration resumeIdleThreshold = Duration(hours: 12);

/// Extracts the resume candidate from one history
/// record, or null when its last episode was barely
/// started. Pure — unit-tested.
ResumeCandidate? resumeCandidateFromHistory(History history) {
  final episode = history.lastWatchEpisode;
  if (episode <= 0) return null;
  final progress = history.progresses[episode]?.progress;
  if (progress == null || progress < resumeMinProgress) return null;
  return ResumeCandidate(
    bangumiId: history.bangumiItem.id,
    name: bangumiDisplayTitle(history.bangumiItem),
    episode: episode,
    progress: progress,
    lastWatchTime: history.lastWatchTime,
  );
}

/// The newest record wins: the candidate is taken
/// from the single most recently watched history,
/// whatever work it belongs to. Pure — unit-tested.
ResumeCandidate? pickResumeCandidate(Iterable<History> histories) {
  History? newest;
  for (final history in histories) {
    if (newest == null ||
        history.lastWatchTime.isAfter(newest.lastWatchTime)) {
      newest = history;
    }
  }
  return newest == null ? null : resumeCandidateFromHistory(newest);
}

/// The full prompt gate. Pure — unit-tested.
bool shouldShowResumePrompt({
  required bool enabled,
  required bool shownThisSession,
  required ResumeCandidate? candidate,
  required DateTime now,
  required String dismissedKey,
}) {
  if (!enabled || shownThisSession || candidate == null) return false;
  if (dismissedKey == candidate.key) return false;
  return now.difference(candidate.lastWatchTime) >= resumeIdleThreshold;
}

/// Batch 285 (#12): shows the resume prompt at most
/// once per cold start, a few seconds after the main
/// shell is up (hooked from the init page's deferred
/// startup chain).
abstract final class ResumePromptService {
  static bool _shownThisSession = false;

  /// Test seam: resets the once-per-session latch.
  static void resetSessionLatch() => _shownThisSession = false;

  static Future<void> maybeShow() async {
    try {
      final candidate = pickResumeCandidate(GStorage.histories.values);
      final show = shouldShowResumePrompt(
        enabled: GStorage.getSetting(SettingsKeys.resumePromptEnabled),
        shownThisSession: _shownThisSession,
        candidate: candidate,
        now: DateTime.now(),
        dismissedKey:
            GStorage.getSetting(SettingsKeys.resumePromptDismissedKey),
      );
      if (!show || candidate == null) return;
      _shownThisSession = true;

      // The history record the continue action reopens.
      History? target;
      for (final history in GStorage.histories.values) {
        if (history.bangumiItem.id == candidate.bangumiId &&
            history.lastWatchEpisode == candidate.episode) {
          if (target == null ||
              history.lastWatchTime.isAfter(target.lastWatchTime)) {
            target = history;
          }
        }
      }
      if (target == null) return;

      final resume = await AnikumoDialog.show<bool>(
        builder: (context) => AlertDialog(
          title: Text(S.t('继续上次观看')),
          content: Text(
            S.f('《{}》第 {} 集 · 已看到 {}', [
              candidate.name,
              candidate.episode,
              _formatProgress(candidate.progress),
            ]),
          ),
          actions: [
            TextButton(
              onPressed: () => AnikumoDialog.dismiss(popWith: false),
              child: Text(
                S.t('忽略'),
                style:
                    TextStyle(color: Theme.of(context).colorScheme.outline),
              ),
            ),
            TextButton(
              onPressed: () => AnikumoDialog.dismiss(popWith: true),
              child: Text(S.t('继续观看')),
            ),
          ],
        ),
      );

      if (resume != true) {
        // Dismissed (button, barrier or back): remember
        // this exact candidate so it never prompts again.
        await GStorage.putSetting(
          SettingsKeys.resumePromptDismissedKey,
          candidate.key,
        );
        await GStorage.putSetting(
          SettingsKeys.resumePromptDismissedMs,
          DateTime.now().millisecondsSinceEpoch,
        );
        return;
      }

      final navContext = rootNavigatorKey.currentContext;
      if (navContext == null || !navContext.mounted) return;
      final result = await inject<HistoryPlaybackService>().open(target);
      if (!navContext.mounted) return;
      switch (result) {
        case HistoryPlaybackReady(:final args):
          await navContext.pushNamed('/video/', arguments: args);
        case HistoryPlaybackUnavailable(:final reason):
          AnikumoDialog.showToast(message: reason);
      }
    } catch (e, stackTrace) {
      // A prompt must never break startup.
      AnikumoLogger().w(
        'ResumePrompt: check failed',
        error: e,
        stackTrace: stackTrace,
      );
    }
  }

  static String _formatProgress(Duration duration) {
    final minutes =
        duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds =
        duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    return duration.inHours > 0
        ? '${duration.inHours}:$minutes:$seconds'
        : '$minutes:$seconds';
  }
}
