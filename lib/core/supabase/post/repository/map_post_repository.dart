import 'dart:async';

import 'package:food_gram_app/core/cache/map_posts_disk_cache.dart';
import 'package:food_gram_app/core/home_widget/calendar_home_widget_sync.dart';
import 'package:food_gram_app/core/model/model.dart';
import 'package:food_gram_app/core/model/posts.dart';
import 'package:food_gram_app/core/model/result.dart';
import 'package:food_gram_app/core/model/users.dart';
import 'package:food_gram_app/core/supabase/current_user_provider.dart';
import 'package:food_gram_app/core/supabase/post/post_visibility.dart';
import 'package:food_gram_app/core/supabase/post/providers/block_list_provider.dart';
import 'package:food_gram_app/core/supabase/post/services/map_post_service.dart';
import 'package:food_gram_app/core/supabase/user/providers/friend_user_ids_provider.dart';
import 'package:maplibre_gl/maplibre_gl.dart' show LatLng;
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'map_post_repository.g.dart';

@Riverpod(keepAlive: true)
class MapPostRepository extends _$MapPostRepository {
  @override
  Future<void> build() async {}

  /// マップ表示のレストランの投稿を全部取得ロジック
  Future<Result<List<Posts>, Exception>> getRestaurantPosts({
    required double lat,
    required double lng,
  }) async {
    final result = await ref
        .read(mapPostServiceProvider.notifier)
        .getRestaurantPosts(lat: lat, lng: lng);
    return result.when(
      success: (data) => Success(data.map(Posts.fromJson).toList()),
      failure: Failure.new,
    );
  }

  /// レストラン名で投稿一覧を取得（Repository経由）
  Future<List<Posts>> getPostsByRestaurantName({
    required String name,
  }) async {
    final data = await ref
        .read(mapPostServiceProvider.notifier)
        .getPostsByRestaurantName(name);
    return data.map(Posts.fromJson).toList();
  }
}

/// 端末保存の投稿を使ったユーザー。起動ごとに1回だけ使う
final _diskCacheUsedViewers = <String>{};

/// マップ表示のレストランの投稿を全部取得するProvider
@Riverpod(keepAlive: true)
class MapRepository extends _$MapRepository {
  @override
  Future<List<Posts>> build() async {
    // 取得中にサービスが dispose されないよう依存を張る
    ref.watch(mapPostServiceProvider);
    final viewerId = ref.read(currentUserProvider);
    // 投稿後・ブロック変更後の invalidate では古い保存分を見せない
    if (viewerId != null && _diskCacheUsedViewers.add(viewerId)) {
      final cached = await MapPostsDiskCache.read(viewerId);
      if (cached != null && ref.mounted) {
        unawaited(_refreshInBackground(viewerId));
        return _visibleNow(cached, viewerId: viewerId);
      }
    }
    return _fetch(viewerId);
  }

  Future<List<Posts>> _fetch(String? viewerId) async {
    final response =
        await ref.read(mapPostServiceProvider.notifier).getMapPosts();
    if (viewerId != null) {
      unawaited(MapPostsDiskCache.write(viewerId, response));
    }
    return response.map(Posts.fromJson).toList();
  }

  Future<void> _refreshInBackground(String viewerId) async {
    try {
      final fresh = await _fetch(viewerId);
      if (ref.mounted) {
        state = AsyncData(fresh);
      }
    } on Object catch (_) {
      // 保存分を出したままにする。次回の invalidate で取り直す
    }
  }

  /// 保存時からフレンドやブロックが変わっていても、今の関係で見えない投稿を出さない
  static const _friendIdsWait = Duration(milliseconds: 500);

  Future<List<Posts>> _visibleNow(
    List<Posts> posts, {
    required String viewerId,
  }) async {
    final (blocked, friendIds) = await (
      ref.read(blockListProvider.future),
      _friendIdsOrEmpty(),
    ).wait;
    final blockedSet = blocked.toSet();
    final friendSet = friendIds.toSet();
    return posts
        .where(
          (p) =>
              !blockedSet.contains(p.userId) &&
              isPostVisibleToViewer(
                isPrivate: p.isAnonymous,
                authorId: p.userId,
                viewerId: viewerId,
                friendUserIds: friendSet,
              ),
        )
        .toList();
  }

  /// 回線が悪いと待たされるので、間に合わなければフレンドなしとして
  /// 他人の非公開投稿を隠す。最新の取得で正しく出し直す
  Future<List<String>> _friendIdsOrEmpty() async {
    try {
      return await ref
          .read(friendUserIdsProvider.future)
          .timeout(_friendIdsWait);
    } on Object catch (_) {
      return const [];
    }
  }
}

/// 近くの店舗一覧用の全候補投稿を取得するProvider。
/// 近い順の絞り込みは overview 側で、可視性フィルタの後に行う。
/// [centerLatLng] は呼び出し互換のため残している（取得内容には使わない）。
@riverpod
Future<List<Posts>> getNearByPosts(Ref ref, LatLng? centerLatLng) async {
  return ref.watch(mapRepositoryProvider.future);
}

/// 特定のレストランの投稿一覧を取得するProvider
@riverpod
Future<Result<List<Model>, Exception>> restaurantReviews(
  Ref ref, {
  required double lat,
  required double lng,
}) async {
  final result = await ref
      .read(mapPostServiceProvider.notifier)
      .getRestaurantPosts(lat: lat, lng: lng);
  return result.when(
    success: (data) async {
      final service = ref.read(mapPostServiceProvider.notifier);
      final userIds = data
          .map((postData) => postData['user_id'] as String?)
          .whereType<String>();
      final usersById = await service.getUsersData(userIds);
      final models = <Model>[];
      for (final postData in data) {
        final userId = postData['user_id'] as String?;
        final userData = userId == null ? null : usersById[userId];
        if (userData == null) {
          continue;
        }
        models.add(
          Model(Users.fromJson(userData), Posts.fromJson(postData)),
        );
      }
      return Success<List<Model>, Exception>(models);
    },
    failure: Failure<List<Model>, Exception>.new,
  );
}

/// 自分の投稿だけを取得するマップ用Provider
@Riverpod(keepAlive: true)
Future<List<Posts>> myMapRepository(Ref ref) async {
  ref.watch(mapPostServiceProvider);
  final response =
      await ref.read(mapPostServiceProvider.notifier).getMyMapPosts();
  final posts = response.map(Posts.fromJson).toList();
  CalendarHomeWidgetSync.scheduleSyncFromPosts(posts);
  return posts;
}
