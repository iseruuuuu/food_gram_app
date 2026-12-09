import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:food_gram_app/core/model/posts.dart';
import 'package:food_gram_app/core/supabase/post/providers/block_list_provider.dart';
import 'package:food_gram_app/core/supabase/post/providers/timeline_posts_state.dart';
import 'package:food_gram_app/core/supabase/post/providers/timeline_realtime.dart';
import 'package:food_gram_app/core/supabase/post/services/fetch_post_service.dart';
import 'package:food_gram_app/core/supabase/user/providers/friend_user_ids_provider.dart';
import 'package:logger/logger.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'timeline_posts_provider.g.dart';

const timelinePageSize = 30;

/// 購読の準備がこれ以上かかる時は待たずに1ページ目を取る。
/// 後から購読が有効になった時点で最新ページを突き合わせる。
const timelineSubscribeTimeout = Duration(seconds: 5);

/// タイムラインの投稿一覧。新しい順に [timelinePageSize] 件ずつ読み込む。
///
/// Realtime は INSERT と DELETE だけを購読し、一覧に足す・外す。
/// UPDATE は購読しないので、いいね等のたびに全端末が再計算することはない。
/// Postgres Changes は切断中のイベントを再送しないため、購読が有効になるたびに
/// 最新ページを取り直して突き合わせる。
@Riverpod(keepAlive: true)
class TimelinePosts extends _$TimelinePosts {
  final _logger = Logger();
  List<String>? _friendIds;

  /// 再構築のたびに進める。rebuild でも notifier は同じインスタンスのままなので、
  /// await をまたいだ結果が今の一覧に属するかはこの値で判定する。
  var _generation = 0;

  /// 1ページ目の取得中に届いた投稿。取得結果と合わせてから一覧にする。
  List<Posts>? _pendingInserts;

  /// この世代で DELETE を受け取った ID。取得結果に古い行が混ざっても戻さない。
  var _deletedIds = <int>{};

  @override
  Future<TimelinePostsState> build({required bool friendsOnly}) async {
    final generation = ++_generation;
    _pendingInserts = null;
    _deletedIds = <int>{};
    final friendIds = friendsOnly
        ? await ref.watch(friendUserIdsProvider.future)
        : null;
    if (generation != _generation) {
      return const TimelinePostsState();
    }
    _friendIds = friendIds;
    if (friendIds != null && friendIds.isEmpty) {
      return const TimelinePostsState();
    }
    final pending = <Posts>[];
    _pendingInserts = pending;
    final subscribed = Completer<void>();
    _listen(generation: generation, initialSubscribed: subscribed);
    await subscribed.future.timeout(timelineSubscribeTimeout, onTimeout: () {});
    if (!subscribed.isCompleted) {
      subscribed.complete();
    }
    if (generation != _generation) {
      return const TimelinePostsState();
    }
    final List<Posts> page;
    try {
      page = await _fetchPage(friendIds: friendIds);
    } finally {
      if (generation == _generation) {
        _pendingInserts = null;
      }
    }
    return TimelinePostsState(
      posts: _visible([...pending, ...page]),
      hasMore: page.length >= timelinePageSize,
    );
  }

  /// 一覧の末尾より古い投稿を1ページ分追加する。
  Future<void> loadMore() async {
    final current = state.value;
    if (state.isLoading ||
        current == null ||
        !current.hasMore ||
        current.isLoadingMore ||
        current.posts.isEmpty) {
      return;
    }
    final generation = _generation;
    state = AsyncData(
      current.copyWith(isLoadingMore: true, loadMoreFailed: false),
    );
    final oldestId = current.posts
        .map((post) => post.id)
        .reduce((a, b) => a < b ? a : b);
    try {
      final next = await _fetchPage(
        friendIds: _friendIds,
        beforeId: oldestId,
      );
      final latest = state.value;
      if (generation != _generation || state.isLoading || latest == null) {
        return;
      }
      state = AsyncData(
        latest.copyWith(
          posts: _visible([...latest.posts, ...next]),
          hasMore: next.length >= timelinePageSize,
          isLoadingMore: false,
        ),
      );
    } on Object catch (e, s) {
      _logger.e('timeline loadMore failed', error: e, stackTrace: s);
      final latest = state.value;
      if (generation != _generation || state.isLoading || latest == null) {
        return;
      }
      state = AsyncData(
        latest.copyWith(isLoadingMore: false, loadMoreFailed: true),
      );
    }
  }

  Future<List<Posts>> _fetchPage({
    List<String>? friendIds,
    int? beforeId,
  }) async {
    final rows = await ref
        .read(fetchPostServiceProvider.notifier)
        .getTimelinePage(
          limit: timelinePageSize,
          beforeId: beforeId,
          userIds: friendIds,
        );
    final posts = <Posts>[];
    for (final row in rows) {
      try {
        posts.add(Posts.fromJson(row));
      } on Object catch (e, s) {
        _logger.w(
          'timeline: skip invalid post (fromJson failed)',
          error: e,
          stackTrace: s,
        );
      }
    }
    return posts;
  }

  void _listen({
    required int generation,
    required Completer<void> initialSubscribed,
  }) {
    final dispose = ref
        .read(timelineRealtimeProvider)
        .listen(
          topic: 'timeline_posts_${friendsOnly ? 'friends' : 'all'}',
          onInsert: (record) {
            if (generation == _generation) {
              handleInsert(record);
            }
          },
          onDelete: (oldRecord) {
            if (generation == _generation) {
              handleDelete(oldRecord);
            }
          },
          onSubscribed: () {
            if (generation != _generation) {
              return;
            }
            if (!initialSubscribed.isCompleted) {
              initialSubscribed.complete();
              return;
            }
            unawaited(_reconcileNewest(generation));
          },
        );
    ref.onDispose(dispose);
  }

  /// Realtime で届いた INSERT の行を一覧に反映する。
  @visibleForTesting
  void handleInsert(Map<String, dynamic> record) {
    final authorId = record['user_id'];
    if (authorId is! String) {
      return;
    }
    final friendIds = _friendIds;
    if (friendIds != null && !friendIds.contains(authorId)) {
      return;
    }
    final blockList = ref.read(blockListProvider).value ?? const [];
    if (blockList.contains(authorId)) {
      return;
    }
    final Posts post;
    try {
      post = Posts.fromJson(record);
    } on Object catch (e, s) {
      _logger.w(
        'timeline: skip invalid inserted post',
        error: e,
        stackTrace: s,
      );
      return;
    }
    final pending = _pendingInserts;
    if (pending != null) {
      pending.add(post);
      return;
    }
    final current = state.value;
    if (current == null || current.posts.any((p) => p.id == post.id)) {
      return;
    }
    state = AsyncData(current.copyWith(posts: [post, ...current.posts]));
  }

  /// Realtime で届いた DELETE の行を一覧から外す。
  /// RLS 下の DELETE は主キーしか届かないので、ID だけを見る。
  @visibleForTesting
  void handleDelete(Map<String, dynamic> oldRecord) {
    final rawId = oldRecord['id'];
    if (rawId is! num) {
      return;
    }
    final id = rawId.toInt();
    _deletedIds.add(id);
    _pendingInserts?.removeWhere((post) => post.id == id);
    final current = state.value;
    if (current == null || !current.posts.any((post) => post.id == id)) {
      return;
    }
    state = AsyncData(
      current.copyWith(
        posts: current.posts.where((post) => post.id != id).toList(),
      ),
    );
  }

  /// 購読が有効になり直した時に、最新ページを取り直して一覧と突き合わせる。
  /// 切断中に取りこぼした INSERT を足し、DELETE された投稿を外す。
  Future<void> _reconcileNewest(int generation) async {
    final List<Posts> fetched;
    try {
      fetched = await _fetchPage(friendIds: _friendIds);
    } on Object catch (e, s) {
      _logger.e('timeline reconcile failed', error: e, stackTrace: s);
      return;
    }
    if (generation != _generation) {
      return;
    }
    final pending = _pendingInserts;
    if (pending != null) {
      pending.addAll(fetched);
      return;
    }
    final current = state.value;
    if (state.isLoading || current == null) {
      return;
    }
    final fullPage = fetched.length >= timelinePageSize;
    if (current.posts.isEmpty || fetched.isEmpty) {
      state = AsyncData(
        current.copyWith(posts: _visible(fetched), hasMore: fullPage),
      );
      return;
    }
    final oldestFetched = fetched
        .map((post) => post.id)
        .reduce((a, b) => a < b ? a : b);
    final newestLoaded = current.posts
        .map((post) => post.id)
        .reduce((a, b) => a > b ? a : b);
    if (fullPage && oldestFetched > newestLoaded) {
      // 取りこぼしが1ページを超え、間がつながらない。一覧ごと作り直す。
      ref.invalidateSelf();
      return;
    }
    // 取り直した範囲にある既存の投稿は、取り直した結果で置き換える。
    // 範囲内で結果に無いものは、切断中に削除されたとみなして外す。
    bool covered(Posts post) => !fullPage || post.id >= oldestFetched;
    state = AsyncData(
      current.copyWith(
        posts: _visible([
          ...fetched,
          ...current.posts.where((post) => !covered(post)),
        ]),
        hasMore: fullPage && current.hasMore,
      ),
    );
  }

  /// ID の重複と DELETE 済みの投稿を除き、新しい順に並べる。
  /// 同じ ID は先に現れたものを残す。
  List<Posts> _visible(Iterable<Posts> posts) {
    final byId = <int, Posts>{};
    for (final post in posts) {
      if (!_deletedIds.contains(post.id)) {
        byId.putIfAbsent(post.id, () => post);
      }
    }
    return byId.values.toList()..sort((a, b) => b.id.compareTo(a.id));
  }
}
