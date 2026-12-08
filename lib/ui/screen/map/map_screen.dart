import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:food_gram_app/core/admob/admob_gate.dart';
import 'package:food_gram_app/core/admob/services/admob_interstitial.dart';
import 'package:food_gram_app/core/analytics/analytics_event.dart';
import 'package:food_gram_app/core/analytics/firebase_analytics_service.dart';
import 'package:food_gram_app/core/config/constants/map_overlay_constants.dart';
import 'package:food_gram_app/core/model/restaurant_group.dart';
import 'package:food_gram_app/core/purchase/paywall_launch_guard.dart';
import 'package:food_gram_app/core/supabase/post/providers/map_category_filter_provider.dart';
import 'package:food_gram_app/core/supabase/post/repository/map_post_repository.dart';
import 'package:food_gram_app/core/supabase/user/providers/is_subscribe_provider.dart';
import 'package:food_gram_app/core/theme/app_theme.dart';
import 'package:food_gram_app/core/utils/location/locale_default_location.dart';
import 'package:food_gram_app/core/utils/provider/loading.dart';
import 'package:food_gram_app/core/utils/provider/location.dart';
import 'package:food_gram_app/gen/assets.gen.dart';
import 'package:food_gram_app/gen/strings.g.dart';
import 'package:food_gram_app/ui/component/app_text_field.dart';
import 'package:food_gram_app/ui/component/common/app_tab_error.dart';
import 'package:food_gram_app/ui/component/dialog/app_paywall_success_dialog.dart';
import 'package:food_gram_app/ui/component/loading/app_overlay_loading.dart';
import 'package:food_gram_app/ui/component/modal_sheet/map_restaurant_detail_sheet.dart';
import 'package:food_gram_app/ui/component/modal_sheet/map_restaurant_overview_modal_sheet.dart';
import 'package:food_gram_app/ui/screen/map/components/map_category_chip_bar.dart';
import 'package:food_gram_app/ui/screen/map/map_view_model.dart';
import 'package:gap/gap.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

const mapPinTapAdInterval = 5;

class MapScreen extends HookConsumerWidget {
  const MapScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(mapViewModelProvider);
    final controller = ref.watch(mapViewModelProvider.notifier);
    final location = ref.watch(locationProvider);
    final mapService = ref.watch(mapRepositoryProvider);
    final isEarthStyle = useState(false);
    final isSubscribeAsync = ref.watch(isSubscribeProvider);
    final paywallGuard = useMemoized(PaywallLaunchGuard.new);
    final pinTapCount = useRef(0);
    final isHandlingPinTap = useRef(false);
    final didApplyGpsCamera = useRef(false);
    final adInterstitial = ref.watch(admobInterstitialProvider);
    final isSubscribed = isSubscribeAsync.value ?? false;
    final loading = ref.watch(loadingProvider);
    final fallbackLocation = useMemoized(defaultLocationFromDeviceLocale);
    final loc = location.value;
    final isLocationEnabled =
        loc != null && (loc.latitude != 0 || loc.longitude != 0);
    final postsFailed = mapService.hasError && mapService.value == null;
    final dataReady = mapService.hasValue;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fabBg = isDark ? Colors.black : Colors.white;
    const fabFg = AppTheme.primaryOrange;
    final fabBorder = AppTheme.fabBorderColor(context);
    final t = Translations.of(context);
    final isMapRotated = useState(false);
    void syncCompassVisibility(double? bearing) {
      final rotated = _isMapRotated(bearing);
      if (isMapRotated.value != rotated) {
        isMapRotated.value = rotated;
      }
    }

    ref.listen<MapModalSelection?>(mapModalSelectionProvider, (_, next) {
      if (next == null || next.placeSearchRestaurant == null) {
        unawaited(controller.clearSearchResultPin());
      }
    });
    ref.listen(locationProvider, (_, next) {
      final gps = next.value;
      if (didApplyGpsCamera.value || gps == null) {
        return;
      }
      if (gps.latitude == 0 && gps.longitude == 0) {
        return;
      }
      if (ref.read(mapViewModelProvider).mapController == null) {
        return;
      }
      didApplyGpsCamera.value = true;
      unawaited(controller.applyInitialCameraZoom(gps));
    });
    ref.listen(isSubscribeProvider, (previous, next) {
      if ((next.value ?? false) || !isEarthStyle.value) {
        return;
      }
      isEarthStyle.value = false;
      controller.handleStyleChange();
    });
    ref.listen(mapRepositoryProvider, (_, next) {
      // エラー表示に切り替わると MapLibreMap が外れ、コントローラーは破棄される
      if (next.hasError && next.value == null) {
        controller.detachMapController();
      }
    });
    ref.listen(filteredMapPostsProvider, (previous, next) {
      if (!next.hasValue || previous?.value == next.value) {
        return;
      }
      unawaited(controller.setPin());
    });
    return Scaffold(
      body: Stack(
        children: [
          if (postsFailed)
            AppTabError.map(
              onRetry: () {
                ref
                  ..invalidate(locationProvider)
                  ..invalidate(mapRepositoryProvider);
              },
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final fabBottom = constraints.maxHeight *
                        MapRestaurantOverviewModalSheet.openSheetSize(
                          context,
                        ) +
                    12;
                return Stack(
                  alignment: Alignment.bottomCenter,
                  children: [
                    MapLibreMap(
                      onMapCreated: (mapLibre) async {
                        await controller.setMapController(
                          mapLibre,
                          onPinTap: (posts) async {
                            primaryFocus?.unfocus();
                            if (posts.isEmpty || isHandlingPinTap.value) {
                              return;
                            }
                            isHandlingPinTap.value = true;
                            try {
                              await ref
                                  .read(firebaseAnalyticsServiceProvider)
                                  .logMapPinTap(source: 'map');
                              final first = posts.first;
                              void openStoreSheet() {
                                ref
                                    .read(mapModalSelectionProvider.notifier)
                                    .state = MapModalSelection(
                                  name: first.restaurant,
                                  lat: first.lat,
                                  lng: first.lng,
                                );
                              }

                              if (!canRequestAds(
                                ref.read(isSubscribeProvider),
                              )) {
                                openStoreSheet();
                                return;
                              }
                              adInterstitial.createAd();
                              pinTapCount.value++;
                              if (pinTapCount.value >= mapPinTapAdInterval) {
                                pinTapCount.value = 0;
                                await adInterstitial.showAd(
                                  onAdClosed: openStoreSheet,
                                );
                              } else {
                                openStoreSheet();
                              }
                            } finally {
                              isHandlingPinTap.value = false;
                            }
                          },
                          iconSize: _calculateIconSize(context),
                          initialCenter:
                              isLocationEnabled ? loc : fallbackLocation,
                        );
                        final gps = ref.read(locationProvider).value;
                        if (gps != null &&
                            (gps.latitude != 0 || gps.longitude != 0)) {
                          didApplyGpsCamera.value = true;
                          await controller.applyInitialCameraZoom(gps);
                        }
                      },
                      onStyleLoadedCallback: controller.onStyleLoaded,
                      onMapClick: (_, latLng) {
                        primaryFocus?.unfocus();
                        controller.handleMapClick(latLng);
                      },
                      onCameraIdle: () {
                        controller.scheduleUpdateAfterCameraIdle();
                        syncCompassVisibility(
                          ref
                              .read(mapViewModelProvider)
                              .mapController
                              ?.cameraPosition
                              ?.bearing,
                        );
                      },
                      onCameraMove: (position) {
                        controller.onCameraMove(position);
                        syncCompassVisibility(position.bearing);
                      },
                      annotationOrder: const [AnnotationType.symbol],
                      key: const ValueKey('mapWidget'),
                      myLocationEnabled: isLocationEnabled,
                      initialCameraPosition: CameraPosition(
                        target: isLocationEnabled ? loc : fallbackLocation,
                        zoom: isLocationEnabled
                            ? MapOverlayConstants.initial
                            : MapOverlayConstants.localeFallback,
                      ),
                      trackCameraPosition: true,
                      tiltGesturesEnabled: false,
                      styleString:
                          _localizedStyleAsset(context, isEarthStyle.value),
                    ),
                    Positioned(
                      right: 10,
                      bottom: fabBottom,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _MapSideFab(
                            heroTag: 'style_toggle',
                            fabBg: fabBg,
                            fabFg: fabFg,
                            fabBorder: fabBorder,
                            showLockBadge: !isSubscribed,
                            icon: isEarthStyle.value
                                ? CupertinoIcons.globe
                                : CupertinoIcons.map,
                            onPressed: () async {
                              if (!isSubscribed) {
                                ref
                                    .read(firebaseAnalyticsServiceProvider)
                                    .logPremiumFeatureTap(
                                      AnalyticsEvent.premiumSatelliteMapTap,
                                    );
                                final purchased = await paywallGuard.present(
                                  context: context,
                                  ref: ref,
                                  source: 'map_earth_style',
                                );
                                if (purchased) {
                                  isEarthStyle.value = true;
                                  controller.handleStyleChange();
                                  if (context.mounted) {
                                    await showPaywallSuccessDialog(
                                      context: context,
                                    );
                                  }
                                }
                                return;
                              }
                              isEarthStyle.value = !isEarthStyle.value;
                              controller.handleStyleChange();
                            },
                          ),
                          if (isLocationEnabled) ...[
                            const Gap(8),
                            _MapSideFab(
                              heroTag: 'map_current_location',
                              fabBg: fabBg,
                              fabFg: fabFg,
                              fabBorder: fabBorder,
                              icon: CupertinoIcons.location,
                              onPressed: controller.moveToCurrentLocation,
                            ),
                          ],
                          if (isSubscribed)
                            _MapSideFabReveal(
                              visible: isMapRotated.value,
                              child: _MapSideFab(
                                heroTag: 'compass',
                                fabBg: fabBg,
                                fabFg: fabFg,
                                fabBorder: fabBorder,
                                icon: CupertinoIcons.compass,
                                iconSize: 24,
                                onPressed: () {
                                  isMapRotated.value = false;
                                  unawaited(controller.resetBearing());
                                },
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (!dataReady)
                      const Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: IgnorePointer(
                          child: SafeArea(
                            child: LinearProgressIndicator(
                              minHeight: 2,
                              color: AppTheme.primaryOrange,
                              backgroundColor: Colors.transparent,
                            ),
                          ),
                        ),
                      ),
                    const MapRestaurantDetailSheet(),
                    Positioned(
                      top: _calculateTopPosition(context),
                      left: 0,
                      right: 0,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: AppMapPlaceSearchTextField(
                              mapController: controller,
                            ),
                          ),
                          const Gap(8),
                          MapCategoryChipBar(
                            onCategoryChanged:
                                controller.refreshPinsForCategoryFilter,
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          AppProcessLoading(
            loading: state.isLoading,
            status:
                state.hasError ? t.map.loadingError : t.map.loadingRestaurant,
          ),
          AppProcessLoading(
            loading: loading,
            status: 'Loading...',
          ),
        ],
      ),
    );
  }
}

/// 北（0°）からこの角度以上傾いたらコンパス FAB を出す
const _compassVisibleBearingThreshold = 2.0;

bool _isMapRotated(double? bearing) {
  if (bearing == null) {
    return false;
  }
  var normalized = bearing % 360;
  if (normalized < 0) {
    normalized += 360;
  }
  final fromNorth = math.min(normalized, 360 - normalized);
  return fromNorth > _compassVisibleBearingThreshold;
}

class _MapSideFabReveal extends StatelessWidget {
  const _MapSideFabReveal({
    required this.visible,
    required this.child,
  });

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerRight,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        child: AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topRight,
          child: visible
              ? Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: child,
                )
              : const SizedBox.shrink(),
        ),
      ),
    );
  }
}

class _MapSideFab extends StatelessWidget {
  const _MapSideFab({
    required this.heroTag,
    required this.fabBg,
    required this.fabFg,
    required this.fabBorder,
    required this.icon,
    required this.onPressed,
    this.iconSize = 22,
    this.showLockBadge = false,
  });

  static const double _size = 54 / 1.2;

  final String heroTag;
  final Color fabBg;
  final Color fabFg;
  final Color fabBorder;
  final IconData icon;
  final double iconSize;
  final VoidCallback onPressed;
  final bool showLockBadge;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: _size,
      height: _size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: Theme(
              data: Theme.of(context).copyWith(
                highlightColor: fabBg,
                floatingActionButtonTheme: const FloatingActionButtonThemeData(
                  sizeConstraints: BoxConstraints.tightFor(
                    width: _size,
                    height: _size,
                  ),
                ),
              ),
              child: FloatingActionButton(
                heroTag: heroTag,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                  side: BorderSide(color: fabBorder),
                  borderRadius: const BorderRadius.all(Radius.circular(10)),
                ),
                foregroundColor: fabBg,
                backgroundColor: fabBg,
                focusColor: fabBg,
                splashColor: fabBg,
                hoverColor: fabBg,
                elevation: 10,
                onPressed: onPressed,
                child: Icon(icon, color: fabFg, size: iconSize),
              ),
            ),
          ),
          if (showLockBadge)
            Positioned(
              right: -3,
              top: -3,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.all(2.5),
                  decoration: const BoxDecoration(
                    color: AppTheme.primaryOrange,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.lock_rounded,
                    size: 10,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

double _calculateIconSize(BuildContext context) {
  final screenWidth = MediaQuery.of(context).size.width;
  if (screenWidth <= 375) {
    return 0.6;
  } else if (screenWidth < 720) {
    return 0.6;
  } else {
    return 0.8;
  }
}

double _calculateTopPosition(BuildContext context) {
  final screenWidth = MediaQuery.of(context).size.width;
  if (screenWidth <= 375) {
    return 30;
  } else if (screenWidth < 720) {
    return 55;
  } else {
    return 35;
  }
}

String _localizedStyleAsset(BuildContext context, bool isEarthStyle) {
  final lang = Localizations.localeOf(context).languageCode;

  if (isEarthStyle) {
    switch (lang) {
      case 'ja':
        return Assets.map.earthJa;
      default:
        return Assets.map.earthEn;
    }
  } else {
    switch (lang) {
      case 'ja':
        return Assets.map.localJa;
      default:
        return Assets.map.localEn;
    }
  }
}
