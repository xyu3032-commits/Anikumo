import 'package:flutter/material.dart';

import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/ai/ai_assistant.dart';
import 'package:anikumo/services/ai/ai_assistant_service.dart';
import 'package:anikumo/services/i18n/app_strings.dart';

/// Batch 318: add-your-own-provider sheet, shared by the
/// assistant page (key icon) and the settings AI section
/// so both show identical state. Fully custom: provider
/// base URL, key, model name and wire format
/// (Responses / Chat Completions), prefilled with
/// OpenMinds + gpt-6.1-sol so filling just the key works.
/// A filled key goes direct and wins over the relay;
/// clearing it returns to the auto-rotating relay.
/// Returns true when something was saved or cleared.
Future<bool> showAiKeySheet(BuildContext context) async {
  final baseController = TextEditingController(
    text: AiAssistantService.baseUrl,
  );
  final keyController = TextEditingController(text: AiAssistantService.userKey);
  final modelController = TextEditingController(
    text: AiAssistantService.storedModelName,
  );
  var format = AiAssistantService.apiFormat;
  var choice = AiAssistantService.modelChoice;
  final usingOwn = AiAssistantService.usingUserKey;
  final action = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) {
      final scheme = Theme.of(sheetContext).colorScheme;
      return StatefulBuilder(
        builder: (sheetContext, setSheetState) => SafeArea(
          child: SingleChildScrollView(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                18,
                20,
                18 + MediaQuery.viewInsetsOf(sheetContext).bottom,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(AnikumoIcons.key_rounded, color: scheme.primary),
                      const SizedBox(width: 9),
                      Text(
                        S.t('添加自己的 key'),
                        style: Theme.of(sheetContext).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  const SizedBox(height: 9),
                  Text(
                    S.t(
                      usingOwn
                          ? '已用自己的 key 直连，不受应用额度限制'
                          : '未填时走应用中转（模型可选）；填了直连，优先用你的',
                    ),
                    style: Theme.of(sheetContext).textTheme.bodyMedium
                        ?.copyWith(
                          color: scheme.onSurfaceVariant,
                          height: 1.45,
                        ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    S.t('模型选择'),
                    style: Theme.of(sheetContext).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 8),
                  SegmentedButton<AiModelChoice>(
                    segments: [
                      for (final option in AiModelChoice.values)
                        ButtonSegment(
                          value: option,
                          label: Text(S.t(aiModelChoiceLabelKey(option))),
                        ),
                    ],
                    selected: {choice},
                    onSelectionChanged: (selection) =>
                        setSheetState(() => choice = selection.first),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    S.t('仅在中转通道生效；填了自己的 key 仍直连优先'),
                    style: Theme.of(sheetContext).textTheme.bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: baseController,
                    autocorrect: false,
                    enableSuggestions: false,
                    keyboardType: TextInputType.url,
                    decoration: InputDecoration(
                      labelText: S.t('模型商接口地址'),
                      hintText: 'https://openminds.one/v1',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: keyController,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      labelText: S.t('自己的模型商 key'),
                      hintText: S.t('粘贴 key，清空则回到中转通道'),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: modelController,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      labelText: S.t('模型名（可选）'),
                      hintText: kAiAssistantDefaultModel,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    S.t('接口格式'),
                    style: Theme.of(sheetContext).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 8),
                  SegmentedButton<AiApiFormat>(
                    segments: [
                      ButtonSegment(
                        value: AiApiFormat.responses,
                        label: Text(S.t('Responses 格式')),
                      ),
                      ButtonSegment(
                        value: AiApiFormat.chatCompletions,
                        label: Text(S.t('Chat Completions 格式')),
                      ),
                    ],
                    selected: {format},
                    onSelectionChanged: (selection) =>
                        setSheetState(() => format = selection.first),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      if (usingOwn)
                        TextButton(
                          onPressed: () => Navigator.pop(sheetContext, 'clear'),
                          child: Text(S.t('清除 key')),
                        ),
                      const Spacer(),
                      TextButton(
                        onPressed: () => Navigator.pop(sheetContext),
                        child: Text(S.t('取消')),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () => Navigator.pop(sheetContext, 'save'),
                        child: Text(S.t('保存')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
  if (action == 'save') {
    await AiAssistantService.saveModelChoice(choice);
    await AiAssistantService.saveUserKey(
      keyController.text,
      model: modelController.text,
      baseUrl: baseController.text,
      format: format,
    );
    return true;
  }
  if (action == 'clear') {
    await AiAssistantService.saveModelChoice(choice);
    await AiAssistantService.saveUserKey('');
    return true;
  }
  return false;
}
