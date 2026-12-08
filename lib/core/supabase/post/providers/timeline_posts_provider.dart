import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:food_gram_app/core/model/posts.dart';
import 'package:food_gram_app/core/supabase/current_user_provider.dart';
import 'package:food_gram_app/core/supabase/post/providers/block_list_provider.dart';
import 'package:food_gram_app/core/supabase/post/providers/timeline_posts_state.dart';
import 'package:food_gram_app/core/supabase/post/services/fetch_post_service.dart';
import 'package:food_gram_app/core/supabase/user/providers/friend_user_ids_provider.dart';
import 'package:logger/logger.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

part 'timeline_posts_provider.g.dart';

const timelinePageSize = 30;

/// タイムラインの投稿一覧。新しい順に [timelinePageSize] 件ずつ読み込む。
///
/// Realtime は INSERT だけを購読し、新しい投稿を先頭に足す。
/// UPDATE は購読しないので、いいね等のたびに全端末が再計算することはない。
@Riverpod(keepAlive: true)
class TimelinePosts extends _$TimelinePosts {
  final _logger = Logger();
  List<String>? _friendIds;

  /// 再構築のたびに進める。rebuild でも notifier は同じインスタンスのままなので、
  /// await をまたいだ結果が今の一覧に属するかはこの値で判定する。
  var _generation = 0;

  /// 1ページ目の取得中に届いた INSERT。取得結果と合わせてから一覧にする。
  List<Posts>? _pendingInserts;

  @override
  Future<TimelinePostsState> build({required bool friendsOnly}) async {
    final generation = ++_generation;
    _pendingInserts = null;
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
    _listenNewPosts(generation: generation);
    final List<Posts> page;
    try {
      page = await _fetchPage(friendIds: friendIds);
    } finally {
      if (generation == _generation) {
        _pendingInserts = null;
      }
    }
    return TimelinePostsState(
      posts: _mergeNewestFirst([...pending, ...page]),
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
          posts: _mergeNewestFirst([...latest.posts, ...next]),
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

  void _listenNewPosts({required int generation}) {
    final supabase = ref.read(supabaseProvider);
    final channel = supabase
        .channel('timeline_new_posts_${friendsOnly ? 'friends' : 'all'}')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'posts',
          callback: (payload) {
            if (generation == _generation) {
              handleInsert(payload.newRecord);
            }
          },
        )
        .subscribe();
    ref.onDispose(() => unawaited(supabase.removeChannel(channel)));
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

  static List<Posts> _mergeNewestFirst(Iterable<Posts> posts) {
    final byId = <int, Posts>{};
    for (final post in posts) {
      byId.putIfAbsent(post.id, () => post);
    }
    return byId.values.toList()..sort((a, b) => b.id.compareTo(a.id));
  }
}
