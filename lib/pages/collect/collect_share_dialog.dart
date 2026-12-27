import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'package:anikumo/bean/dialog/dialog_helper.dart';
import 'package:anikumo/pages/collect/collect_controller.dart';
import 'package:anikumo/request/apis/bangumi_api.dart';
import 'package:anikumo/services/collect/collect_groups.dart';
import 'package:anikumo/services/collect/collect_share_code.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/privacy/app_lock.dart';
import 'package:anikumo/services/privacy/privacy_space.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// Batch 358 (#38): collect-group share code dialogs.
/// Export shows the code (+ QR while it fits); import
/// accepts paste or scan, previews, and merges without
/// overwriting local collect types or group names.

/// B367: dialogs opened from the immersive collect-groups
/// page inherited the app theme (light surfaces under the
/// page's dark palette). Wrap every dialog in the same
/// immersive theme the page itself uses; the inner Builder
/// rebinds dialogContext so Theme.of(dialogContext) inside
/// resolves to the immersive theme too.
Widget _immersiveDialog(BuildContext context, WidgetBuilder builder) => Theme(
  data: immersiveHomeTheme(Theme.of(context)),
  child: Builder(builder: builder),
);

/// B367: import single-flight — re-entering while an
/// import is running created duplicate groups.
bool _importBusy = false;

Future<void> showGroupShareCode(
  BuildContext context, {
  required CollectGroup group,
  required CollectGroupsState state,
}) async {
  // B376 (M1): a share code must never carry privacy-
  // hidden works (or anything at all in guest mode) —
  // the recipient would learn titles the space hides.
  if (PrivacyGate.guestMode) return;
  final hidden = PrivacySpace.hiddenChecker();
  final items = <ShareGroupItem>[];
  for (final entry in state.groupOf.entries) {
    if (!entry.value.contains(group.id)) continue;
    if (!entry.key.startsWith('anime:')) continue;
    if (hidden(entry.key)) continue;
    final id = int.tryParse(entry.key.substring(6)) ?? 0;
    final collectible = GStorage.collectibles.get(id);
    if (collectible == null) continue;
    items.add(
      ShareGroupItem(
        bangumiId: id,
        title: collectible.bangumiItem.nameCn.isNotEmpty
            ? collectible.bangumiItem.nameCn
            : collectible.bangumiItem.name,
        type: collectible.type,
      ),
    );
  }
  if (items.isEmpty) {
    AnikumoDialog.showToast(message: S.t('这个分组还没有作品，先加入作品再分享'));
    return;
  }
  final code = encodeCollectShareCode(
    ShareGroupPayload(
      name: group.name,
      colorValue: group.colorValue,
      items: items,
    ),
  );
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => _immersiveDialog(
      dialogContext,
      (dialogContext) => AlertDialog(
        title: Text(S.f('分享分组「{}」', [group.name])),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (shareCodeFitsQr(code)) ...[
                QrImageView(
                  data: code,
                  version: QrVersions.auto,
                  size: 220,
                  backgroundColor: Colors.white,
                ),
                const SizedBox(height: 12),
              ] else
                Text(
                  S.t('作品较多，二维码放不下，请复制分享码发送'),
                  style: Theme.of(dialogContext).textTheme.bodySmall,
                ),
              SelectableText(
                code,
                style: Theme.of(dialogContext).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              Text(
                S.t('对方在收藏分组页粘贴或扫码即可导入，不经过服务器'),
                style: Theme.of(dialogContext).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(S.t('关闭')),
          ),
          FilledButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: code));
              if (dialogContext.mounted) {
                AnikumoDialog.showToast(message: S.t('分享码已复制'));
              }
            },
            child: Text(S.t('复制分享码')),
          ),
        ],
      ),
    ),
  );
}

/// Returns true when an import landed (caller reloads).
Future<bool> importGroupShareCode(
  BuildContext context, {
  required CollectGroupsState state,
}) async {
  if (_importBusy) return false;
  _importBusy = true;
  try {
    return await _importGroupShareCode(context, state: state);
  } finally {
    _importBusy = false;
  }
}

Future<bool> _importGroupShareCode(
  BuildContext context, {
  required CollectGroupsState state,
}) async {
  final ctrl = TextEditingController();
  final raw = await showDialog<String>(
    context: context,
    builder: (dialogContext) => _immersiveDialog(
      dialogContext,
      (dialogContext) => AlertDialog(
        title: Text(S.t('导入分享码')),
        content: TextField(
          controller: ctrl,
          maxLines: 4,
          decoration: InputDecoration(
            hintText: S.t('粘贴对方的分享码'),
            border: const OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              final scanned = await context.pushNamed<Object?>(
                '/search/scan/',
                arguments: 'raw',
              );
              if (scanned is String && dialogContext.mounted) {
                Navigator.of(dialogContext).pop(scanned);
              }
            },
            child: Text(S.t('扫码')),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(ctrl.text),
            child: Text(S.t('预览')),
          ),
        ],
      ),
    ),
  );
  ctrl.dispose();
  if (raw == null || !context.mounted) return false;
  final payload = decodeCollectShareCode(raw);
  if (payload == null) {
    AnikumoDialog.showToast(message: S.t('这不是有效的收藏分享码'));
    return false;
  }
  final localIds = GStorage.collectibles.keys.cast<int>().toSet();
  final split = splitShareImport(payload, localIds);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => _immersiveDialog(
      dialogContext,
      (dialogContext) => AlertDialog(
        title: Text(S.f('导入分组「{}」？', [payload.name])),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                S.f('共 {} 部作品：已有 {} 部（保留本地状态），新增 {} 部', [
                  payload.items.length,
                  split.existing.length,
                  split.missing.length,
                ]),
              ),
              const SizedBox(height: 8),
              for (final item in payload.items.take(30))
                Text(
                  '· ${item.title.isEmpty ? '#${item.bangumiId}' : item.title}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              if (payload.items.length > 30)
                Text(S.f('…等 {} 部', [payload.items.length])),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(S.t('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(S.t('导入')),
          ),
        ],
      ),
    ),
  );
  if (confirmed != true || !context.mounted) return false;

  final controller = inject<CollectController>();
  var added = 0;
  var failed = 0;
  for (final item in split.missing) {
    final detail = await BangumiApi.getBangumiInfoByID(item.bangumiId);
    if (detail == null) {
      failed++;
      continue;
    }
    await controller.addCollect(detail, type: item.type);
    added++;
  }
  final group = state.addGroup(
    uniqueGroupName(payload.name, state.groups.map((g) => g.name)),
    payload.colorValue,
  );
  for (final item in payload.items) {
    if (GStorage.collectibles.get(item.bangumiId) != null) {
      state.assign(
        CollectGroupsState.itemKey('anime', item.bangumiId),
        group.id,
        true,
      );
    }
  }
  await state.save();
  AnikumoDialog.showToast(
    message: failed == 0
        ? S.f('已导入分组，新增 {} 部作品', [added])
        : S.f('已导入分组，新增 {} 部，{} 部取不到资料已跳过', [added, failed]),
  );
  return true;
}
