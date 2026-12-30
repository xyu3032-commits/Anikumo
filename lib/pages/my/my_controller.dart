import 'dart:async';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/modules/my/watch_stats.dart';
import 'package:anikumo/modules/danmaku/danmaku_shield_rule.dart';
import 'package:anikumo/repositories/danmaku_shield_repository.dart';
import 'package:anikumo/repositories/download_repository.dart';
import 'package:anikumo/repositories/history_repository.dart';
import 'package:anikumo/services/danmaku/shield_word_subscription.dart';
import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/privacy/spoiler_text_guard.dart';
import 'package:anikumo/services/update/auto_updater.dart';
import 'package:mobx/mobx.dart';

part 'my_controller.g.dart';

class MyController = _MyController with _$MyController;

abstract class _MyController with Store {
  _MyController(
    this._historyRepository,
    this._downloadRepository,
    this._shieldRepository,
  );

  final IHistoryRepository _historyRepository;
  final IDownloadRepository _downloadRepository;
  final IDanmakuShieldRepository _shieldRepository;

  @observable
  WatchStats watchStats = const WatchStats();

  static const Duration _refreshDebounce = Duration(milliseconds: 300);

  int _viewerCount = 0;
  final List<StreamSubscription<void>> _subscriptions = [];
  Timer? _refreshDebounceTimer;

  // Route swaps can briefly attach two page instances.
  void attach() {
    _viewerCount++;
    if (_subscriptions.isEmpty) {
      for (final changes in [
        _historyRepository.changes,
        _downloadRepository.changes,
      ]) {
        _subscriptions.add(changes.listen((_) => _scheduleRefresh()));
      }
    }
    _refresh();
  }

  void detach() {
    if (--_viewerCount > 0) {
      return;
    }
    _refreshDebounceTimer?.cancel();
    _refreshDebounceTimer = null;
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    _subscriptions.clear();
  }

  void _scheduleRefresh() {
    // Coalesce frequent playback history writes.
    _refreshDebounceTimer?.cancel();
    _refreshDebounceTimer = Timer(_refreshDebounce, _refresh);
  }

  @action
  void _refresh() {
    watchStats = WatchStats.from(
      histories: _historyRepository.getAllHistories(),
      downloadRecords: _downloadRepository.getAllRecords(),
    );
  }

  @observable
  ObservableList<String> shieldList = ObservableList.of([]);

  StreamSubscription<DanmakuShieldChange>? _shieldSubscription;

  // B376: precompiled shield rules. isDanmakuBlocked runs
  // per danmaku and used to re-merge the word lists and
  // recompile every /regex/ rule on each call. The merged
  // list + compiled patterns are cached and rebuilt only
  // when the manual list refreshes (_shieldManualRevision)
  // or the subscriptions change (their revision notifier).
  // Each entry is (plainWord, regex): exactly one is set.
  int _shieldManualRevision = 0;
  (int, int)? _shieldCacheKey;
  List<(String?, RegExp?)> _shieldCompiled = const [];

  List<(String?, RegExp?)> _compiledShieldRules() {
    final key = (
      _shieldManualRevision,
      ShieldWordSubscriptions.instance.revision.value,
    );
    if (_shieldCacheKey == key) return _shieldCompiled;
    final compiled = <(String?, RegExp?)>[];
    for (final item in ShieldWordListCodec.mergeWords(
      shieldList,
      ShieldWordSubscriptions.instance.subscriptions,
    )) {
      if (item.isEmpty) continue;
      if (item.startsWith('/') && item.endsWith('/')) {
        if (item.length <= 2) continue;
        final pattern = item.substring(1, item.length - 1);
        try {
          compiled.add((null, RegExp(pattern)));
        } catch (_) {
          // Logged once per word-list change instead of
          // once per danmaku; the rule stays inert either
          // way, exactly as before.
          AnikumoLogger().e(
            'Danmaku: invalid danmaku shield regex pattern: $pattern',
          );
        }
      } else {
        compiled.add((item, null));
      }
    }
    _shieldCacheKey = key;
    _shieldCompiled = compiled;
    return compiled;
  }

  bool isDanmakuBlocked(String? danmaku) {
    if (danmaku == null || danmaku.isEmpty) return false;
    // Batch 358 (#39): spoiler-looking danmaku is
    // covered by not rendering it (canvas text has no
    // tap-to-reveal lane).
    if (SpoilerTextGuard.shouldMask(danmaku)) return true;
    for (final (word, regex) in _compiledShieldRules()) {
      if (regex != null) {
        if (regex.hasMatch(danmaku)) return true;
      } else if (word != null && danmaku.contains(word)) {
        return true;
      }
    }
    return false;
  }

  Future<void> loadShieldList() async {
    // Keep this subscription alive during playback.
    _shieldSubscription ??= _shieldRepository.changes.listen(
      (_) => _refreshShieldList(),
    );
    _refreshShieldList();
    try {
      await _shieldRepository.initialize();
    } catch (e) {
      AnikumoLogger().e(
        'Danmaku: failed to initialize shield sync state',
        error: e,
      );
    }
  }

  void _refreshShieldList() {
    // B376: invalidate the precompiled shield cache.
    _shieldManualRevision++;
    runInAction(() {
      shieldList
        ..clear()
        ..addAll(_shieldRepository.getRules());
    });
  }

  Future<bool> addShieldList(String rawItem) async {
    final item = rawItem.trim();
    final error = DanmakuShieldRule.validate(item);
    if (error != null) {
      AnikumoDialog.showToast(
        message: switch (error) {
          DanmakuShieldRuleError.empty => S.t('请输入关键词'),
          DanmakuShieldRuleError.tooLong => S.t('关键词过长'),
        },
      );
      return false;
    }
    // B389: /regex/ rules must compile (and be non-empty)
    // before entering the list; inert rules only confuse.
    if (ShieldWordListCodec.isInvalidRegexRule(item)) {
      AnikumoDialog.showToast(
        message: S.t('正则表达式无效，请检查 /…/ 格式'),
      );
      return false;
    }
    return _saveShieldRule(item, deleted: false);
  }

  Future<bool> removeShieldList(String item) =>
      _saveShieldRule(item, deleted: true);

  Future<bool> _saveShieldRule(String item, {required bool deleted}) async {
    try {
      final changed = await _shieldRepository.setRule(item, deleted: deleted);
      if (!changed && !deleted) {
        AnikumoDialog.showToast(message: S.t('已存在该关键词'));
        return false;
      }
      return true;
    } catch (e) {
      AnikumoLogger().e('Danmaku: failed to save shield rule', error: e);
      AnikumoDialog.showToast(message: S.t('屏蔽规则保存失败，请重试'));
      return false;
    }
  }

  Future<bool> checkUpdate({String type = 'manual'}) async {
    try {
      final autoUpdater = AutoUpdater();

      if (type == 'manual') {
        await autoUpdater.manualCheckForUpdates();
      } else {
        await autoUpdater.autoCheckForUpdates();
      }

      return true;
    } catch (err) {
      AnikumoLogger().e('Update: check update failed', error: err);
      if (type == 'manual') {
        AnikumoDialog.showToast(message: S.t('检查更新失败，请稍后重试'));
      }
      return false;
    }
  }
}
