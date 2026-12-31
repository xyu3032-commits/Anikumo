import 'package:flutter/material.dart';

import 'package:anikumo/bean/widget/anikumo_icons.dart';
import 'package:anikumo/services/ai/local_model.dart';
import 'package:anikumo/services/i18n/app_strings.dart';

/// B399-A: add-a-local-model sheet. The user supplies the
/// name and a direct model file URL (no bundled model, no
/// bundled source); credentialed URLs are refused and the
/// optional SHA-256 is verified after download. Returns
/// the created (not yet downloaded) model, or null.
Future<LocalModel?> showLocalModelAddSheet(BuildContext context) async {
  final nameController = TextEditingController();
  final urlController = TextEditingController();
  final shaController = TextEditingController();
  String? errorKey;
  final result = await showModalBottomSheet<LocalModel>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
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
                      Icon(
                        AnikumoIcons.download_rounded,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 9),
                      Text(
                        S.t('添加本地模型'),
                        style: Theme.of(sheetContext).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  const SizedBox(height: 9),
                  Text(
                    S.t(
                      '地址需为 http/https 直链，指向单个模型文件（如 .gguf、.onnx、.tflite）；应用不内置模型与模型源，请自行确认来源与许可。',
                    ),
                    style: Theme.of(sheetContext).textTheme.bodyMedium
                        ?.copyWith(
                          color: scheme.onSurfaceVariant,
                          height: 1.45,
                        ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: nameController,
                    decoration: InputDecoration(
                      labelText: S.t('模型名称'),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: urlController,
                    autocorrect: false,
                    enableSuggestions: false,
                    keyboardType: TextInputType.url,
                    decoration: InputDecoration(
                      labelText: S.t('模型文件地址'),
                      hintText: 'https://example.com/model.gguf',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: shaController,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      labelText: S.t('期望 SHA256（可选）'),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  if (errorKey != null) ...[
                    const SizedBox(height: 12),
                    Text(S.t(errorKey!), style: TextStyle(color: scheme.error)),
                  ],
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      const Spacer(),
                      TextButton(
                        onPressed: () => Navigator.pop(sheetContext),
                        child: Text(S.t('取消')),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () {
                          final name = nameController.text.trim();
                          final url = urlController.text.trim();
                          final error = name.isEmpty
                              ? '模型名称不能为空'
                              : validateLocalModelUrl(url) ??
                                    validateLocalModelSha256(
                                      shaController.text,
                                    );
                          if (error != null) {
                            setSheetState(() => errorKey = error);
                            return;
                          }
                          Navigator.pop(
                            sheetContext,
                            LocalModelStore.create(
                              name: name,
                              url: url,
                              expectedSha256: shaController.text,
                            ),
                          );
                        },
                        child: Text(S.t('开始下载')),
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
  nameController.dispose();
  urlController.dispose();
  shaController.dispose();
  return result;
}
