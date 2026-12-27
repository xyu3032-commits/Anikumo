import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'package:anikumo/services/library/cover_repair.dart';

/// B356 (#32): shows the cached repaired cover for
/// [repairKey] when one is registered, else [fallback]
/// (the original cover widget). Rebuilds when repairs
/// change, so generating/reverting reflects immediately.
class RepairedCover extends StatelessWidget {
  const RepairedCover({
    super.key,
    required this.repairKey,
    required this.width,
    required this.height,
    required this.fallback,
  });

  final String? repairKey;
  final double width;
  final double height;
  final Widget fallback;

  static Future<String>? _documentsPath;

  @override
  Widget build(BuildContext context) {
    final key = repairKey;
    if (key == null || key.isEmpty) return fallback;
    return ValueListenableBuilder<int>(
      valueListenable: CoverRepairStore.revision,
      builder: (context, _, _) {
        final entry = CoverRepairStore.entryOf(key);
        if (entry == null) return fallback;
        _documentsPath ??= getApplicationDocumentsDirectory().then(
          (dir) => dir.path,
        );
        return FutureBuilder<String>(
          future: _documentsPath,
          builder: (context, snapshot) {
            final docs = snapshot.data;
            if (docs == null) return fallback;
            return Image.file(
              File('$docs/cover_repairs/${entry.fileName}'),
              width: width,
              height: height,
              fit: BoxFit.cover,
              errorBuilder: (context, _, _) => fallback,
            );
          },
        );
      },
    );
  }
}
