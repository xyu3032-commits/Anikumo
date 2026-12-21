import 'package:flutter/material.dart';
import 'package:anikumo/bean/widget/error_widget.dart';

class MediaErrorWidget extends StatelessWidget {
  const MediaErrorWidget({
    super.key,
    required this.title,
    required this.errMsg,
    required this.icon,
    this.onRetry,
  });

  final String title;
  final String errMsg;
  final IconData icon;

  /// B347: media error surfaces had no way back short of
  /// leaving — callers that can reload pass this.
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Media surfaces stay black regardless of the app theme.
    return Theme(
      data: theme.copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: theme.colorScheme.primary,
          brightness: Brightness.dark,
        ),
      ),
      child: GeneralErrorWidget(
        title: title,
        errMsg: errMsg,
        icon: icon,
        compact: true,
        onRetry: onRetry,
      ),
    );
  }
}
