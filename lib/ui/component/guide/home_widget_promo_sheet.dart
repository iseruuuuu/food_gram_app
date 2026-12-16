import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:food_gram_app/core/analytics/analytics_event.dart';
import 'package:food_gram_app/core/analytics/firebase_analytics_service.dart';
import 'package:food_gram_app/core/guide/home_widget_promo_gate.dart';
import 'package:food_gram_app/core/home_widget/home_widget_install.dart';
import 'package:food_gram_app/core/model/posts.dart';
import 'package:food_gram_app/core/supabase/current_user_provider.dart';
import 'package:food_gram_app/core/theme/app_theme.dart';
import 'package:food_gram_app/core/utils/restaurant/restaurant_display_name.dart';
import 'package:food_gram_app/gen/assets.gen.dart';
import 'package:food_gram_app/gen/strings.g.dart';
import 'package:gap/gap.dart';
import 'package:intl/intl.dart';

enum HomeWidgetPromoSource {
  afterPost,
  settings,
}

/// ホームウィジェット追加の案内シート。
Future<void> showHomeWidgetPromoSheet({
  required BuildContext context,
  required WidgetRef ref,
  required HomeWidgetPromoSource source,
  Posts? post,
}) async {
  final analytics = ref.read(firebaseAnalyticsServiceProvider);
  analytics.logEventUnawaited(
    name: AnalyticsEvent.homeWidgetPromoShow,
    parameters: {
      AnalyticsParam.source: source.name,
    },
  );

  final pinSupported = await isAndroidHomeWidgetPinSupported();
  if (!context.mounted) {
    return;
  }

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (sheetContext) {
      return _HomeWidgetPromoSheet(
        post: post,
        source: source,
        pinSupported: pinSupported,
        onLater: () {
          analytics.logEventUnawaited(
            name: AnalyticsEvent.homeWidgetPromoLater,
            parameters: {AnalyticsParam.source: source.name},
          );
          Navigator.of(sheetContext).pop();
        },
        onPrimary: () async {
          if (pinSupported) {
            analytics.logEventUnawaited(
              name: AnalyticsEvent.homeWidgetPromoPin,
              parameters: {AnalyticsParam.source: source.name},
            );
            final pinned = await requestPinFoodGramHomeWidget();
            if (!pinned) {
              // 失敗時は閉じず、30日抑制もしない。
              return;
            }
            if (sheetContext.mounted) {
              Navigator.of(sheetContext).pop();
            }
            return;
          }
          analytics.logEventUnawaited(
            name: AnalyticsEvent.homeWidgetPromoHowTo,
            parameters: {AnalyticsParam.source: source.name},
          );
          if (sheetContext.mounted) {
            Navigator.of(sheetContext).pop();
          }
        },
      );
    },
  );

  // スワイプ閉じ含む。pin失敗で開いたままならここには来ない。
  if (source == HomeWidgetPromoSource.afterPost) {
    await markHomeWidgetPromoCycleClosed();
  }
}

class _HomeWidgetPromoSheet extends ConsumerWidget {
  const _HomeWidgetPromoSheet({
    required this.post,
    required this.source,
    required this.pinSupported,
    required this.onLater,
    required this.onPrimary,
  });

  final Posts? post;
  final HomeWidgetPromoSource source;
  final bool pinSupported;
  final VoidCallback onLater;
  final VoidCallback onPrimary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Translations.of(context);
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.85;
    final showMealPreview = post != null && !Platform.isAndroid;

    String? imageUrl;
    final storageKey = post?.firstFoodImage ?? '';
    if (showMealPreview && storageKey.isNotEmpty) {
      imageUrl = ref
          .read(supabaseProvider)
          .storage
          .from('food')
          .getPublicUrl(storageKey);
    }

    final restaurant = post == null ? '' : post!.localizedRestaurant(t);
    final localeTag = Localizations.localeOf(context).toLanguageTag();
    final dateLabel = post != null
        ? DateFormat.yMd(localeTag).format(post!.createdAt.toLocal())
        : '';

    final title = Platform.isAndroid
        ? t.homeWidgetPromo.androidTitle
        : t.homeWidgetPromo.title;
    final subtitle = Platform.isAndroid
        ? t.homeWidgetPromo.androidSubtitle
        : t.homeWidgetPromo.subtitle;

    final steps = Platform.isIOS
        ? [
            t.homeWidgetPromo.iosStep1,
            t.homeWidgetPromo.iosStep2,
            t.homeWidgetPromo.iosStep3,
          ]
        : [
            t.homeWidgetPromo.androidStep1,
            t.homeWidgetPromo.androidStep2,
            t.homeWidgetPromo.androidStep3,
          ];

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 12, 20, 16 + bottomInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: colorScheme.onSurface.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const Gap(16),
            const Icon(
              CupertinoIcons.square_grid_2x2,
              size: 36,
              color: AppTheme.primaryOrange,
            ),
            const Gap(12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.bold,
                color: colorScheme.onSurface,
              ),
            ),
            const Gap(8),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                height: 1.4,
                color: colorScheme.onSurface.withValues(alpha: 0.7),
              ),
            ),
            if (showMealPreview) ...[
              const Gap(16),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: isDark
                      ? colorScheme.surfaceContainerHighest
                      : const Color(0xFFF7F7F7),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: SizedBox(
                        width: 64,
                        height: 64,
                        child: imageUrl == null || imageUrl.isEmpty
                            ? ColoredBox(
                                color: isDark
                                    ? Colors.grey.shade800
                                    : Colors.grey.shade200,
                              )
                            : CachedNetworkImage(
                                imageUrl: imageUrl,
                                fit: BoxFit.cover,
                                errorWidget: (context, url, error) {
                                  return Image.asset(
                                    isDark
                                        ? Assets.image.emptyDark.path
                                        : Assets.image.empty.path,
                                    fit: BoxFit.cover,
                                  );
                                },
                              ),
                      ),
                    ),
                    const Gap(12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            t.homeWidgetPromo.previewLabel,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.primaryOrange,
                            ),
                          ),
                          const Gap(4),
                          Text(
                            restaurant.isEmpty
                                ? post!.localizedDisplayTitle(t)
                                : restaurant,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: colorScheme.onSurface,
                            ),
                          ),
                          if (dateLabel.isNotEmpty) ...[
                            const Gap(4),
                            Text(
                              dateLabel,
                              style: TextStyle(
                                fontSize: 12,
                                color: colorScheme.onSurface
                                    .withValues(alpha: 0.55),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const Gap(16),
            Text(
              t.homeWidgetPromo.howToTitle,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: colorScheme.onSurface,
              ),
            ),
            const Gap(8),
            for (var i = 0; i < steps.length; i++) ...[
              if (i > 0) const Gap(6),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 22,
                    height: 22,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: AppTheme.primaryOrange.withValues(alpha: 0.15),
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      '${i + 1}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.primaryOrange,
                      ),
                    ),
                  ),
                  const Gap(10),
                  Expanded(
                    child: Text(
                      steps[i],
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.35,
                        color: colorScheme.onSurface.withValues(alpha: 0.8),
                      ),
                    ),
                  ),
                ],
              ),
            ],
            const Gap(20),
            FilledButton(
              onPressed: onPrimary,
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.primaryOrange,
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(48),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: Text(
                pinSupported
                    ? t.homeWidgetPromo.addToHome
                    : t.homeWidgetPromo.gotIt,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            if (source == HomeWidgetPromoSource.afterPost) ...[
              const Gap(4),
              TextButton(
                onPressed: onLater,
                child: Text(
                  t.homeWidgetPromo.later,
                  style: TextStyle(
                    fontSize: 14,
                    color: colorScheme.onSurface.withValues(alpha: 0.55),
                  ),
                ),
              ),
            ] else ...[
              const Gap(8),
            ],
          ],
        ),
      ),
    );
  }
}
