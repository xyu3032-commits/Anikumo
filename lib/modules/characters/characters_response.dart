import 'package:anikumo/request/config/api_endpoints.dart';
import 'package:anikumo/modules/characters/character_item.dart';

/// The response from [ApiEndpoints.bangumiInfoByID]
/// It contains a list of [CharacterItem]
/// It is used to show general information about seraval bangumi characters
class CharactersResponse {
  final List<CharacterItem> charactersList;

  CharactersResponse({
    required this.charactersList,
  });

  factory CharactersResponse.fromJson(List list) {
    // B379: per-character isolation — one malformed row
    // is skipped, the rest of the cast still shows.
    final resCharactersList = <CharacterItem>[];
    for (final item in list) {
      if (item is! Map) continue;
      try {
        resCharactersList.add(
          CharacterItem.fromJson(Map<String, dynamic>.from(item)),
        );
      } catch (_) {}
    }
    return CharactersResponse(
      charactersList: resCharactersList,
    );
  }

  factory CharactersResponse.fromTemplate() {
    return CharactersResponse(
      charactersList: [],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'charactersList': charactersList.map((e) => e.toJson()).toList(),
    };
  }
}
