import 'package:anikumo/modules/bangumi/bangumi_collection_type.dart';
import 'package:anikumo/modules/collect/collect_type.dart';
import 'package:anikumo/modules/collect/collect_type_mapper.dart';

/// Batch 288 (#19): the exact request body posted to
/// Bangumi's collection endpoint
/// (POST /v0/users/-/collections/{subject_id}) for a
/// status + evaluation write. Extracted from
/// BangumiApi.addOrUpdateBangumiEvaluationBySubjectID so
/// the payload shape is unit-testable: the collection
/// type is always present; comment / rate / tags ride
/// along only when the caller supplies them (a null
/// field is omitted, never sent as an explicit null).
/// Returns null when [localType] has no Bangumi
/// counterpart (CollectType.none) — the caller treats
/// that as "cannot write".
Map<String, dynamic>? buildBangumiCollectionPayload(
  int localType, {
  String? comment,
  int? rate,
  List<String>? tags,
}) {
  final type = CollectType.fromValue(localType).toBangumiCollectionType();
  if (type == null) return null;
  return buildBangumiCollectionPayloadForType(
    type,
    comment: comment,
    rate: rate,
    tags: tags,
  );
}

/// The payload for an already-mapped Bangumi type; see
/// [buildBangumiCollectionPayload].
Map<String, dynamic> buildBangumiCollectionPayloadForType(
  BangumiCollectionType type, {
  String? comment,
  int? rate,
  List<String>? tags,
}) {
  final data = <String, dynamic>{'type': type.value};
  if (comment != null) data['comment'] = comment;
  if (rate != null) data['rate'] = rate;
  if (tags != null) data['tags'] = tags;
  return data;
}
