import 'package:flutter/foundation.dart';

import '../media/media_hub.dart';
import '../media/media_item.dart';
import '../mixins/disposable_change_notifier_mixin.dart';
import '../services/storage_service.dart';

/// Provider for managing per-profile hidden series state for recommendation
/// hubs across the app.
class HiddenRecommendationSeriesProvider extends ChangeNotifier with DisposableChangeNotifierMixin {
  StorageService? _storageService;
  final String? profileId;
  Set<String> _hiddenSeriesKeys = {};
  bool _isInitialized = false;
  late final Future<void> _initFuture;

  HiddenRecommendationSeriesProvider({this._storageService, this.profileId}) {
    // Start initialization eagerly to reduce race conditions.
    _initFuture = _initialize();
  }

  /// Ensures the provider is initialized. Call this before accessing hidden
  /// series in contexts where persisted values are needed.
  Future<void> ensureInitialized() => _initFuture;

  bool get isInitialized => _isInitialized;

  Set<String> get hiddenSeriesKeys => Set.unmodifiable(_hiddenSeriesKeys);

  Future<void> _initialize() async {
    await _loadFromStorage();
    _isInitialized = true;
    safeNotifyListeners();
  }

  Future<void> _loadFromStorage() async {
    final storage = _storageService ??= await StorageService.getInstance();
    final scopedProfileId = profileId;
    _hiddenSeriesKeys = scopedProfileId == null
        ? storage.getHiddenRecommendationSeries()
        : storage.getHiddenRecommendationSeriesForProfile(scopedProfileId);
  }

  /// Hide a series by its canonical key (`serverId:seriesId`).
  Future<void> hideSeries(String seriesKey, {void Function()? checkCurrent}) =>
      setSeriesHidden(seriesKey, true, checkCurrent: checkCurrent);

  /// Unhide a series by its canonical key (`serverId:seriesId`).
  Future<void> unhideSeries(String seriesKey, {void Function()? checkCurrent}) =>
      setSeriesHidden(seriesKey, false, checkCurrent: checkCurrent);

  Future<void> setSeriesHidden(String seriesKey, bool hidden, {void Function()? checkCurrent}) async {
    await ensureInitialized();
    if (isDisposed) return;
    checkCurrent?.call();
    if (_hiddenSeriesKeys.contains(seriesKey) == hidden) return;
    final next = Set<String>.of(_hiddenSeriesKeys);
    hidden ? next.add(seriesKey) : next.remove(seriesKey);
    final storage = _storageService!;
    final scopedProfileId = profileId;
    if (scopedProfileId == null) {
      await storage.saveHiddenRecommendationSeries(next);
    } else {
      await storage.saveHiddenRecommendationSeriesForProfile(scopedProfileId, next);
    }
    if (isDisposed) return;
    checkCurrent?.call();
    _hiddenSeriesKeys = next;
    safeNotifyListeners();
  }

  bool isSeriesHidden(String seriesKey) => _hiddenSeriesKeys.contains(seriesKey);

  /// Refresh hidden series from storage (e.g. after settings import or teardown).
  Future<void> refresh() async {
    await _loadFromStorage();
    _isInitialized = true;
    safeNotifyListeners();
  }
}

/// Filters [items] to exclude any show, season, or episode whose canonical
/// series key is in [hiddenSeriesKeys]. Returns [items] unchanged when nothing
/// is filtered.
List<MediaItem> filterItemsForHiddenRecommendationSeries(
  List<MediaItem> items,
  Set<String> hiddenSeriesKeys, {
  String? fallbackServerId,
}) {
  if (hiddenSeriesKeys.isEmpty || items.isEmpty) return items;
  final filtered = <MediaItem>[];
  var removed = false;
  for (final item in items) {
    final seriesKey = item.canonicalSeriesGlobalKey(fallbackServerId: fallbackServerId);
    if (seriesKey != null && hiddenSeriesKeys.contains(seriesKey)) {
      removed = true;
      continue;
    }
    filtered.add(item);
  }
  return removed ? filtered : items;
}

/// Filters recommendation [hubs] to exclude items belonging to
/// [hiddenSeriesKeys], leaving Continue Watching / Next Up hubs untouched and
/// omitting hubs that become empty.
List<MediaHub> filterHubsForHiddenRecommendationSeries(
  List<MediaHub> hubs,
  Set<String> hiddenSeriesKeys, {
  String? fallbackServerId,
}) {
  if (hiddenSeriesKeys.isEmpty || hubs.isEmpty) return hubs;
  final filteredHubs = <MediaHub>[];
  for (final hub in hubs) {
    if (hub.usesContinueWatchingAction) {
      filteredHubs.add(hub);
      continue;
    }
    final filteredItems = filterItemsForHiddenRecommendationSeries(
      hub.items,
      hiddenSeriesKeys,
      fallbackServerId: hub.serverId ?? fallbackServerId,
    );
    if (filteredItems.isEmpty) continue;
    filteredHubs.add(
      filteredItems.length == hub.items.length ? hub : hub.copyWith(items: filteredItems, size: filteredItems.length),
    );
  }
  return filteredHubs;
}
