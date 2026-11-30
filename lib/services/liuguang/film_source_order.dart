import 'dart:convert';

/// Batch 288 (#11): manual ordering for the film zone's
/// installed interface sources. The registry keeps its
/// insertion order; what the user drags in the sources
/// tab's sort mode is a separate id list
/// (SettingsKeys.filmSourceOrderJson), and every
/// order-sensitive consumer reads the merge of the two
/// via VideoEngineService.sources. Pure functions only —
/// the merge rules are the contract:
///
///  * an id in the saved order whose source still
///    exists keeps its saved relative position;
///  * an installed id the saved order does not know
///    (a source imported after the order was saved)
///    appends at the end, in registry order;
///  * saved ids whose source was removed drop out;
///  * duplicates in either input collapse to the
///    first occurrence.
List<String> decodeFilmSourceOrder(String raw) {
  if (raw.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is List) {
      return [
        for (final e in decoded)
          if (e != null && e.toString().isNotEmpty) e.toString(),
      ];
    }
  } catch (_) {
    // A corrupt order reads as "no manual order".
  }
  return const [];
}

String encodeFilmSourceOrder(List<String> ids) => jsonEncode(ids);

List<String> mergeFilmSourceOrder({
  required List<String> currentIds,
  required List<String> savedOrder,
}) {
  final current = currentIds.toSet();
  final merged = <String>[];
  final seen = <String>{};
  for (final id in savedOrder) {
    if (current.contains(id) && seen.add(id)) merged.add(id);
  }
  for (final id in currentIds) {
    if (seen.add(id)) merged.add(id);
  }
  return merged;
}

/// [items] reordered by the merge of [savedOrder] over
/// their own id sequence.
List<T> applyFilmSourceOrder<T>(
  List<T> items,
  String Function(T) idOf,
  List<String> savedOrder,
) {
  if (items.length < 2 || savedOrder.isEmpty) return List.of(items);
  final merged = mergeFilmSourceOrder(
    currentIds: [for (final item in items) idOf(item)],
    savedOrder: savedOrder,
  );
  final byId = {for (final item in items) idOf(item): item};
  return [for (final id in merged) ?byId[id]];
}

/// The id list after one drag in sort mode: the item at
/// [oldIndex] ends at [newIndex] (final position —
/// ReorderableListView.onReorderItem semantics).
/// Out-of-range indices return the list unchanged.
List<String> filmSourceOrderAfterMove(
  List<String> ids,
  int oldIndex,
  int newIndex,
) {
  if (oldIndex < 0 ||
      oldIndex >= ids.length ||
      newIndex < 0 ||
      newIndex >= ids.length ||
      oldIndex == newIndex) {
    return List.of(ids);
  }
  final copy = List<String>.of(ids);
  copy.insert(newIndex, copy.removeAt(oldIndex));
  return copy;
}
