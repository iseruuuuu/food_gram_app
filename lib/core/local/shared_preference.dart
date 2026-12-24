import 'package:enum_to_string/enum_to_string.dart';
import 'package:food_gram_app/core/local/post_rank_history.dart';
import 'package:food_gram_app/core/model/post_draft.dart';
import 'package:food_gram_app/core/model/restaurant.dart';
import 'package:food_gram_app/core/model/restaurant_search_history.dart';
import 'package:food_gram_app/core/model/want_to_go_item.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum PreferenceKey {
  blockList,
  isFinishedTutorial,
  isAccept,
  heartList,
  storeList,
  lastReviewRequestDate,
  firstLaunchDate,
  postDraft,
  analyticsFirstRecordOpen,
  analyticsFirstInsightOpen,
  analyticsFirstJapanMapOpen,
  analyticsFirstWorldMapOpen,
  analyticsFirstPostWithComment,
  analyticsFirstPostWithRestaurant,
  analyticsFirstCountryComplete,
  analyticsFirstPrefectureComplete,
  analyticsHighestPostMilestone,
  memoryAlbums,
  lastWeeklySummaryWeekStart,
  lastMonthlySummaryMonthStart,
  wantToGoList,
  hasSeenFirstPostGuide,
  hasSeenFirstPostSuccessGuide,
  homeWidgetPromoCyclePostCount,
  homeWidgetPromoSuppressUntil,
  restaurantSearchHistory,
  restaurantAddressCache,
  postRankHistory,
  likeNotificationsSeenAt,
}

class Preference {
  factory Preference() {
    return _instance ??= Preference._();
  }

  Preference._();
  static Preference? _instance;
  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  final Map<String, Future<void>> _stringListWriteChains = {};

  String _getKey(PreferenceKey key) => EnumToString.convertToString(key);

  String _getUserKey(PreferenceKey key, String userId) =>
      '${_getKey(key)}_$userId';

  Future<T> _withSerializedStringListWrite<T>(
    String storageKey,
    Future<T> Function() action,
  ) {
    final previous = _stringListWriteChains[storageKey] ?? Future<void>.value();
    final next = previous.catchError((_) {}).then((_) => action());
    _stringListWriteChains[storageKey] = next.then<void>(
      (_) {},
      onError: (_) {},
    );
    return next;
  }

  Future<void> setStringList(PreferenceKey key, List<String> value) async {
    final pref = await _prefs;
    await pref.setStringList(_getKey(key), value);
  }

  Future<List<String>> getStringList(PreferenceKey key) async {
    final pref = await _prefs;
    return pref.getStringList(_getKey(key)) ?? [];
  }

  Future<void> remove(PreferenceKey key) async {
    final pref = await _prefs;
    await pref.remove(_getKey(key));
  }

  /// 旧フレンド機能のローカル一覧だけを削除する。
  ///
  /// 旧形式の `friendList` と、アカウント別の `friendList_<userId>` が対象。
  Future<void> removeLegacyFriendLists() async {
    final pref = await _prefs;
    final keys = pref.getKeys().where(
      (key) => key == 'friendList' || key.startsWith('friendList_'),
    );
    for (final key in keys) {
      await pref.remove(key);
    }
  }

  Future<List<String>> getStringListForUser(
    PreferenceKey key,
    String userId,
  ) async {
    final pref = await _prefs;
    return pref.getStringList(_getUserKey(key, userId)) ?? [];
  }

  Future<String> getStringForUser(PreferenceKey key, String userId) async {
    final pref = await _prefs;
    return pref.getString(_getUserKey(key, userId)) ?? '';
  }

  Future<void> setStringForUser(
    PreferenceKey key,
    String userId,
    String value,
  ) async {
    final pref = await _prefs;
    await pref.setString(_getUserKey(key, userId), value);
  }

  Future<DateTime?> getLikeNotificationsSeenAt(String userId) async {
    final raw = await getStringForUser(
      PreferenceKey.likeNotificationsSeenAt,
      userId,
    );
    if (raw.isEmpty) {
      return null;
    }
    return DateTime.tryParse(raw)?.toUtc();
  }

  Future<void> setLikeNotificationsSeenAt(
    String userId,
    DateTime seenAt,
  ) {
    return setStringForUser(
      PreferenceKey.likeNotificationsSeenAt,
      userId,
      seenAt.toUtc().toIso8601String(),
    );
  }

  /// 同一ユーザーキーへの read-modify-write を直列化する。
  Future<List<String>> updateStringListForUser(
    PreferenceKey key,
    String userId,
    List<String> Function(List<String> current) update,
  ) {
    final storageKey = _getUserKey(key, userId);
    return _withSerializedStringListWrite(storageKey, () async {
      final pref = await _prefs;
      final current = pref.getStringList(storageKey) ?? [];
      final next = update(current);
      await pref.setStringList(storageKey, next);
      return next;
    });
  }

  Future<void> setBool(PreferenceKey key) async {
    final pref = await _prefs;
    await pref.setBool(_getKey(key), true);
  }

  Future<bool> getBool(PreferenceKey key) async {
    final pref = await _prefs;
    return pref.getBool(_getKey(key)) ?? false;
  }

  Future<void> setInt(PreferenceKey key, int value) async {
    final pref = await _prefs;
    await pref.setInt(_getKey(key), value);
  }

  Future<int> getInt(PreferenceKey key) async {
    final pref = await _prefs;
    return pref.getInt(_getKey(key)) ?? 0;
  }

  Future<void> setString(PreferenceKey key, String value) async {
    final pref = await _prefs;
    await pref.setString(_getKey(key), value);
  }

  Future<String> getString(PreferenceKey key) async {
    final pref = await _prefs;
    return pref.getString(_getKey(key)) ?? '';
  }

  /// 今日の投稿数順位をユーザーごとに保存し、保存済みの順位との差を返す。
  Future<PostRankComparison> recordPostRank({
    required String userId,
    required int rank,
    DateTime? now,
  }) {
    final today = now ?? DateTime.now();
    final storageKey = _getUserKey(PreferenceKey.postRankHistory, userId);
    return _withSerializedStringListWrite(storageKey, () async {
      final pref = await _prefs;
      final current = PostRankHistory.decode(pref.getString(storageKey) ?? '');
      final comparison = current.compare(
        currentRank: rank,
        today: today,
      );
      if (rank >= 1) {
        final updated = current.record(today: today, rank: rank);
        await pref.setString(storageKey, updated.encode());
      }
      return comparison;
    });
  }

  Future<List<PostDraft>> getPostDrafts() async {
    final raw = await getString(PreferenceKey.postDraft);
    final decoded = PostDraftList.decode(raw);
    if (PostDraftList.isLegacyPayload(raw)) {
      await savePostDrafts(decoded.items);
    }
    return decoded.items;
  }

  Future<void> savePostDrafts(List<PostDraft> drafts) async {
    if (drafts.isEmpty) {
      await setString(PreferenceKey.postDraft, '');
      return;
    }
    await setString(PreferenceKey.postDraft, PostDraftList(drafts).encode());
  }

  /// ストレージ自体の取得や移行の保存に失敗した場合は例外を投げる。
  /// 空リストを返すと、その後の保存で保存済みの一覧を上書きしてしまうため。
  Future<List<WantToGoItem>> getWantToGoList() async {
    final pref = await _prefs;
    final key = _getKey(PreferenceKey.wantToGoList);
    final value = pref.get(key);

    // 新形式（JSON 文字列）。壊れた JSON は fromJsonString が空として扱う
    if (value is String && value.isNotEmpty) {
      return WantToGoStore.fromJsonString(value).items;
    }

    // 旧形式（店名の StringList）からの移行
    if (value is List) {
      final migrated = value
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .map(WantToGoItem.fromLegacyName)
          .toList();
      await saveWantToGoList(migrated);
      return migrated;
    }

    return [];
  }

  Future<void> saveWantToGoList(List<WantToGoItem> items) => setString(
    PreferenceKey.wantToGoList,
    WantToGoStore(items).toJsonString(),
  );

  Future<List<Restaurant>> getRestaurantSearchHistory() async {
    final raw = await getString(PreferenceKey.restaurantSearchHistory);
    return RestaurantSearchHistoryStore.fromJsonString(raw).items;
  }

  Future<void> saveRestaurantSearchHistory(List<Restaurant> items) => setString(
    PreferenceKey.restaurantSearchHistory,
    RestaurantSearchHistoryStore(items).toJsonString(),
  );

  Future<String> getRestaurantAddressCache() =>
      getString(PreferenceKey.restaurantAddressCache);

  Future<void> saveRestaurantAddressCache(String raw) =>
      setString(PreferenceKey.restaurantAddressCache, raw);
}
