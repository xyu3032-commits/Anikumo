import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:anikumo/bean/widget/anikumo_menu.dart';
import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/modules/bangumi/bangumi_item.dart';
import 'package:anikumo/modules/collect/collect_type.dart';
import 'package:anikumo/pages/collect/collect_controller.dart';
import 'package:anikumo/bean/widget/anikumo_icons.dart';

class CollectButton extends StatefulWidget {
  const CollectButton({
    super.key,
    required this.bangumiItem,
    this.color = Colors.white,
    this.onOpen,
    this.onClose,
  }) : _isExtended = false;

  const CollectButton.extend({
    super.key,
    required this.bangumiItem,
    this.color = Colors.white,
    this.onOpen,
    this.onClose,
  }) : _isExtended = true;

  final BangumiItem bangumiItem;
  final Color color;
  final bool _isExtended;
  final VoidCallback? onOpen;
  final VoidCallback? onClose;

  @override
  State<CollectButton> createState() => _CollectButtonState();
}

class _CollectButtonState extends State<CollectButton> {
  final _collectController = inject<CollectController>();
  // B347: the local type only changes after the Bangumi sync
  // round-trip, so reopening the menu and picking the same
  // type again re-synced and appended a duplicate change log.
  bool _selecting = false;

  String _labelFor(CollectType type) =>
      S.t(type == CollectType.none ? '未追' : type.label);

  IconData _iconFor(CollectType type) => switch (type) {
    CollectType.none => AnikumoIcons.favorite_border,
    CollectType.watching => AnikumoIcons.favorite,
    CollectType.planToWatch => AnikumoIcons.star_rounded,
    CollectType.onHold => AnikumoIcons.pending_actions,
    CollectType.watched => AnikumoIcons.done,
    CollectType.abandoned => AnikumoIcons.heart_broken,
  };

  Future<void> _selectType(CollectType type) async {
    if (_selecting ||
        !mounted ||
        type.value == _collectController.getCollectType(widget.bangumiItem)) {
      return;
    }
    setState(() => _selecting = true);
    try {
      await _collectController.addCollect(widget.bangumiItem, type: type.value);
    } finally {
      if (mounted) setState(() => _selecting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final collectType = CollectType.fromValue(
      _collectController.getCollectType(widget.bangumiItem),
    );
    return AnikumoMenuButton(
      onClose: widget.onClose,
      onOpen: widget.onOpen,
      crossAxisUnconstrained: false,
      builder: (context, toggle) => widget._isExtended
          ? FilledButton.icon(
              onPressed: toggle,
              icon: Icon(_iconFor(collectType)),
              label: Text(_labelFor(collectType)),
            )
          : IconButton(
              onPressed: toggle,
              tooltip: _labelFor(collectType),
              icon: Icon(_iconFor(collectType), color: widget.color),
            ),
      menuChildren: [
        for (final type in CollectType.values)
          AnikumoMenuItem(
            label: _labelFor(type),
            selected: type == collectType,
            onPressed: _selecting ? null : () => _selectType(type),
          ),
      ],
    );
  }
}
