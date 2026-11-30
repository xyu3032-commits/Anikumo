import 'package:anikumo/modules/character/character_full_item.dart';

/// Batch 288 (#10): 人物 (person) data from Bangumi's
/// public API — the endpoints the official OpenAPI spec
/// (bangumi/api, open-api/v0.yaml) defines for persons:
///
///   GET /v0/persons/{person_id}            → PersonDetail
///   GET /v0/persons/{person_id}/characters → PersonCharacter[]
///   GET /v0/persons/{person_id}/subjects   → v0_RelatedSubject[]
///
/// Parsing is defensive on purpose: the characters
/// endpoint nests its character/subject objects in a
/// shape that has shifted across API revisions, so the
/// factories accept the documented nesting plus flat
/// fallbacks instead of throwing — a row that cannot be
/// understood is skipped, never fabricated.
class PersonFullItem {
  final int id;
  final String name;
  final String nameCn;
  final String summary;
  final String image;
  final List<String> careers;
  final List<CharacterInfoField> infobox;

  const PersonFullItem({
    required this.id,
    required this.name,
    required this.nameCn,
    required this.summary,
    required this.image,
    required this.careers,
    required this.infobox,
  });

  factory PersonFullItem.fromTemplate() => const PersonFullItem(
        id: 0,
        name: '',
        nameCn: '',
        summary: '',
        image: '',
        careers: [],
        infobox: [],
      );

  factory PersonFullItem.fromJson(Map<String, dynamic> json) {
    final fields = _parseInfobox(json['infobox']);
    var nameCn = _text(json['nameCN'] ?? json['name_cn']);
    if (nameCn.isEmpty) {
      nameCn = fields
              .where((field) => field.key == '简体中文名')
              .map((field) => field.value)
              .firstOrNull ??
          '';
    }
    final images = json['images'];
    return PersonFullItem(
      id: json['id'] is num ? (json['id'] as num).toInt() : 0,
      name: _text(json['name']),
      nameCn: nameCn,
      summary: _text(json['summary']),
      image: images is Map
          ? ['large', 'medium', 'small', 'grid']
              .map((size) => _text(images[size]))
              .firstWhere((url) => url.isNotEmpty, orElse: () => '')
          : '',
      careers: [
        if (json['career'] is List)
          for (final c in json['career'] as List)
            if (_text(c).isNotEmpty) _text(c),
      ],
      infobox: List.unmodifiable(fields),
    );
  }

  static String _text(Object? value) =>
      value is String || value is num ? value.toString().trim() : '';

  /// The v0 infobox shape: [{key, value}] where value is
  /// a string or a list of strings / {k, v} pairs (the
  /// same shape CharacterFullItem parses for /p1, whose
  /// variant key is `values` — accept both).
  static List<CharacterInfoField> _parseInfobox(Object? raw) {
    if (raw is! List) return const [];
    final fields = <CharacterInfoField>[];
    for (final entry in raw) {
      if (entry is! Map) continue;
      final key = _text(entry['key']);
      final rawValues = entry['values'] ?? entry['value'];
      if (key.isEmpty) continue;
      final values = rawValues is List ? rawValues : [rawValues];
      final parts = <String>[];
      for (final value in values) {
        final text = _text(value is Map ? value['v'] : value);
        if (text.isEmpty) continue;
        final label = value is Map ? _text(value['k']) : '';
        parts.add(label.isEmpty ? text : '$label：$text');
      }
      if (parts.isEmpty) continue;
      fields.add(CharacterInfoField(key: key, value: parts.join(' / ')));
    }
    return fields;
  }
}

/// One row of /v0/persons/{id}/characters: a character
/// this person voices/performs, in one subject.
class PersonCharacterEntry {
  final int characterId;
  final String characterName;
  final String characterImage;
  final int subjectId;
  final String subjectName;
  final String subjectNameCn;

  /// The person's role for this character (the
  /// endpoint's `staff` / `relation` wording, e.g. 主角）.
  final String role;

  const PersonCharacterEntry({
    required this.characterId,
    required this.characterName,
    required this.characterImage,
    required this.subjectId,
    required this.subjectName,
    required this.subjectNameCn,
    required this.role,
  });

  /// Expands a response list: each element carries one
  /// subject plus either a single `character` object or
  /// a `characters` array; a flat element that already
  /// looks like a character is taken as-is.
  static List<PersonCharacterEntry> listFromJson(List<dynamic> raw) {
    final entries = <PersonCharacterEntry>[];
    for (final element in raw) {
      if (element is! Map) continue;
      final map = Map<String, dynamic>.from(element);
      final subject = map['subject'] is Map
          ? Map<String, dynamic>.from(map['subject'] as Map)
          : const <String, dynamic>{};
      final characters = <Map<String, dynamic>>[];
      if (map['character'] is Map) {
        characters.add(Map<String, dynamic>.from(map['character'] as Map));
      } else if (map['characters'] is List) {
        for (final c in map['characters'] as List) {
          if (c is Map) characters.add(Map<String, dynamic>.from(c));
        }
      } else if (map['subject'] == null && map['name'] != null) {
        characters.add(map);
      }
      for (final character in characters) {
        final entry = _fromParts(map, subject, character);
        if (entry != null) entries.add(entry);
      }
    }
    return entries;
  }

  static PersonCharacterEntry? _fromParts(
    Map<String, dynamic> element,
    Map<String, dynamic> subject,
    Map<String, dynamic> character,
  ) {
    final characterId = character['id'] is num
        ? (character['id'] as num).toInt()
        : 0;
    final characterName = PersonFullItem._text(character['name']);
    if (characterId == 0 && characterName.isEmpty) return null;
    final images = character['images'];
    return PersonCharacterEntry(
      characterId: characterId,
      characterName: characterName,
      characterImage: images is Map
          ? ['grid', 'medium', 'small', 'large']
              .map((size) => PersonFullItem._text(images[size]))
              .firstWhere((url) => url.isNotEmpty, orElse: () => '')
          : '',
      subjectId: subject['id'] is num ? (subject['id'] as num).toInt() : 0,
      subjectName: PersonFullItem._text(subject['name']),
      subjectNameCn: PersonFullItem._text(
        subject['name_cn'] ?? subject['nameCn'],
      ),
      role: PersonFullItem._text(
        element['staff'] ?? element['relation'] ?? character['relation'],
      ),
    );
  }
}

/// One row of /v0/persons/{id}/subjects: a work this
/// person took part in, with their staff role.
class PersonSubjectEntry {
  final int id;
  final String name;
  final String nameCn;
  final int type;
  final String image;
  final String staff;

  const PersonSubjectEntry({
    required this.id,
    required this.name,
    required this.nameCn,
    required this.type,
    required this.image,
    required this.staff,
  });

  static PersonSubjectEntry? fromJson(Map<String, dynamic> json) {
    final id = json['id'] is num ? (json['id'] as num).toInt() : 0;
    final name = PersonFullItem._text(json['name']);
    if (id == 0 && name.isEmpty) return null;
    var image = PersonFullItem._text(json['image']);
    if (image.isEmpty && json['images'] is Map) {
      final images = json['images'] as Map;
      image = ['large', 'common', 'medium', 'small', 'grid']
          .map((size) => PersonFullItem._text(images[size]))
          .firstWhere((url) => url.isNotEmpty, orElse: () => '');
    }
    return PersonSubjectEntry(
      id: id,
      name: name,
      nameCn: PersonFullItem._text(json['name_cn'] ?? json['nameCn']),
      type: json['type'] is num ? (json['type'] as num).toInt() : 0,
      image: image,
      staff: PersonFullItem._text(json['staff'] ?? json['relation']),
    );
  }

  static List<PersonSubjectEntry> listFromJson(List<dynamic> raw) {
    return [
      for (final element in raw)
        if (element is Map)
          ?PersonSubjectEntry.fromJson(Map<String, dynamic>.from(element)),
    ];
  }
}
