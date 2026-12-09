import 'dart:async';

import 'package:flutter/material.dart';
import 'package:food_gram_app/core/analytics/analytics_event.dart';
import 'package:food_gram_app/core/analytics/firebase_analytics_service.dart';
import 'package:food_gram_app/core/config/constants/url.dart';
import 'package:food_gram_app/core/local/shared_preference.dart';
import 'package:food_gram_app/core/model/post_deail_list_mode.dart';
import 'package:food_gram_app/core/model/post_detail_feed.dart';
import 'package:food_gram_app/core/model/posts.dart';
import 'package:food_gram_app/core/model/result.dart';
import 'package:food_gram_app/core/notification/firebase_messaging_service.dart';
import 'package:food_gram_app/core/supabase/current_user_provider.dart';
import 'package:food_gram_app/core/supabase/post/post_visibility.dart';
import 'package:food_gram_app/core/supabase/post/providers/block_list_provider.dart';
import 'package:food_gram_app/core/supabase/post/providers/liked_post_provider.dart';
import 'package:food_gram_app/core/supabase/post/providers/timeline_posts_provider.dart';
import 'package:food_gram_app/core/supabase/post/repository/delete_repository.dart';
import 'package:food_gram_app/core/supabase/post/repository/detail_post_repository.dart';
import 'package:food_gram_app/core/supabase/post/repository/heart_repository.dart';
import 'package:food_gram_app/core/supabase/user/providers/friend_user_ids_provider.dart';
import 'package:food_gram_app/core/utils/helpers/url_launch_helper.dart';
import 'package:food_gram_app/core/utils/provider/loading.dart';
import 'package:food_gram_app/ui/component/modal_sheet/app_map_select_modal_sheet.dart';
import 'package:food_gram_app/ui/screen/post_detail/post_detail_state.dart';
import 'package:logger/logger.dart';
import 'package:map_launcher/map_launcher.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'post_detail_view_model.g.dart';

@riverpod
class PostDetailViewModel extends _$PostDetailViewModel {
  @override
  PostDetailState build({
    PostDetailState? initState,
  }) {
    return initState ?? const PostDetailState();
  }

  Loading get _loading => ref.read(loadingProvider.notifier);
  final preference = Preference();
  final logger = Logger();

  /// 投稿の保存状態を初期化時にチェック
  Future<void> initializeStoreState(int postId) async {
    final storeList = await preference.getStringList(PreferenceKey.storeList);
    final isAlreadyStored = storeList.contains(postId.toString());
    state = state.copyWith(isStore: isAlreadyStored);
  }

  /// いいね状態を初期化時にチェック
  Future<void> initializeHeartState(int postId, int initialHeart) async {
    final heartList = await preference.getStringList(PreferenceKey.heartList);
    final isAlreadyHearted = heartList.contains(postId.toString());
    state = state.copyWith(
      heart: initialHeart,
      heartList: heartList,
      isHeart: isAlreadyHearted,
    );
  }

  /// いいね処理。成功で true、 revert すべき時は false。
  Future<bool> handleHeart({
    required Posts posts,
    required String currentUser,
    required String userId,
  }) async {
    if (userId == currentUser) {
      return false;
    }
    final postId = posts.id.toString();
    final heartRepo = ref.read(heartRepositoryProvider.notifier);
    final isThisPostHearted = state.heartList.contains(postId);
    if (isThisPostHearted) {
      final result = await heartRepo.decrementHeart(posts);
      if (result is Success) {
        state = state.copyWith(
          isAppearHeart: false,
          heartList: List.from(state.heartList)..remove(postId),
        );
        await preference.setStringList(
          PreferenceKey.heartList,
          state.heartList,
        );
        await rebuildLikedPostProviders(
          () => ref.invalidate(likedPostIdsProvider),
        );
        return true;
      }
      logger.e('いいねの減算に失敗しました: ${(result as Failure).error}');
      return false;
    }
    final result = await heartRepo.incrementHeart(posts);
    if (result is Success) {
      state = state.copyWith(
        isAppearHeart: true,
        heartList: List.from(state.heartList)..add(postId),
      );
      await preference.setStringList(
        PreferenceKey.heartList,
        state.heartList,
      );
      await rebuildLikedPostProviders(
        () => ref.invalidate(likedPostIdsProvider),
      );
      unawaited(
        ref
            .read(firebaseAnalyticsServiceProvider)
            .logEvent(
              name: AnalyticsEvent.postLike,
              parameters: {AnalyticsParam.postId: posts.id},
            ),
      );
      unawaited(
        () async {
          try {
            final currentUserData = await getUserData(currentUser);
            final name = currentUserData['name'];
            final likerName = (name is String ? name : null) ?? '誰か';
            final firebaseMessagingService = FirebaseMessagingService();
            await firebaseMessagingService.sendHeartNotification(
              postOwnerId: userId,
              postId: posts.id,
              likerName: likerName,
              likerUserId: currentUser,
            );
            logger.i(
              'いいね通知を送信しました: '
              '投稿者ID=$userId, 投稿ID=${posts.id}, いいねした人=$likerName',
            );
          } on Exception catch (e, s) {
            logger.e('いいね通知の送信に失敗しました: $e\n$s');
          }
        }(),
      );
      return true;
    }
    logger.e('いいねの加算に失敗しました: ${(result as Failure).error}');
    return false;
  }

  Future<bool> delete(Posts posts) async {
    _loading.state = true;
    final result = await ref
        .read(deleteRepositoryProvider.notifier)
        .deletePost(posts);
    await result.when(
      success: (_) {
        state = state.copyWith(isSuccess: true);
        unawaited(
          ref
              .read(firebaseAnalyticsServiceProvider)
              .logEvent(
                name: AnalyticsEvent.postDelete,
                parameters: {AnalyticsParam.postId: posts.id},
              ),
        );
        ref
          ..invalidate(timelinePostsProvider)
          ..invalidate(blockListProvider);
      },
      failure: (_) {
        state = state.copyWith(isSuccess: false);
      },
    );
    _loading.state = false;
    return state.isSuccess;
  }

  Future<bool> block(String userId) async {
    _loading.state = true;
    final blockList = await preference.getStringList(PreferenceKey.blockList);
    blockList.add(userId);
    await Preference().setStringList(PreferenceKey.blockList, blockList);
    ref.invalidate(blockListProvider);
    await Future<void>.delayed(const Duration(seconds: 2));
    _loading.state = false;
    return true;
  }

  Future<void> store({
    required int postId,
    required VoidCallback openSnackBar,
  }) async {
    final storeList = await preference.getStringList(PreferenceKey.storeList);
    final parsePostId = postId.toString();
    final isCurrentlyStored = storeList.contains(parsePostId);

    if (isCurrentlyStored) {
      storeList.remove(parsePostId);
      await preference.setStringList(PreferenceKey.storeList, storeList);
      state = state.copyWith(isStore: false);
    } else {
      storeList.add(parsePostId);
      await preference.setStringList(PreferenceKey.storeList, storeList);
      state = state.copyWith(isStore: true);
      openSnackBar();
      unawaited(
        ref.read(firebaseAnalyticsServiceProvider).logPostSave(postId),
      );
    }
  }

  void openUrl(String restaurant) {
    LaunchUrlHelper().open(URL.search(restaurant));
  }

  void openSelectedMap(
    BuildContext context,
    String restaurant,
    double lat,
    double lng,
    VoidCallback? openSnackBar,
  ) {
    showModalBottomSheet<void>(
      context: context,
      builder: (context) {
        return AppMapSelectModalSheet(
          onMapSelected: (mapType) {
            openMap(
              restaurant: restaurant,
              lat: lat,
              lng: lng,
              mapType: mapType,
              openSnackBar: openSnackBar,
            );
          },
        );
      },
    );
  }

  Future<void> openMap({
    required String restaurant,
    required double lat,
    required double lng,
    required MapType mapType,
    VoidCallback? openSnackBar,
  }) async {
    final isAvailable = await MapLauncher.isMapAvailable(mapType);
    if (isAvailable != true) {
      openSnackBar?.call();
      return;
    }
    await MapLauncher.showMarker(
      mapType: mapType,
      coords: Coords(lat, lng),
      title: restaurant,
    );
  }

  /// スクロール時に新しい投稿を取得
  Future<void> fetchMorePosts() async {
    // 現在の投稿リストを取得
    final currentPosts = state.posts;
    if (currentPosts.isEmpty) {
      return;
    }
    // 新しい投稿を取得
    final result = await ref
        .read(detailPostRepositoryProvider.notifier)
        .getSequentialPosts(
          currentPostId: currentPosts.last.id,
        );

    result.when(
      success: (newPosts) {
        // 新しい投稿をリストに追加
        state = state.copyWith(
          posts: [...currentPosts, ...newPosts.map((model) => model.posts)],
        );
      },
      failure: (error) {
        // エラーハンドリング
        logger.e('Failed to fetch more posts: $error');
      },
    );
  }

  /// ユーザーデータを取得
  Future<Map<String, dynamic>> getUserData(String userId) {
    return ref.read(detailPostRepositoryProvider.notifier).getUserData(userId);
  }
}

@riverpod
class PostsViewModel extends _$PostsViewModel {
  @override
  PostState build(int postId) {
    getData(postId);
    return const PostState.loading();
  }

  final logger = Logger();

  Future<void> getData(int postId) async {
    state = const PostState.loading();
    try {
      final result = await ref
          .read(detailPostRepositoryProvider.notifier)
          .getPost(postId);
      final friendIds = await ref.read(friendUserIdsProvider.future);
      result.when(
        success: (posts) {
          final viewerId = ref.read(currentUserProvider);
          if (!isPostVisibleToViewer(
            isPrivate: posts.isAnonymous,
            authorId: posts.userId,
            viewerId: viewerId,
            friendUserIds: friendIds,
          )) {
            state = const PostState.error();
            return;
          }
          state = PostState.data(posts: posts);
        },
        failure: (error) {
          state = const PostState.error();
        },
      );
    } on Exception catch (error) {
      logger.e(error);
      state = const PostState.error();
    }
  }

  void setUser(Posts posts) {
    state.whenOrNull(
      data: (_) {
        state = PostState.data(posts: posts);
      },
    );
  }
}

/// 投稿詳細のリストを mode に応じて出し分け
@immutable
class PostDetailListInput {
  const PostDetailListInput({
    required this.initialPost,
    required this.mode,
    this.profileUserId,
    this.restaurant,
    this.categoryName,
  });
  final Posts initialPost;
  final PostDetailListMode mode;
  final String? profileUserId;
  final String? restaurant;
  final String? categoryName;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is PostDetailListInput &&
            other.mode == mode &&
            other.profileUserId == profileUserId &&
            other.restaurant == restaurant &&
            other.categoryName == categoryName &&
            other.initialPost.id == initialPost.id;
  }

  @override
  int get hashCode => Object.hash(
    mode,
    profileUserId,
    restaurant,
    categoryName,
    initialPost.id,
  );
}

@riverpod
class PostDetailList extends _$PostDetailList {
  late PostDetailListInput _listInput;
  final _logger = Logger();
  var _loadingNewer = false;
  var _loadingOlder = false;

  @override
  Future<PostDetailListResult> build(PostDetailListInput listInput) {
    _listInput = listInput;
    ref.watch(blockListProvider);
    return ref
        .read(detailPostRepositoryProvider.notifier)
        .getPostDetailList(
          initialPost: listInput.initialPost,
          mode: listInput.mode,
          profileUserId: listInput.profileUserId,
          restaurant: listInput.restaurant,
          categoryName: listInput.categoryName,
        );
  }

  Future<void> loadNewer() async {
    final current = state.asData?.value;
    if (current == null ||
        _loadingNewer ||
        !current.hasMoreNewer ||
        current.posts.isEmpty) {
      return;
    }
    _loadingNewer = true;
    state = AsyncData(current.copyWith(isLoadingNewer: true));
    try {
      final browsing = current.posts;
      final extra = await ref
          .read(detailPostRepositoryProvider.notifier)
          .getPostDetailPage(
            cursorPost: browsing.first,
            mode: _listInput.mode,
            direction: PostDetailPageDirection.newer,
            profileUserId: _listInput.profileUserId,
            restaurant: _listInput.restaurant,
            categoryName: _listInput.categoryName,
            browsingPosts: browsing,
          );
      final latest = state.asData?.value ?? current;
      final merged = _mergeDetailPage(
        current: latest.posts,
        extra: extra.posts,
        newer: true,
      );
      state = AsyncData(
        latest.copyWith(
          posts: merged,
          hasMoreNewer: extra.hasMore,
          isLoadingNewer: false,
        ),
      );
    } on Exception catch (error) {
      _logger.e('Failed to load newer posts: $error');
      final latest = state.asData?.value ?? current;
      state = AsyncData(latest.copyWith(isLoadingNewer: false));
    } finally {
      _loadingNewer = false;
    }
  }

  Future<void> loadOlder() async {
    final current = state.asData?.value;
    if (current == null ||
        _loadingOlder ||
        !current.hasMoreOlder ||
        current.posts.isEmpty) {
      return;
    }
    _loadingOlder = true;
    state = AsyncData(current.copyWith(isLoadingOlder: true));
    try {
      final browsing = current.posts;
      final extra = await ref
          .read(detailPostRepositoryProvider.notifier)
          .getPostDetailPage(
            cursorPost: browsing.last,
            mode: _listInput.mode,
            direction: PostDetailPageDirection.older,
            profileUserId: _listInput.profileUserId,
            restaurant: _listInput.restaurant,
            categoryName: _listInput.categoryName,
            browsingPosts: browsing,
          );
      final latest = state.asData?.value ?? current;
      final merged = _mergeDetailPage(
        current: latest.posts,
        extra: extra.posts,
        newer: false,
      );
      state = AsyncData(
        latest.copyWith(
          posts: merged,
          hasMoreOlder: extra.hasMore,
          isLoadingOlder: false,
        ),
      );
    } on Exception catch (error) {
      _logger.e('Failed to load older posts: $error');
      final latest = state.asData?.value ?? current;
      state = AsyncData(latest.copyWith(isLoadingOlder: false));
    } finally {
      _loadingOlder = false;
    }
  }

  List<Posts> _mergeDetailPage({
    required List<Posts> current,
    required List<Posts> extra,
    required bool newer,
  }) {
    if (_listInput.mode == PostDetailListMode.liked) {
      return mergePostsPreservingOrder(
        current: current,
        extra: extra,
        prepend: newer,
      );
    }
    return mergePostsNewestFirst(current, extra);
  }
}
