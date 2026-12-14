import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/media/media_backend.dart';
import 'package:plezy/media/media_hub.dart';
import 'package:plezy/media/media_kind.dart';
import 'package:plezy/providers/hidden_recommendation_series_provider.dart';
import 'package:plezy/services/base_shared_preferences_service.dart';
import 'package:plezy/services/storage_service.dart';

import '../test_helpers/media_items.dart';
import '../test_helpers/prefs.dart';

void main() {
  setUp(resetSharedPreferencesForTest);

  group('MediaItem canonical series helpers', () {
    test('resolves show, season, and episode to the same canonical series key across backends', () {
      for (final backend in [MediaBackend.plex, MediaBackend.jellyfin]) {
        final show = testMediaItem(
          id: 'show-1',
          backend: backend,
          kind: MediaKind.show,
          title: 'Show One',
          serverId: 'srv-1',
        );
        final seasonWithGrandparent = testMediaItem(
          id: 'season-1',
          backend: backend,
          kind: MediaKind.season,
          title: 'Season 1',
          parentId: 'show-1',
          grandparentId: 'show-1',
          grandparentTitle: 'Show One',
          serverId: 'srv-1',
        );
        final seasonWithParentOnly = testMediaItem(
          id: 'season-2',
          backend: backend,
          kind: MediaKind.season,
          title: 'Season 2',
          parentId: 'show-1',
          parentTitle: 'Show One',
          serverId: 'srv-1',
        );
        final episode = testMediaItem(
          id: 'ep-1',
          backend: backend,
          kind: MediaKind.episode,
          title: 'Pilot',
          parentId: 'season-1',
          grandparentId: 'show-1',
          grandparentTitle: 'Show One',
          serverId: 'srv-1',
        );
        final movie = testMediaItem(
          id: 'movie-1',
          backend: backend,
          kind: MediaKind.movie,
          title: 'Movie One',
          serverId: 'srv-1',
        );

        expect(show.seriesGlobalKey, isNull);
        expect(show.canonicalSeriesGlobalKey(), 'srv-1:show-1');
        expect(seasonWithGrandparent.canonicalSeriesGlobalKey(), 'srv-1:show-1');
        expect(seasonWithParentOnly.canonicalSeriesGlobalKey(), 'srv-1:show-1');
        expect(episode.canonicalSeriesGlobalKey(), 'srv-1:show-1');
        expect(movie.canonicalSeriesGlobalKey(), isNull);

        expect(show.seriesDisplayTitle, 'Show One');
        expect(seasonWithGrandparent.seriesDisplayTitle, 'Show One');
        expect(seasonWithParentOnly.seriesDisplayTitle, 'Show One');
        expect(episode.seriesDisplayTitle, 'Show One');
      }
    });

    test('uses fallbackServerId when item serverId is missing and returns null for empty ids', () {
      final episodeNoServer = testMediaItem(id: 'ep-1', kind: MediaKind.episode, title: 'Ep', grandparentId: 'show-7');
      final episodeMissingShow = testMediaItem(id: 'ep-2', kind: MediaKind.episode, title: 'Orphan', serverId: 'srv-1');

      expect(episodeNoServer.canonicalSeriesGlobalKey(fallbackServerId: 'srv-9'), 'srv-9:show-7');
      expect(episodeNoServer.canonicalSeriesGlobalKey(), 'show-7');
      expect(episodeMissingShow.canonicalSeriesGlobalKey(), isNull);
    });
  });

  group('HiddenRecommendationSeriesProvider', () {
    test('starts uninitialized and exposes empty set', () async {
      final p = HiddenRecommendationSeriesProvider();
      expect(p.isInitialized, isFalse);
      expect(p.hiddenSeriesKeys, isEmpty);
      await p.ensureInitialized();
      expect(p.isInitialized, isTrue);
      expect(p.hiddenSeriesKeys, isEmpty);
      p.dispose();
    });

    test('hideSeries persists key and notifies listeners without duplicate notifications', () async {
      final p = HiddenRecommendationSeriesProvider();
      await p.ensureInitialized();

      var notified = 0;
      p.addListener(() => notified++);

      await p.hideSeries('srv-1:show-1');
      expect(p.isSeriesHidden('srv-1:show-1'), isTrue);
      expect(p.hiddenSeriesKeys, {'srv-1:show-1'});
      expect(notified, 1);

      await p.hideSeries('srv-1:show-1');
      expect(notified, 1);

      p.dispose();
    });

    test('persists across provider instances via SharedPreferences', () async {
      final first = HiddenRecommendationSeriesProvider();
      await first.ensureInitialized();
      await first.hideSeries('srv-1:show-a');
      await first.hideSeries('srv-1:show-b');
      first.dispose();

      BaseSharedPreferencesService.resetForTesting();

      final second = HiddenRecommendationSeriesProvider();
      await second.ensureInitialized();
      expect(second.isSeriesHidden('srv-1:show-a'), isTrue);
      expect(second.isSeriesHidden('srv-1:show-b'), isTrue);
      expect(second.isSeriesHidden('srv-1:show-c'), isFalse);
      second.dispose();
    });

    test('unhideSeries removes only the target key', () async {
      final p = HiddenRecommendationSeriesProvider();
      await p.ensureInitialized();
      await p.hideSeries('srv-1:show-1');
      await p.hideSeries('srv-1:show-2');

      await p.unhideSeries('srv-1:show-1');
      expect(p.isSeriesHidden('srv-1:show-1'), isFalse);
      expect(p.isSeriesHidden('srv-1:show-2'), isTrue);

      await p.unhideSeries('srv-1:show-missing');
      expect(p.hiddenSeriesKeys, {'srv-1:show-2'});

      p.dispose();
    });

    test('explicit profile id stays isolated when active profile changes', () async {
      final storage = await StorageService.getInstance();
      await storage.saveHiddenRecommendationSeriesForProfile('owner', {'srv:show-1'});
      await storage.saveHiddenRecommendationSeriesForProfile('kids', {'srv:show-2'});
      await storage.setActiveProfileId('owner');

      final ownerProvider = HiddenRecommendationSeriesProvider(storageService: storage, profileId: 'owner');
      final kidsProvider = HiddenRecommendationSeriesProvider(storageService: storage, profileId: 'kids');

      await storage.setActiveProfileId('kids');
      await ownerProvider.refresh();
      await kidsProvider.refresh();

      expect(ownerProvider.hiddenSeriesKeys, {'srv:show-1'});
      expect(kidsProvider.hiddenSeriesKeys, {'srv:show-2'});

      await ownerProvider.hideSeries('srv:show-3');

      expect(storage.getHiddenRecommendationSeriesForProfile('owner'), {'srv:show-1', 'srv:show-3'});
      expect(storage.getHiddenRecommendationSeriesForProfile('kids'), {'srv:show-2'});
      expect(storage.getHiddenRecommendationSeries(), {'srv:show-2'});

      ownerProvider.dispose();
      kidsProvider.dispose();
    });

    test('hiddenSeriesKeys returns an unmodifiable view and safeNotifyListeners no-ops after dispose', () async {
      final p = HiddenRecommendationSeriesProvider();
      await p.ensureInitialized();
      await p.hideSeries('srv-1:show-1');

      expect(() => p.hiddenSeriesKeys.add('mutated'), throwsUnsupportedError);

      p.dispose();
      await p.refresh();
    });
  });

  group('filterHubsForHiddenRecommendationSeries & filterItemsForHiddenRecommendationSeries', () {
    test('filters show, season, and episode items across Plex and Jellyfin while leaving movies intact', () {
      final hiddenShow = testMediaItem(id: 'show-1', kind: MediaKind.show, serverId: 'srv-1', title: 'Hidden');
      final hiddenSeason = testMediaItem(id: 'season-1', kind: MediaKind.season, parentId: 'show-1', serverId: 'srv-1');
      final hiddenEpisode = testMediaItem(
        id: 'ep-1',
        kind: MediaKind.episode,
        grandparentId: 'show-1',
        serverId: 'srv-1',
      );
      final visibleEpisode = testMediaItem(
        id: 'ep-2',
        backend: MediaBackend.jellyfin,
        kind: MediaKind.episode,
        grandparentId: 'show-2',
        serverId: 'srv-1',
      );
      final movieWithSameId = testMediaItem(id: 'show-1', kind: MediaKind.movie, serverId: 'srv-1', title: 'Movie');

      final result = filterItemsForHiddenRecommendationSeries(
        [hiddenShow, hiddenSeason, hiddenEpisode, visibleEpisode, movieWithSameId],
        const {'srv-1:show-1'},
      );

      expect(result.map((e) => e.id), ['ep-2', 'show-1']);
    });

    test('omits empty hubs, preserves hub.more, and leaves Continue Watching / Next Up untouched', () {
      final hiddenEp = testMediaItem(id: 'ep-1', kind: MediaKind.episode, grandparentId: 'show-1', serverId: 'srv-1');
      final visibleEp = testMediaItem(id: 'ep-2', kind: MediaKind.episode, grandparentId: 'show-2', serverId: 'srv-1');

      final recentHub = MediaHub(
        id: 'home.recent',
        identifier: 'home.recent',
        title: 'Recently Added',
        type: 'mixed',
        items: [hiddenEp, visibleEp],
        size: 2,
        more: true,
        serverId: 'srv-1',
      );
      final emptiedHub = MediaHub(
        id: 'tv.trending',
        identifier: 'tv.trending',
        title: 'Trending',
        type: 'show',
        items: [hiddenEp],
        size: 1,
        serverId: 'srv-1',
      );
      final continueHub = MediaHub(
        id: 'home.continue',
        identifier: 'home.continue',
        title: 'Continue Watching',
        type: 'mixed',
        items: [hiddenEp],
        size: 1,
        serverId: 'srv-1',
      );
      final nextUpHub = MediaHub(
        id: 'home.nextup',
        identifier: 'home.nextup',
        title: 'Next Up',
        type: 'episode',
        items: [hiddenEp],
        size: 1,
        serverId: 'srv-1',
      );

      final filtered = filterHubsForHiddenRecommendationSeries(
        [recentHub, emptiedHub, continueHub, nextUpHub],
        const {'srv-1:show-1'},
      );

      expect(filtered.map((h) => h.id), ['home.recent', 'home.continue', 'home.nextup']);
      expect(filtered.first.items.map((i) => i.id), ['ep-2']);
      expect(filtered.first.more, isTrue);
      expect(filtered.first.size, 1);
      expect(filtered[1].items.map((i) => i.id), ['ep-1']);
      expect(filtered[2].items.map((i) => i.id), ['ep-1']);
    });
  });
}
