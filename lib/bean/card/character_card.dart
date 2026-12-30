import 'package:flutter/material.dart';
import 'package:anikumo/bean/dialog/adaptive_bottom_sheet.dart';
import 'package:anikumo/bean/widget/bangumi_avatar.dart';
import 'package:anikumo/modules/characters/character_item.dart';
import 'package:anikumo/pages/info/character_page.dart';

class CharacterCard extends StatelessWidget {
  const CharacterCard({
    super.key,
    required this.characterItem,
  });

  final CharacterItem characterItem;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: BangumiAvatar(
        imageUrl: characterItem.avator.grid,
      ),
      title: Text(
        characterItem.name,
        overflow: TextOverflow.ellipsis,
        maxLines: 1,
      ),
      subtitle: characterItem.actorList.isNotEmpty
          ? Text(characterItem.actorList[0].name)
          : null,
      trailing: Text(characterItem.relation),
      onTap: () {
        showAdaptiveBottomSheet<void>(
      immersive: true,
          context: context,
          builder: (context) {
            return CharacterPage(
              characterID: characterItem.id,
              characterName: characterItem.name,
              characterRelation: characterItem.relation,
              // Batch 288 (#10): pass the actors themselves
              // (id included) so the character page can open
              // each voice actor's person page.
              actors: characterItem.actorList
                  .where((actor) => actor.name.trim().isNotEmpty)
                  .toList(),
            );
          },
        );
      },
    );
  }
}
