import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:food_gram_app/core/analytics/analytics_event.dart';
import 'package:food_gram_app/core/analytics/firebase_analytics_service.dart';
import 'package:food_gram_app/core/model/posts.dart';
import 'package:food_gram_app/core/model/tag.dart';
import 'package:food_gram_app/core/supabase/post/providers/block_list_provider.dart';
import 'package:food_gram_app/core/supabase/post/providers/post_stream_provider.dart';
import 'package:food_gram_app/core/supabase/post/providers/timeline_posts_provider.dart';
import 'package:food_gram_app/core/supabase/post/providers/timeline_posts_state.dart';
import 'package:food_gram_app/core/supabase/user/providers/friend_user_ids_provider.dart';
import 'package:food_gram_app/gen/strings.g.dart';
import 'package:food_gram_app/router/router.dart';
import 'package:food_gram_app/ui/component/common/app_empty.dart';
import 'package:food_gram_app/ui/component/common/app_tab_error.dart';
import 'package:food_gram_app/ui/component/loading/app_tab_loading.dart';
import 'package:food_gram_app/ui/screen/tab/tab_state.dart';
import 'package:food_gram_app/ui/screen/tab/use_scroll_to_top_on_tab_trigger.dart';
import 'package:food_gram_app/ui/screen/time_line/components/timeline_category_tab_bar.dart';
import 'package:food_gram_app/ui/screen/time_line/components/timeline_feed_mode_tab_bar.dart';
import 'package:food_gram_app/ui/screen/time_line/components/timeline_feed_section.dart';
import 'package:food_gram_app/ui/screen/time_line/components/timeline_recommend_section.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

class TimeLineScreen extends HookConsumerWidget {
  const TimeLineScreen({super.key});

  static const int _tabIndex = TabIndex.home;
  static const _recommendCount = 4;

  /// 一覧の残りがこの高さを切ったら次のページを読む
  static const _loadMoreExtent = 800.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selectedCategoryIndex = useState(0);
    final recommendSeed = useState(0);
    final feedMode = useState(TimelineFeedMode.all);
    final categoriesData = ref.watch<List<CategoryData>>(categoriesProvider);
    final selectedCategoryName = categoriesData.isEmpty
        ? ''
        : (categoriesData[selectedCategoryIndex.value].isAllCategory
              ? ''
              : categoriesData[selectedCategoryIndex.value].name);
    final isFriendsFeed = feedMode.value == TimelineFeedMode.friends;
    final timelineProvider = timelinePostsProvider(friendsOnly: isFriendsFeed);
    final state = ref.watch(timelineProvider);
    final blockList = ref.watch(blockListProvider).value ?? const <String>[];
    final friendIdsAsync = isFriendsFeed
        ? ref.watch(friendUserIdsProvider)
        : null;
    final scrollController = useScrollController();
    useScrollToTopOnTabTrigger(
      ref: ref,
      scrollController: scrollController,
      tabIndex: _tabIndex,
    );

    void refreshProviders() {
      ref
        ..invalidate(timelineProvider)
        ..invalidate(blockListProvider);
      if (isFriendsFeed) {
        ref.invalidate(friendUserIdsProvider);
      }
    }

    void loadMoreIfNearEnd() {
      if (!context.mounted || !scrollController.hasClients) {
        return;
      }
      if (ref.read(timelineProvider).value?.loadMoreFailed ?? false) {
        return;
      }
      if (scrollController.position.extentAfter < _loadMoreExtent) {
        unawaited(ref.read(timelineProvider.notifier).loadMore());
      }
    }

    useEffect(() {
      scrollController.addListener(loadMoreIfNearEnd);
      return () => scrollController.removeListener(loadMoreIfNearEnd);
    }, [scrollController, isFriendsFeed]);

    // カテゴリ絞り込みで画面が埋まらない時も、続きを読みにいく。
    // リクエストが終わるたびに見直さないと、件数が同じままの時に止まってしまう。
    final loadedCount = state.value?.posts.length ?? 0;
    final isRequesting =
        state.isLoading || (state.value?.isLoadingMore ?? false);
    useEffect(() {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => loadMoreIfNearEnd(),
      );
      return null;
    }, [loadedCount, selectedCategoryName, isFriendsFeed, isRequesting]);

    final recommendCache = useMemoized(_RecommendCache.new);

    return Scaffold(
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(0),
        child: AppBar(
          surfaceTintColor: Colors.transparent,
          forceMaterialTransparency: true,
          elevation: 0,
        ),
      ),
      body: RefreshIndicator(
        color: Theme.of(context).colorScheme.primary,
        backgroundColor: Theme.of(context).colorScheme.surface,
        onRefresh: () async {
          ref
              .read(firebaseAnalyticsServiceProvider)
              .logEventUnawaited(name: AnalyticsEvent.timelineRefresh);
          recommendSeed.value = recommendSeed.value + 1;
          refreshProviders();
          try {
            await Future.wait<void>([
              ref.read(timelineProvider.future).then<void>((_) {}),
              ref.read(blockListProvider.future).then<void>((_) {}),
              if (isFriendsFeed)
                ref.read(friendUserIdsProvider.future).then<void>((_) {}),
            ]);
          } on Object {
            // 再取得失敗時もインジケータは閉じる
          }
        },
        child: CustomScrollView(
          controller: scrollController,
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: [
            SliverToBoxAdapter(
              child: Row(
                children: [
                  Expanded(
                    child: TimelineFeedModeTabBar(
                      currentMode: feedMode.value,
                      onModeChanged: (mode) {
                        if (mode == TimelineFeedMode.friends &&
                            feedMode.value != TimelineFeedMode.friends) {
                          ref
                              .read(firebaseAnalyticsServiceProvider)
                              .logEventUnawaited(
                                name: AnalyticsEvent.timelineFriendTab,
                              );
                        }
                        feedMode.value = mode;
                        recommendSeed.value = recommendSeed.value + 1;
                      },
                    ),
                  ),
                  IconButton(
                    onPressed: () => context.pushNamed(RouterPath.friendAdd),
                    icon: Icon(
                      Icons.person_add_outlined,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
              ),
            ),
            SliverToBoxAdapter(
              child: TimelineCategoryTabBar(
                categories: categoriesData,
                selectedIndex: selectedCategoryIndex.value,
                onCategorySelected: (index) {
                  selectedCategoryIndex.value = index;
                  recommendSeed.value = recommendSeed.value + 1;
                },
              ),
            ),
            ..._timelineFeedSlivers(
              context: context,
              ref: ref,
              state: state,
              blockList: blockList,
              selectedCategoryName: selectedCategoryName,
              recommendSeed: recommendSeed.value,
              recommendCache: recommendCache,
              refreshProviders: refreshProviders,
              isFriendsFeed: isFriendsFeed,
              friendIdsAsync: friendIdsAsync,
            ),
          ],
        ),
      ),
    );
  }

  /// 取得済みの投稿があればローディングで消さず、そのまま表示する。
  static List<Widget> _timelineFeedSlivers({
    required BuildContext context,
    required WidgetRef ref,
    required AsyncValue<TimelinePostsState> state,
    required List<String> blockList,
    required String selectedCategoryName,
    required int recommendSeed,
    required _RecommendCache recommendCache,
    required VoidCallback refreshProviders,
    required bool isFriendsFeed,
    required AsyncValue<List<String>>? friendIdsAsync,
  }) {
    if (isFriendsFeed) {
      final friendAsync = friendIdsAsync;
      if (friendAsync != null &&
          friendAsync.hasError &&
          friendAsync.value == null) {
        return [
          SliverFillRemaining(
            hasScrollBody: false,
            child: AppTabError.food(
              onRetry: () => ref.invalidate(friendUserIdsProvider),
            ),
          ),
        ];
      }
      final friendIds = friendAsync?.value;
      if (friendIds != null && friendIds.isEmpty) {
        return [
          SliverFillRemaining(
            hasScrollBody: false,
            child: AppFriendEmpty(
              onAddTap: () => context.pushNamed(RouterPath.friendAdd),
            ),
          ),
        ];
      }
      if (friendIds == null) {
        return [
          const SliverFillRemaining(
            hasScrollBody: false,
            child: AppTabLoading.food(),
          ),
        ];
      }
    }

    final data = state.value;
    if (data == null) {
      if (state.hasError) {
        return [
          SliverFillRemaining(
            hasScrollBody: false,
            child: AppTabError.food(
              onRetry: () => ref.invalidate(
                timelinePostsProvider(friendsOnly: isFriendsFeed),
              ),
            ),
          ),
        ];
      }
      return [
        const SliverFillRemaining(
          hasScrollBody: false,
          child: AppTabLoading.food(),
        ),
      ];
    }

    final visiblePosts = filterBlockedPosts(data.posts, blockList);
    final posts = filterPostsByCategory(visiblePosts, selectedCategoryName);
    void retryLoadMore() => unawaited(
      ref
          .read(timelinePostsProvider(friendsOnly: isFriendsFeed).notifier)
          .loadMore(),
    );
    if (posts.isEmpty) {
      if (data.hasMore && data.loadMoreFailed) {
        return [
          SliverFillRemaining(
            hasScrollBody: false,
            child: AppTabError.food(onRetry: retryLoadMore),
          ),
        ];
      }
      if (data.hasMore) {
        // 次のフレームで追加読み込みが始まるまでは、何も出さない
        final isRequesting = state.isLoading || data.isLoadingMore;
        return [
          SliverFillRemaining(
            hasScrollBody: false,
            child: isRequesting
                ? const AppTabLoading.food()
                : const SizedBox.shrink(),
          ),
        ];
      }
      return [
        const SliverToBoxAdapter(child: AppEmpty()),
      ];
    }
    final sorted = List<Posts>.from(posts)
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final recommended = _pickRecommendedPosts(
      posts: sorted,
      count: _recommendCount,
      seed: recommendSeed ^ selectedCategoryName.hashCode,
      cache: recommendCache,
    );
    final recommendedIds = recommended.map((post) => post.id).toSet();
    final remainingPosts = sorted
        .where((post) => !recommendedIds.contains(post.id))
        .toList();
    final feedPosts = remainingPosts.isNotEmpty ? remainingPosts : sorted;
    final categoryName = selectedCategoryName.isEmpty
        ? null
        : selectedCategoryName;

    return [
      SliverToBoxAdapter(
        child: TimelineRecommendSection(
          recommendedPosts: recommended,
          allPosts: sorted,
          refresh: refreshProviders,
          categoryName: categoryName,
          friendsFeed: isFriendsFeed,
        ),
      ),
      TimelineFeedSection(
        feedPosts: feedPosts,
        allPosts: sorted,
        refresh: refreshProviders,
        categoryName: categoryName,
        friendsFeed: isFriendsFeed,
      ),
      if (data.isLoadingMore)
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: CircularProgressIndicator.adaptive()),
          ),
        )
      else if (data.hasMore && data.loadMoreFailed)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Center(
              child: TextButton.icon(
                onPressed: retryLoadMore,
                icon: const Icon(Icons.sync),
                label: Text(Translations.of(context).error.reconnectButton),
              ),
            ),
          ),
        ),
    ];
  }

  /// ランダムに最大 [count] 件のおすすめ投稿を選ぶ。
  /// [seed] が同じ間は、新着やページ追加があっても同じ投稿を出し続ける。
  static List<Posts> _pickRecommendedPosts({
    required List<Posts> posts,
    required int count,
    required int seed,
    required _RecommendCache cache,
  }) {
    if (cache.seed == seed) {
      final byId = {for (final post in posts) post.id: post};
      final kept = cache.ids.map((id) => byId[id]).whereType<Posts>().toList();
      final allKept = kept.length == cache.ids.length;
      final canFillMore = kept.length < count && posts.length > kept.length;
      if (allKept && !canFillMore) {
        return kept;
      }
    }
    final picked = posts.length <= count
        ? List<Posts>.from(posts)
        : (List<Posts>.from(posts)..shuffle(Random(seed))).take(count).toList();
    cache
      ..seed = seed
      ..ids = picked.map((post) => post.id).toList();
    return picked;
  }
}

class _RecommendCache {
  int? seed;
  List<int> ids = const [];
}
