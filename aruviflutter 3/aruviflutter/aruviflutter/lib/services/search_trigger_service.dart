/// Lightweight service that coordinates search queries and triggers between
/// voice commands, deep links, and the SearchScreen across tabs.
class SearchTriggerService {
  static final SearchTriggerService instance = SearchTriggerService._internal();
  factory SearchTriggerService() => instance;
  SearchTriggerService._internal();

  String? _pendingQuery;
  String? get pendingQuery => _pendingQuery;

  void Function(String query)? onSearchRequested;

  /// Trigger a search query in SearchScreen.
  /// If SearchScreen is currently mounted, its listener will run immediately.
  /// If not yet mounted, the query is retained in [pendingQuery] for [initState].
  void triggerSearch(String query) {
    final clean = query.trim();
    if (clean.isEmpty) return;

    _pendingQuery = clean;
    if (onSearchRequested != null) {
      onSearchRequested!(clean);
    }
  }

  void clearPending() {
    _pendingQuery = null;
  }
}
