import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:food_gram_app/core/admob/tracking/ad_tracking_permission.dart';
import 'package:food_gram_app/core/analytics/analytics_event.dart';
import 'package:food_gram_app/core/analytics/firebase_analytics_service.dart';
import 'package:food_gram_app/core/guide/first_post_guide_gate.dart';
import 'package:food_gram_app/core/guide/home_widget_promo_gate.dart';
import 'package:food_gram_app/core/local/force_update_checker.dart';
import 'package:food_gram_app/core/model/posts.dart';
import 'package:food_gram_app/core/notification/notification_initializer.dart';
import 'package:food_gram_app/core/purchase/services/revenue_cat_service.dart';
import 'package:food_gram_app/core/summary/summary_launch_gate.dart';
import 'package:food_gram_app/core/supabase/current_user_provider.dart';
import 'package:food_gram_app/core/supabase/post/providers/block_list_provider.dart';
import 'package:food_gram_app/core/supabase/post/providers/post_stream_provider.dart';
import 'package:food_gram_app/core/supabase/post/providers/timeline_posts_provider.dart';
import 'package:food_gram_app/core/supabase/post/repository/map_post_repository.dart';
import 'package:food_gram_app/core/supabase/user/providers/post_count_rank_provider.dart';
import 'package:food_gram_app/core/supabase/user/services/user_service.dart';
import 'package:food_gram_app/core/theme/app_theme.dart';
import 'package:food_gram_app/core/theme/style/tab_style.dart';
import 'package:food_gram_app/core/utils/helpers/dialog_helper.dart';
import 'package:food_gram_app/core/utils/helpers/haptic_feedback_helper.dart';
import 'package:food_gram_app/core/utils/user_level.dart';
import 'package:food_gram_app/gen/strings.g.dart';
import 'package:food_gram_app/router/router.dart';
import 'package:food_gram_app/ui/component/common/keep_alive_page_view.dart';
import 'package:food_gram_app/ui/component/dialog/app_level_up_dialog.dart';
import 'package:food_gram_app/ui/component/guide/first_post_guide_overlay.dart';
import 'package:food_gram_app/ui/component/guide/first_post_success_dialog.dart';
import 'package:food_gram_app/ui/component/guide/home_widget_promo_sheet.dart';
import 'package:food_gram_app/ui/screen/tab/tab_state.dart';
import 'package:food_gram_app/ui/screen/tab/tab_view_model.dart';
import 'package:gap/gap.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

class TabScreen extends HookConsumerWidget {
  const TabScreen({super.key});

  static const double _barHeight = 64;
  static const double _postButtonSize = 64;

  /// バー上端からはみ出す量（小さいほどボタンが下に寄る）
  static const double _postButtonOverlap = 12;
  static const double _horizontalMargin = 16;
  static const double _bottomMargin = 8;

  /// フローティングボトムナビが占める高さ（シート等をその上に載せる用）
  ///
  /// [MediaQuery.removePadding] 配下でもセーフエリアを拾えるよう
  /// `viewPadding` を使う。inset の扱いをレイアウトと揃える。
  static double bottomNavOccupiedHeight(BuildContext context) {
    return _barHeight +
        _postButtonOverlap +
        _bottomMargin +
        _bottomSafeInset(context);
  }

  /// ボトムナビに加算するセーフエリア。
  /// 3ボタンナビやホームインジケータにタブが隠れないようにする。
  static double _bottomSafeInset(BuildContext context) {
    return MediaQuery.viewPaddingOf(context).bottom;
  }

  /// 画面高さに対するボトムナビの占有比率
  static double bottomNavHeightFraction(BuildContext context) {
    final screenHeight = MediaQuery.sizeOf(context).height;
    if (screenHeight <= 0) {
      return 0;
    }
    return bottomNavOccupiedHeight(context) / screenHeight;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(tabViewModelProvider());
    final controller = ref.watch(tabViewModelProvider().notifier);
    final t = Translations.of(context);
    final postButtonKey = useMemoized(GlobalKey.new);
    final showFirstPostGuide = useState(false);

    useEffect(
      () {
        var cancelled = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          unawaited(
            Future<void>.delayed(const Duration(milliseconds: 800), () async {
              if (cancelled || !context.mounted) {
                return;
              }
              unawaited(AdTrackingPermission().requestTracking());
              ref.read(revenueCatServiceProvider.future).ignore();
              try {
                await ref
                    .read(forceUpdateCheckerProvider.notifier)
                    .checkForceUpdate(
                      openDialog: () {
                        DialogHelper().forceUpdateDialog(context);
                      },
                    );
              } finally {
                try {
                  await initializeNotifications();
                } on Exception catch (_) {
                  // 起動は続行し、通知初期化失敗は握りつぶす
                }
              }
            }),
          );
        });
        return () {
          cancelled = true;
        };
      },
      const [],
    );
    useEffect(
      () {
        var cancelled = false;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (cancelled || !context.mounted) {
            return;
          }
          try {
            final now = DateTime.now();
            final posts = await ref.read(myPostStreamProvider.future);
            if (cancelled || !context.mounted) {
              return;
            }
            final launchType = await resolveSummaryLaunch(
              now: now,
              posts: posts,
            );
            if (launchType != null) {
              if (cancelled || !context.mounted) {
                return;
              }
              await context.pushNamed(_routeNameForSummary(launchType));
              // 表示（プッシュ→ポップ）に成功したときだけ「表示済み」を記録する。
              // pushNamed が失敗した場合は例外で下の catch に飛ぶため、
              // 未表示のまま既読扱いになることを防げる。
              await markSummaryLaunchShown(type: launchType, now: now);
            }

            // まとめ表示のあとに、初回投稿ガイドを判定する
            if (cancelled || !context.mounted) {
              return;
            }
            final shouldShow = await shouldShowFirstPostGuide(
              postCount: posts.length,
            );
            if (cancelled || !context.mounted || !shouldShow) {
              return;
            }
            showFirstPostGuide.value = true;
            ref
                .read(firebaseAnalyticsServiceProvider)
                .logEventUnawaited(
                  name: AnalyticsEvent.firstPostGuideShow,
                );
          } on Object {
            // 起動時のまとめ・ガイド表示失敗は無視
          }
        });
        return () {
          cancelled = true;
        };
      },
      const [],
    );

    Future<void> dismissFirstPostGuide({required bool tappedPost}) async {
      showFirstPostGuide.value = false;
      try {
        await markFirstPostGuideShown();
      } on Object {
        // 既読保存失敗でも analytics / 投稿導線は続行する
      }
      final analytics = ref.read(firebaseAnalyticsServiceProvider);
      analytics.logEventUnawaited(
        name: tappedPost
            ? AnalyticsEvent.firstPostGuideTap
            : AnalyticsEvent.firstPostGuideDismiss,
      );
    }

    Future<void> onPostPressed() async {
      HapticFeedbackHelper.medium();
      final selectedIndex = state.selectedIndex;
      if (selectedIndex == TabIndex.myMap) {
        ref
            .read(firebaseAnalyticsServiceProvider)
            .logEventUnawaited(
              name: AnalyticsEvent.recordPostOpen,
            );
      }

      // loading 中の 0 誤判定を避けるため、確定済み件数だけ使う。
      // future を await すると Realtime 未接続時に遷移が永久にブロックされる。
      final previousPostCount = ref
          .read(myPostStreamProvider)
          .asData
          ?.value
          .length;
      final isFirstPost = previousPostCount == 0;
      if (!context.mounted) {
        return;
      }
      final result = await context.pushNamed(RouterPath.timeLinePost);
      if (result == null || !context.mounted) {
        return;
      }

      switch (selectedIndex) {
        case TabIndex.map:
          ref.invalidate(mapPostRepositoryProvider);
          ref.invalidate(mapRepositoryProvider);
          ref.invalidate(myPostStreamProvider);
        case TabIndex.home:
          ref
            ..invalidate(timelinePostsProvider)
            ..invalidate(blockListProvider)
            ..invalidate(myPostStreamProvider);
        case TabIndex.myMap:
          ref.invalidate(myMapRepositoryProvider);
          ref.invalidate(mapRepositoryProvider);
          ref.invalidate(myPostStreamProvider);
          final uid = ref.read(currentUserProvider);
          if (uid != null) {
            ref.read(userServiceProvider.notifier).invalidateUserCache(uid);
          }
        case TabIndex.myPage:
          ref.invalidate(myPostStreamProvider);
          final uid = ref.read(currentUserProvider);
          if (uid != null) {
            ref.invalidate(postCountRankProvider(uid));
          }
          // 初回投稿完了ガイドがある場合はレベルアップ演出と重ねない
          if (!isFirstPost && previousPostCount != null) {
            try {
              final refreshedPosts = await ref.read(
                myPostStreamProvider.future,
              );
              final newPostCount = refreshedPosts.length;
              if (UserLevel.levelFromPostCount(newPostCount) >
                      UserLevel.levelFromPostCount(previousPostCount) &&
                  context.mounted) {
                await showLevelUpDialog(
                  context: context,
                  level: UserLevel.levelFromPostCount(newPostCount),
                );
              }
            } on Object {
              // 再取得失敗時はレベルアップ判定をスキップ
            }
          }
      }

      // ウィジェット訴求用の投稿カウント（初回も含む。2投稿目で出すため）
      final shouldShowWidgetPromo =
          await registerPostAndShouldShowHomeWidgetPromo();

      // 初回投稿完了ガイド（ストリーク等のあとに Tab へ戻ってから表示）
      if (isFirstPost && context.mounted) {
        final shouldShow = await shouldShowFirstPostSuccessGuide(
          previousPostCount: 0,
        );
        FirstPostSuccessAction? action;
        if (shouldShow && context.mounted) {
          // 最新投稿を取得してプレビューに使う
          ref.invalidate(myPostStreamProvider);
          Posts? latestPost;
          try {
            final posts = await ref.read(myPostStreamProvider.future);
            latestPost = posts.isEmpty ? null : posts.last;
          } on Object {
            // プレビューなしでもガイドは出す
          }
          if (context.mounted) {
            ref
                .read(firebaseAnalyticsServiceProvider)
                .logEventUnawaited(
                  name: AnalyticsEvent.firstPostSuccessGuideShow,
                );
            action = await showFirstPostSuccessGuide(
              context: context,
              post: latestPost,
            );
            if (context.mounted) {
              await requestUserNotificationPermission();
            }
            try {
              await markFirstPostSuccessGuideShown();
            } on Object {
              // 既読保存失敗でも地図/アルバム導線は続行する
            }
          }
        }
        if (!context.mounted || action == null) {
          return;
        }
        final analytics = ref.read(firebaseAnalyticsServiceProvider);
        switch (action) {
          case FirstPostSuccessAction.viewMap:
            analytics.logEventUnawaited(
              name: AnalyticsEvent.firstPostSuccessGuideMap,
            );
            await controller.onTap(TabIndex.map);
          case FirstPostSuccessAction.viewAlbum:
            analytics.logEventUnawaited(
              name: AnalyticsEvent.firstPostSuccessGuideAlbum,
            );
            await controller.onTap(TabIndex.myPage);
          case FirstPostSuccessAction.later:
            analytics.logEventUnawaited(
              name: AnalyticsEvent.firstPostSuccessGuideLater,
            );
        }
        return;
      }

      // 2投稿目（および30日明け後の2投稿目）でホームウィジェット訴求
      if (shouldShowWidgetPromo && context.mounted) {
        ref.invalidate(myPostStreamProvider);
        Posts? latestPost;
        try {
          final posts = await ref
              .read(myPostStreamProvider.future)
              .timeout(const Duration(seconds: 2));
          // created_at 降順のため最新は先頭。
          latestPost = posts.isEmpty ? null : posts.first;
        } on Object {
          // 接続失敗時もプレビューなしで案内は出す
        }
        if (!context.mounted) {
          return;
        }
        await showHomeWidgetPromoSheet(
          context: context,
          ref: ref,
          source: HomeWidgetPromoSource.afterPost,
          post: latestPost,
        );
      }
    }

    return Stack(
      children: [
        MediaQuery.removePadding(
          context: context,
          removeBottom: Platform.isIOS,
          child: Scaffold(
            extendBody: true,
            // 未表示タブは遅延構築。切替は短いスライド＋フェードにする
            body: Platform.isIOS
                ? KeepAlivePageView(
                    index: state.selectedIndex,
                    children: controller.pageList,
                  )
                : SafeArea(
                    child: KeepAlivePageView(
                      index: state.selectedIndex,
                      children: controller.pageList,
                    ),
                  ),
            bottomNavigationBar: Padding(
              padding: EdgeInsets.fromLTRB(
                _horizontalMargin,
                0,
                _horizontalMargin,
                _bottomMargin + _bottomSafeInset(context),
              ),
              child: SizedBox(
                height: _barHeight + _postButtonOverlap,
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.bottomCenter,
                  children: [
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: _TabGlassBar(
                        child: Row(
                          children: [
                            Expanded(
                              child: _TabItem(
                                selected: state.selectedIndex == TabIndex.map,
                                icon: state.selectedIndex == TabIndex.map
                                    ? CupertinoIcons.map_fill
                                    : CupertinoIcons.map,
                                label: t.tab.map,
                                onTap: () => controller.onTap(TabIndex.map),
                              ),
                            ),
                            Expanded(
                              child: _TabItem(
                                selected: state.selectedIndex == TabIndex.home,
                                icon: state.selectedIndex == TabIndex.home
                                    ? Icons.fastfood
                                    : Icons.fastfood_outlined,
                                label: t.tab.home,
                                onTap: () => controller.onTap(TabIndex.home),
                              ),
                            ),
                            const SizedBox(width: _postButtonSize),
                            Expanded(
                              child: _TabItem(
                                selected: state.selectedIndex == TabIndex.myMap,
                                icon: state.selectedIndex == TabIndex.myMap
                                    ? CupertinoIcons.map_pin_ellipse
                                    : CupertinoIcons.map_pin,
                                iconSize: 28,
                                label: t.tab.myMap,
                                onTap: () => controller.onTap(TabIndex.myMap),
                              ),
                            ),
                            Expanded(
                              child: _TabItem(
                                selected:
                                    state.selectedIndex == TabIndex.myPage,
                                icon: state.selectedIndex == TabIndex.myPage
                                    ? CupertinoIcons.person_circle_fill
                                    : CupertinoIcons.person_circle,
                                iconSize: 28,
                                label: t.tab.myPage,
                                onTap: () => controller.onTap(TabIndex.myPage),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      bottom:
                          (_barHeight - _postButtonSize) / 2 +
                          _postButtonOverlap,
                      child: Semantics(
                        button: true,
                        label: t.post.title,
                        child: Material(
                          key: postButtonKey,
                          color: Colors.transparent,
                          child: InkWell(
                            onTap: showFirstPostGuide.value
                                ? null
                                : onPostPressed,
                            customBorder: const CircleBorder(),
                            child: Ink(
                              width: _postButtonSize,
                              height: _postButtonSize,
                              decoration: const BoxDecoration(
                                color: AppTheme.primaryOrange,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.add,
                                size: 32,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (showFirstPostGuide.value)
          FirstPostGuideOverlay(
            buttonKey: postButtonKey,
            onTapPost: () async {
              await dismissFirstPostGuide(tappedPost: true);
              if (context.mounted) {
                await onPostPressed();
              }
            },
            onDismiss: () async {
              await dismissFirstPostGuide(tappedPost: false);
            },
          ),
      ],
    );
  }
}

class _TabItem extends StatelessWidget {
  const _TabItem({
    required this.selected,
    required this.icon,
    required this.label,
    required this.onTap,
    this.iconSize = 24,
  });

  final bool selected;
  final IconData icon;
  final double iconSize;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = TabStyle.tabColor(context, selected: selected);
    return InkWell(
      onTap: onTap,
      splashColor: Colors.transparent,
      highlightColor: Colors.transparent,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: iconSize, color: color),
          const Gap(4),
          Text(
            label,
            style: TabStyle.tab(context, value: selected),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

/// タブのすりガラス。
///
/// 通常は地図を直接ぼかす。システムのハイコントラストでは、その経路を
/// 外してパッケージの透明度低減フォールバックに入る。フォールバックは
/// 下地の不透明度を上げるので、地図がバー越しに残りすぎない。
class _TabGlassBar extends StatelessWidget {
  const _TabGlassBar({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reduceTransparency = MediaQuery.highContrastOf(context);
    final glass = GlassContainer(
      height: TabScreen._barHeight,
      useOwnLayer: true,
      quality: GlassQuality.premium,
      platformViewBackdrop: !reduceTransparency,
      clipBehavior: Clip.antiAlias,
      shape: const LiquidRoundedSuperellipse(
        borderRadius: TabScreen._barHeight / 2,
      ),
      settings: _tabBarGlassSettings(context),
      child: child,
    );
    if (!reduceTransparency) {
      return glass;
    }
    // フォールバックは角丸のクリップを地図へ渡さない。ここで丸く切る。
    return ClipRRect(
      borderRadius: const BorderRadius.all(
        Radius.circular(TabScreen._barHeight / 2),
      ),
      child: glass,
    );
  }
}

/// 全タブ同じ薄さ。ダークモードだけ背面を沈め、明るい写真の上の白文字を守る。
LiquidGlassSettings _tabBarGlassSettings(BuildContext context) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  final base = isDark
      ? LiquidGlassSettings.ios27Dark
      : LiquidGlassSettings.ios27Light;
  return base.copyWith(
    bodyMode: GlassBodyMode.clear,
    glassColor: isDark ? const Color(0x38FFFFFF) : const Color(0x2EFFFFFF),
    blur: 16,
    backerColor: isDark ? const Color(0xBF000000) : null,
    shadowElevation: 0,
    shadow: const [
      BoxShadow(
        color: Color(0x14000000),
        blurRadius: 12,
        offset: Offset(0, 4),
      ),
    ],
  );
}

String _routeNameForSummary(SummaryLaunchType type) {
  return switch (type) {
    SummaryLaunchType.monthly => RouterPath.monthlySummary,
    SummaryLaunchType.weekly => RouterPath.weeklySummary,
  };
}
