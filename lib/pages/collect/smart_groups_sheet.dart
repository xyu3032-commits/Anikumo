import 'package:flutter/material.dart';

import 'package:anikumo/bean/dialog/dialog.dart';
import 'package:anikumo/services/ai/ai_assistant_service.dart';
import 'package:anikumo/services/collect/collect_groups.dart';
import 'package:anikumo/services/collect/smart_groups.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B371 (#20): AI智能分组 preview — local tag clustering
/// proposals with per-group opt-in; nothing is created
/// until 确认建组. AI only renames, and only on request.
Future<bool> showSmartGroupsSheet(
  BuildContext context, {
  required CollectGroupsState state,
}) async {
  // B375: guest mode hides grouping entirely; hidden
  // works never enter proposals, so their titles can
  // neither show in the preview nor reach the AI rename.
  if (PrivacyGate.guestMode) return false;
  final hidden = PrivacySpace.hiddenChecker();
  final items = [
    for (final c in GStorage.collectibles.values)
      if (!hidden('anime:${c.bangumiItem.id}'))
        SmartGroupItem(
          id: c.bangumiItem.id,
          title: c.bangumiItem.nameCn.isEmpty
              ? c.bangumiItem.name
              : c.bangumiItem.nameCn,
          tags: [for (final t in c.bangumiItem.tags) t.name],
        ),
  ];
  final proposals = proposeSmartGroups(
    items,
    existingNames: state.groups.map((g) => g.name).toSet(),
  );
  if (!context.mounted) return false;
  if (proposals.isEmpty) {
    AnikumoDialog.showToast(
      context: context,
      message: S.t('收藏太少或标签太散，暂时分不出组'),
    );
    return false;
  }
  final selected = List<bool>.filled(proposals.length, true);
  var renaming = false;
  var renamed = false;
  final created = await showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    // B375: the sheet surface itself is painted from the
    // app theme, not the inner immersive Theme — without
    // this a light theme gave a white sheet under pale
    // immersive text (same fix family as collect_share_dialog).
    backgroundColor: ImmersivePalette.background,
    builder: (sheetContext) => StatefulBuilder(
      builder: (sheetContext, setState) {
        return Theme(
          data: immersiveHomeTheme(Theme.of(sheetContext)),
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    S.t('智能分组预览'),
                    style: const TextStyle(
                      color: ImmersivePalette.ink,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    S.t('按题材与情绪标签聚类，确认后才建组，不动你手动建的组'),
                    style: const TextStyle(
                      color: ImmersivePalette.muted,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: proposals.length,
                      itemBuilder: (context, index) {
                        final p = proposals[index];
                        return CheckboxListTile(
                          value: selected[index],
                          onChanged: (v) =>
                              setState(() => selected[index] = v ?? false),
                          title: Text(
                            p.name,
                            style: const TextStyle(
                              color: ImmersivePalette.ink,
                            ),
                          ),
                          subtitle: Text(
                            '${S.f('{} 部', [p.items.length])} · '
                            '${p.items.take(4).map((i) => i.title).join('、')}'
                            '${p.items.length > 4 ? '…' : ''}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: ImmersivePalette.muted,
                              fontSize: 12,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  Row(
                    children: [
                      TextButton.icon(
                        onPressed: renaming || renamed
                            ? null
                            : () async {
                                setState(() => renaming = true);
                                try {
                                  final reply =
                                      await AiAssistantService.generateText(
                                    smartGroupRenamePrompt(proposals),
                                    instructions:
                                        '你只负责给收藏分组起名，严格按格式输出。',
                                  );
                                  final n = applySmartGroupRenames(
                                    proposals,
                                    reply,
                                  );
                                  if (sheetContext.mounted) {
                                    AnikumoDialog.showToast(
                                      context: sheetContext,
                                      message: n > 0
                                          ? S.f('AI 已改名 {} 组', [n])
                                          : S.t('AI 没给出可用新名，保留本地组名'),
                                    );
                                  }
                                } catch (_) {
                                  if (sheetContext.mounted) {
                                    AnikumoDialog.showToast(
                                      context: sheetContext,
                                      message:
                                          S.t('AI 命名失败，保留本地组名'),
                                    );
                                  }
                                }
                                if (sheetContext.mounted) {
                                  setState(() {
                                    renaming = false;
                                    renamed = true;
                                  });
                                }
                              },
                        icon: const Icon(Icons.auto_awesome_outlined),
                        label: Text(
                          renaming ? S.t('AI 命名中…') : S.t('AI 命名'),
                        ),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: () => Navigator.of(sheetContext).pop(0),
                        child: Text(S.t('取消')),
                      ),
                      FilledButton(
                        onPressed: () {
                          final chosen = [
                            for (var i = 0; i < proposals.length; i++)
                              if (selected[i]) proposals[i],
                          ];
                          final n =
                              applySmartGroupProposals(state, chosen);
                          Navigator.of(sheetContext).pop(n);
                        },
                        child: Text(S.t('确认建组')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
  if (created == null || created <= 0) return false;
  await state.save();
  if (context.mounted) {
    AnikumoDialog.showToast(
      context: context,
      message: S.f('已建 {} 个智能分组', [created]),
    );
  }
  return true;
}
