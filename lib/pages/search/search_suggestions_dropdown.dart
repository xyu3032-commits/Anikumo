import 'package:flutter/material.dart';

import 'package:anikumo/services/i18n/app_strings.dart';
import 'package:anikumo/services/search/search_suggestions.dart';
import 'package:anikumo/services/ui/immersive_home.dart';

/// B362 (#53): suggestion dropdown under the search bar.
/// Pure presentation — ranking lives in
/// search_suggestions.dart; tapping a row submits it.
class SearchSuggestionsDropdown extends StatelessWidget {
  const SearchSuggestionsDropdown({
    super.key,
    required this.suggestions,
    required this.onPick,
  });

  final List<SearchSuggestion> suggestions;
  final ValueChanged<String> onPick;

  String _zoneLabel(SuggestionZone zone) => switch (zone) {
    SuggestionZone.anime => S.t('动漫'),
    SuggestionZone.manga => S.t('漫画'),
    SuggestionZone.novel => S.t('小说'),
    SuggestionZone.film => S.t('影视'),
    SuggestionZone.history => S.t('历史'),
    SuggestionZone.hot => S.t('热搜'),
  };

  IconData _zoneIcon(SuggestionZone zone) => switch (zone) {
    SuggestionZone.hot => Icons.local_fire_department_rounded,
    SuggestionZone.history => Icons.history_rounded,
    _ => Icons.search_rounded,
  };

  @override
  Widget build(BuildContext context) {
    if (suggestions.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        color: ImmersivePalette.soft,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final suggestion in suggestions)
            Semantics(
              button: true,
              label: suggestion.text,
              child: ListTile(
                dense: true,
                leading: Icon(
                  _zoneIcon(suggestion.zone),
                  size: 18,
                  color: ImmersivePalette.accent,
                ),
                // B395 (#35): typed part plain, completion
                // suffix accented.
                title: suggestion.completion.isEmpty
                    ? Text(
                        suggestion.text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: ImmersivePalette.ink),
                      )
                    : Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: suggestion.text.substring(
                                0,
                                suggestion.text.length -
                                    suggestion.completion.length,
                              ),
                            ),
                            TextSpan(
                              text: suggestion.completion,
                              style: const TextStyle(
                                color: ImmersivePalette.accent,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: ImmersivePalette.ink),
                      ),
                trailing: Text(
                  _zoneLabel(suggestion.zone),
                  style: const TextStyle(
                    color: ImmersivePalette.muted,
                    fontSize: 12,
                  ),
                ),
                onTap: () => onPick(suggestion.text),
              ),
            ),
        ],
      ),
    );
  }
}
