import 'dart:async';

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

  @override
  Future<TimelinePostsState> build({required bool friendsOnly}) async {
    final friendIds = friendsOnly
        ? await ref.watch(friendUserIdsProvider.future)
        : null;
    _friendIds = friendIds;
    if (friendIds != null && friendIds.isEmpty) {
      return const TimelinePostsState();
    }
    _listenNewPosts(friendIds);
    final posts = await _fetchPage(friendIds: friendIds);
    return TimelinePostsState(
      posts: posts,
      hasMore: posts.length >= timelinePageSize,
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
    state = AsyncData(current.copyWith(isLoadingMore: true));
    final oldestId = current.posts
        .map((post) => post.id)
        .reduce((a, b) => a < b ? a : b);
    try {
      final next = await _fetchPage(
        friendIds: _friendIds,
        beforeId: oldestId,
      );
      final latest = state.value;
      if (!ref.mounted || state.isLoading || latest == null) {
        return;
      }
      final knownIds = latest.posts.map((post) => post.id).toSet();
      state = AsyncData(
        latest.copyWith(
          posts: [
            ...latest.posts,
            ...next.where((post) => !knownIds.contains(post.id)),
          ],
          hasMore: next.length >= timelinePageSize,
          isLoadingMore: false,
        ),
      );
    } on Object catch (e, s) {
      _logger.e('timeline loadMore failed', error: e, stackTrace: s);
      final latest = state.value;
      if (ref.mounted && latest != null) {
        state = AsyncData(latest.copyWith(isLoadingMore: false));
      }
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

  void _listenNewPosts(List<String>? friendIds) {
    final supabase = ref.read(supabaseProvider);
    final viewerId = ref.read(currentUserProvider);
    final channel = supabase
        .channel('timeline_new_posts_${friendsOnly ? 'friends' : 'all'}')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'posts',
          callback: (payload) {
            final authorId = payload.newRecord['user_id'];
            if (authorId is! String || authorId == viewerId) {
              return;
            }
            if (friendIds != null && !friendIds.contains(authorId)) {
              return;
            }
            final blockList = ref.read(blockListProvider).value ?? const [];
            if (blockList.contains(authorId)) {
              return;
            }
            final current = state.value;
            if (!ref.mounted || state.isLoading || current == null) {
              return;
            }
            final Posts post;
            try {
              post = Posts.fromJson(payload.newRecord);
            } on Object catch (e, s) {
              _logger.w(
                'timeline: skip invalid inserted post',
                error: e,
                stackTrace: s,
              );
              return;
            }
            if (current.posts.any((p) => p.id == post.id)) {
              return;
            }
            state = AsyncData(
              current.copyWith(posts: [post, ...current.posts]),
            );
          },
        )
        .subscribe();
    ref.onDispose(() => unawaited(supabase.removeChannel(channel)));
  }
}
