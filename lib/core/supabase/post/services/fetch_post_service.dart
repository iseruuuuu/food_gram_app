import 'package:food_gram_app/core/cache/cache_manager.dart';
import 'package:food_gram_app/core/model/posts.dart';
import 'package:food_gram_app/core/supabase/current_user_provider.dart';
import 'package:food_gram_app/core/supabase/post/post_visibility.dart';
import 'package:food_gram_app/core/supabase/post/providers/block_list_provider.dart';
import 'package:food_gram_app/core/supabase/user/providers/friend_user_ids_provider.dart';
import 'package:logger/logger.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

part 'fetch_post_service.g.dart';

/// `saved_posts_` キャッシュのキー。ID の並びが違っても同じになる。
String savedPostsCacheKey(List<String> postIds) {
  final intIds = postIds
      .map(int.tryParse)
      .whereType<int>()
      .toList(growable: false);
  if (intIds.isEmpty) {
    return 'saved_posts_';
  }
  final sortedIds = List<int>.from(intIds)..sort();
  return 'saved_posts_${sortedIds.join('_')}';
}

/// いいね一覧を取り直す直前に、同じ ID 列の行キャッシュだけを捨てる。
void invalidateSavedPostsCache(List<String> postIds) {
  if (postIds.isEmpty) {
    return;
  }
  CacheManager().invalidate(savedPostsCacheKey(postIds));
}

/// 保存した投稿 ID 列から `posts` 行を取得する
Future<List<Map<String, dynamic>>> fetchStoredPostRowsForIds(
  SupabaseClient client,
  List<String> postIds,
) async {
  if (postIds.isEmpty) {
    return [];
  }
  final intIds = postIds
      .map(int.tryParse)
      .whereType<int>()
      .toList(growable: false);
  if (intIds.isEmpty) {
    return [];
  }
  final sortedIds = List<int>.from(intIds)..sort();
  // 表示順は呼び出し側の ID 列で決める。.order は通知取得と同形のクエリに寄せる。
  return CacheManager().get<List<Map<String, dynamic>>>(
    key: savedPostsCacheKey(postIds),
    fetcher: () async {
      final rows = await client
          .from('posts')
          .select(postsSelectColumns)
          .inFilter('id', sortedIds);
      final out = <Map<String, dynamic>>[];
      for (final row in rows) {
        out.add(Map<String, dynamic>.from(row as Map));
      }
      return out;
    },
    duration: const Duration(minutes: 5),
  );
}

@Riverpod(keepAlive: true)
class FetchPostService extends _$FetchPostService {
  @override
  Future<void> build() async {
    ref.watch(blockListProvider);
  }

  final logger = Logger();
  final _cacheManager = CacheManager();

  SupabaseClient get _supabase => ref.read(supabaseProvider);

  /// 閲覧者に見える投稿を取得（本人とフレンド以外の非公開は除く）
  Future<List<Map<String, dynamic>>> getPosts() async {
    final viewerId = ref.read(currentUserProvider);
    final friendIds = await ref.read(friendUserIdsProvider.future);
    return _cacheManager.get<List<Map<String, dynamic>>>(
      key: 'all_posts_${viewerId}_${friendIdsCacheToken(friendIds)}',
      fetcher: () async {
        final posts = await _supabase
            .from('posts')
            .select(postsSelectColumns)
            .order('created_at', ascending: false);
        return posts
            .where(
              (post) => isPostVisibleToViewer(
                isPrivate: post['is_anonymous'] == true,
                authorId: post['user_id'] as String? ?? '',
                viewerId: viewerId,
                friendUserIds: friendIds,
              ),
            )
            .toList();
      },
      duration: const Duration(minutes: 2),
    );
  }

  /// タイムライン用に、新しい順で1ページ分の投稿を取得する。
  /// [beforeId] を渡すとそれより古い投稿だけ、[userIds] を渡すとその投稿者だけに絞る。
  Future<List<Map<String, dynamic>>> getTimelinePage({
    required int limit,
    int? beforeId,
    List<String>? userIds,
  }) {
    var query = _supabase.from('posts').select(postsSelectColumns);
    if (beforeId != null) {
      query = query.lt('id', beforeId);
    }
    if (userIds != null) {
      query = query.inFilter('user_id', userIds);
    }
    return query.order('id', ascending: false).limit(limit);
  }

  /// 特定ユーザーの投稿を取得。
  /// 自分とフレンドのプロフィールでは非公開も含める。
  Future<List<Map<String, dynamic>>> getPostsFromUser(String userId) async {
    final friendIds = await ref.read(friendUserIdsProvider.future);
    final blockedIds = await ref.read(blockListProvider.future);
    final includePrivate =
        ref.read(currentUserProvider) == userId || friendIds.contains(userId);
    return _cacheManager.get<List<Map<String, dynamic>>>(
      key:
          'user_posts_${userId}_${includePrivate}_'
          '${blockListCacheToken(blockedIds)}',
      fetcher: () async {
        var query = _supabase
            .from('posts')
            .select(postsSelectColumns)
            .eq('user_id', userId);
        if (!includePrivate) {
          query = query.eq('is_anonymous', false);
        }
        final posts = await query.order('created_at', ascending: false);
        return posts
            .where((post) => !blockedIds.contains(post['user_id']))
            .toList();
      },
      duration: const Duration(minutes: 5),
    );
  }

  /// 保存した投稿IDのリストから投稿を取得
  Future<List<Map<String, dynamic>>> getStoredPosts(
    List<String> postIds,
  ) {
    return fetchStoredPostRowsForIds(_supabase, postIds);
  }

  /// レストラン名で投稿を取得（新しい順。ブロックユーザーを除く）
  Future<List<Map<String, dynamic>>> getPostsByRestaurantName(
    String restaurant,
  ) async {
    final blockedIds = await ref.read(blockListProvider.future);
    return _cacheManager.get<List<Map<String, dynamic>>>(
      key:
          'restaurant_name_posts_${restaurant}_'
          '${blockListCacheToken(blockedIds)}',
      fetcher: () async {
        final posts = await _supabase
            .from('posts')
            .select(postsSelectColumns)
            .eq('restaurant', restaurant)
            .order('created_at', ascending: false);
        final visible = <Map<String, dynamic>>[];
        for (final post in posts) {
          final authorId = post['user_id'] as String? ?? '';
          if (blockedIds.contains(authorId)) {
            continue;
          }
          visible.add(post);
        }
        return visible;
      },
      duration: const Duration(minutes: 5),
    );
  }
}
