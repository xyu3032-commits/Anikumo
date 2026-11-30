import 'dart:convert';

import 'package:anikumo/modules/collect/collect_type.dart';

/// Batch 288 (#15): AniList 清单同步 — the pure half:
/// status mapping, collection parsing, the link table
/// and the import/export plans. All IO lives in
/// anilist_sync_service.dart; everything here is
/// unit-tested.
///
/// Status mapping (AniList MediaListStatus ↔ local
/// CollectType values):
/// CURRENT / REPEATING → 在看 (1)
/// PLANNING → 想看 (2)
/// PAUSED → 搁置 (3)
/// COMPLETED → 看过 (4)
/// DROPPED → 抛弃 (5)
/// (The local enum's numeric order — 搁置 3 before
/// 看过 4 — is CollectType's own; the mapping follows
/// the enum, not the listing order in any document.)
int anilistStatusToLocalType(String status) {
switch (status.toUpperCase()) {
case 'CURRENT':
case 'REPEATING':
return CollectType.watching.value;
case 'PLANNING':
return CollectType.planToWatch.value;
case 'PAUSED':
return CollectType.onHold.value;
case 'COMPLETED':
return CollectType.watched.value;
case 'DROPPED':
return CollectType.abandoned.value;
default:
return CollectType.none.value;
}
}

/// The canonical AniList status a local type exports
/// as; null for CollectType.none (not collected — the
/// export plan turns that into a remote delete when a
/// link exists).
String? localTypeToAnilistStatus(int localType) {
switch (CollectType.fromValue(localType)) {
case CollectType.watching:
return 'CURRENT';
case CollectType.planToWatch:
return 'PLANNING';
case CollectType.onHold:
return 'PAUSED';
case CollectType.watched:
return 'COMPLETED';
case CollectType.abandoned:
return 'DROPPED';
case CollectType.none:
return null;
}
}

/// One entry of the user's AniList anime list.
class AnilistListEntry {
const AnilistListEntry({
required this.mediaId,
required this.entryId,
required this.status,
required this.titleNative,
required this.titleRomaji,
required this.titleEnglish,
});

final int mediaId;

/// AniList's list-entry id (needed to delete the
/// entry remotely); 0 when the response omitted it.
final int entryId;
final String status;
final String titleNative;
final String titleRomaji;
final String titleEnglish;

/// Titles to try against Bangumi search, best first:
/// Bangumi indexes works by their original (native)
/// title, romaji second; English last.
List<String> get titleCandidates {
final seen = <String>{};
return [
for (final title in [titleNative, titleRomaji, titleEnglish])
if (title.trim().isNotEmpty && seen.add(title.trim())) title.trim(),
];
}
}

/// Flattens a MediaListCollection response
/// (data.MediaListCollection.lists[].entries[]) into
/// entries. Defensive: anything unrecognised is
/// skipped, duplicates by media id collapse to the
/// first occurrence.
List<AnilistListEntry> parseAnilistCollection(dynamic json) {
final data = json is Map? json['data']: null;
final collection = data is Map? data['MediaListCollection']: null;
final lists = collection is Map? collection['lists']: null;
if (lists is! List) return const [];
final entries = <AnilistListEntry>[];
final seenMedia = <int>{};
for (final list in lists) {
if (list is! Map) continue;
final rawEntries = list['entries'];
if (rawEntries is! List) continue;
for (final raw in rawEntries) {
if (raw is! Map) continue;
final media = raw['media'];
if (media is! Map) continue;
final mediaId = media['id'] is num? (media['id'] as num).toInt(): 0;
if (mediaId == 0 ||!seenMedia.add(mediaId)) continue;
final title = media['title'];
String pick(String key) =>
title is Map? (title[key]?.toString()?? ''): '';
entries.add(
AnilistListEntry(
mediaId: mediaId,
entryId: raw['id'] is num? (raw['id'] as num).toInt(): 0,
status: raw['status']?.toString()?? '',
titleNative: pick('native'),
titleRomaji: pick('romaji'),
titleEnglish: pick('english'),
),
);
}
}
return entries;
}

/// Title comparison key for matching an AniList entry
/// to a Bangumi search result: case-folded, with all
/// whitespace and common punctuation removed (the two
/// databases punctuate the same title differently).
String normalizeAnilistTitle(String title) {
return title
.toLowerCase()
.replaceAll(RegExp(r'[\s　]+'), '')
.replaceAll(
RegExp(r'[·・:：!！?？~〜\-—–_「」『』（）()\[\]<>《》/\\]'),
'',
);
}

/// The link between one local collectible and one
/// AniList entry, recorded at import time. Export only
/// ever touches media recorded here.
class AnilistLink {
const AnilistLink({
required this.mediaId,
required this.entryId,
required this.status,
});

final int mediaId;
final int entryId;

/// The canonical AniList status last synced for this
/// link (see localTypeToAnilistStatus).
final String status;

Map<String, dynamic> toJson() => {
'mediaId': mediaId,
'entryId': entryId,
'status': status,
};

static AnilistLink? fromJson(dynamic json) {
if (json is! Map) return null;
final mediaId = json['mediaId'];
if (mediaId is! num || mediaId.toInt() == 0) return null;
return AnilistLink(
mediaId: mediaId.toInt(),
entryId: json['entryId'] is num? (json['entryId'] as num).toInt(): 0,
status: json['status']?.toString()?? '',
);
}
}

/// The link table (bangumiId → link), persisted as
/// SettingsKeys.anilistLinksJson.
Map<int, AnilistLink> decodeAnilistLinks(String raw) {
if (raw.trim().isEmpty) return {};
try {
final decoded = jsonDecode(raw);
if (decoded is Map) {
return {
for (final e in decoded.entries)
if (int.tryParse(e.key.toString())!= null &&
AnilistLink.fromJson(e.value)!= null)
int.parse(e.key.toString()): AnilistLink.fromJson(e.value)!,
};
}
} catch (_) {
// A corrupt table reads as "nothing linked".
}
return {};
}

String encodeAnilistLinks(Map<int, AnilistLink> links) {
final keys = links.keys.toList()..sort();
return jsonEncode({for (final k in keys) '$k': links[k]!.toJson()});
}

enum AnilistImportActionKind {
/// Create/update the local collectible with the
/// imported status.
upsert,

/// The local status already equals the imported one;
/// only the link needs recording.
linkOnly,
}

class AnilistImportAction {
const AnilistImportAction({
required this.kind,
required this.bangumiId,
required this.localType,
required this.entry,
});

final AnilistImportActionKind kind;
final int bangumiId;
final int localType;
final AnilistListEntry entry;
}

/// Plans an import: for every entry whose status maps
/// and whose media id was resolved to a Bangumi id,
/// decide upsert vs link-only against the current
/// local types. Unmapped statuses and unresolved
/// entries produce no action (the caller counts them).
List<AnilistImportAction> planAnilistImport({
required List<AnilistListEntry> entries,
required Map<int, int> bangumiIdByMediaId,
required Map<int, int> localTypeByBangumiId,
}) {
final actions = <AnilistImportAction>[];
for (final entry in entries) {
final localType = anilistStatusToLocalType(entry.status);
if (localType == CollectType.none.value) continue;
final bangumiId = bangumiIdByMediaId[entry.mediaId];
if (bangumiId == null) continue;
actions.add(
AnilistImportAction(
kind: localTypeByBangumiId[bangumiId] == localType
? AnilistImportActionKind.linkOnly
: AnilistImportActionKind.upsert,
bangumiId: bangumiId,
localType: localType,
entry: entry,
),
);
}
return actions;
}

class AnilistExportPush {
const AnilistExportPush({
required this.bangumiId,
required this.mediaId,
required this.entryId,
required this.status,
});

final int bangumiId;
final int mediaId;
final int entryId;

/// The AniList status to save; '' means the local
/// collectible is gone and the remote entry should
/// be deleted (only possible when [entryId] > 0).
final String status;

bool get isDelete => status.isEmpty;
}

/// Plans an export: one push per link whose local
/// status drifted from the last synced status. Links
/// whose local collectible vanished become deletes
/// (skipped when the entry id is unknown — a delete
/// cannot be addressed without it).
List<AnilistExportPush> planAnilistExport({
required Map<int, AnilistLink> links,
required Map<int, int> localTypeByBangumiId,
}) {
final pushes = <AnilistExportPush>[];
for (final e in links.entries) {
final link = e.value;
final localType = localTypeByBangumiId[e.key];
if (localType == null || localType == CollectType.none.value) {
if (link.entryId > 0) {
pushes.add(
AnilistExportPush(
bangumiId: e.key,
mediaId: link.mediaId,
entryId: link.entryId,
status: '',
),
);
}
continue;
}
final status = localTypeToAnilistStatus(localType);
if (status == null || status == link.status) continue;
pushes.add(
AnilistExportPush(
bangumiId: e.key,
mediaId: link.mediaId,
entryId: link.entryId,
status: status,
),
);
}
return pushes;
}
