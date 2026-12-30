import 'package:flutter/material.dart';

import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/storage/storage.dart';

/// B384 (#24/#26): one persisted text setting as a
/// text field. Saves on submit and on focus loss;
/// secret fields are obscured and never echoed back
/// beyond the field itself. Empty means "not
/// configured" for every endpoint feature.
class EndpointField extends StatefulWidget {
  const EndpointField({
    super.key,
    required this.label,
    required this.settingKey,
    this.hint = '',
    this.secret = false,
    this.allowHttpKey,
  });

  final String label;
  final SettingKey<String> settingKey;
  final String hint;
  final bool secret;

  /// B387 (#15): when set, an http:// value shows the
  /// cleartext warning plus this opt-in checkbox
  /// (mirrors the S3 backup section); http stays
  /// refused until the user checks it.
  final SettingKey<bool>? allowHttpKey;

  @override
  State<EndpointField> createState() => _EndpointFieldState();
}

class _EndpointFieldState extends State<EndpointField> {
  late final TextEditingController _controller = TextEditingController(
    text: GStorage.getSetting(widget.settingKey),
  );
  final FocusNode _focus = FocusNode();
  late bool _allowHttp = widget.allowHttpKey == null
      ? false
      : GStorage.getSetting(widget.allowHttpKey!);

  bool get _isHttp =>
      _controller.text.trim().toLowerCase().startsWith('http://');

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _save();
    });
  }

  void _save() {
    GStorage.putSetting(widget.settingKey, _controller.text.trim());
  }

  @override
  void dispose() {
    _save();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _controller,
            focusNode: _focus,
            obscureText: widget.secret,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              labelText: widget.label,
              hintText: widget.hint.isEmpty ? null : widget.hint,
              border: const OutlineInputBorder(),
              isDense: true,
            ),
            onSubmitted: (_) => _save(),
            onChanged: (_) {
              if (widget.allowHttpKey != null) setState(() {});
            },
          ),
          if (widget.allowHttpKey != null && _isHttp) ...[
            const SizedBox(height: 6),
            Text(
              S.t('警告：HTTP 连接不加密，密钥与发送内容将明文传输，默认已拒绝连接'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _allowHttp,
              onChanged: (value) {
                setState(() => _allowHttp = value ?? false);
                GStorage.putSetting(widget.allowHttpKey!, _allowHttp);
              },
              title: Text(S.t('我了解风险，允许不安全 HTTP 连接')),
            ),
          ],
        ],
      ),
    );
  }
}

/// Section caption shared by the endpoint blocks.
class EndpointSectionTitle extends StatelessWidget {
  const EndpointSectionTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 8),
      child: Text(S.t(text), style: Theme.of(context).textTheme.titleSmall),
    );
  }
}
