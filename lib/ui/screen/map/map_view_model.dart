import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:food_gram_app/core/config/constants/map_overlay_constants.dart';
import 'package:food_gram_app/core/model/posts.dart';
import 'package:food_gram_app/core/model/result.dart';
import 'package:food_gram_app/core/supabase/current_user_provider.dart';
import 'package:food_gram_app/core/supabase/post/providers/map_category_filter_provider.dart';
import 'package:food_gram_app/core/supabase/post/repository/map_post_repository.dart';
import 'package:food_gram_app/core/utils/geo_distance.dart';
import 'package:food_gram_app/core/utils/provider/location.dart';
import 'package:food_gram_app/ui/screen/map/components/map_heatmap_layer.dart';
import 'package:food_gram_app/ui/screen/map/components/map_pin_data.dart';
import 'package:food_gram_app/ui/screen/map/components/map_pin_image_loader.dart';
import 'package:food_gram_app/ui/screen/map/components/map_pin_style.dart';
import 'package:food_gram_app/ui/screen/map/components/map_runtime_layer.dart';
import 'package:food_gram_app/ui/screen/map/map_state.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:screenshot/screenshot.dart';

part 'map_view_model.g.dart';

/// マップ投稿ピンの表示方針:
/// - 全地点を1つの GeoJSON にまとめる
/// - ズーム < 8 → 点（他人は赤、自分の投稿はオレンジ）
/// - ズーム >= 8 → カテゴリピン（自分の投稿はオレンジ）
/// - GeoJSON が使えない端末だけ Annotation に落とす
@riverpod
class MapViewModel extends _$MapViewModel {
  @override
  MapState build() {
    _pinLoader.preload();
    return const MapState();
  }

  final screenshotController = ScreenshotController();
  MapPinImageLoader? _pinLoaderHolder;
  MapPinImageLoader get _pinLoader {
    _pinLoaderHolder ??= MapPinImageLoader(screenshotController);
    return _pinLoaderHolder!;
  }

  List<Posts>? _cachedPosts;
  Map<String, String>? _cachedImageKeys;
  Set<String> _cachedOwnLatLngKeys = const {};
  var _heatmapLayerAdded = false;
  var _dotsLayerReady = false;
  var _symbolLayerReady = false;
  var _tapHandlerRegistered = false;
  var _isHandlingPinTap = false;
  var _styleReady = false;
  var _styleLoadPending = false;
  var _styleEpoch = 0;
  var _mapMutation = Future<void>.value();
  void Function(List<Posts> posts)? _onPinTapHandler;

  /// 地名検索で選んだ地点（スプライト marker_11）
  LatLng? _searchResultPinLatLng;

  /// null = 未同期。true=赤点モード / false=ピンモード
  bool? _isDotMode;

  /// カスタムピンを載せたときのズーム（サイズ更新判定用）
  double? _lastPinIconZoom;

  /// この差以上ズームが動いたらピンサイズを付け直す
  static const _pinSizeRefreshZoomDelta = 0.5;

  /// heatmap など重い処理用（ピン切替とは別）
  static const _cameraIdleDebounceDuration =
      Duration(milliseconds: 350);
  Timer? _cameraIdleDebounceTimer;

  /// onCameraMove で更新する最新のカメラ中心。cameraPosition が古い場合のフォールバック
  LatLng? _latestCameraTarget;

  Future<void> applyInitialCameraZoom(LatLng center) async {
    await state.mapController?.moveCamera(
      CameraUpdate.newLatLngZoom(center, MapOverlayConstants.initial),
    );
  }

  Future<void> setMapController(
    MapLibreMapController controller, {
    required void Function(List<Posts> posts) onPinTap,
    required double iconSize,
    LatLng? initialCenter,
  }) async {
    _cameraIdleDebounceTimer?.cancel();
    _cameraIdleDebounceTimer = null;
    final previous = state.mapController;
    if (previous != null && !identical(previous, controller)) {
      _resetForNewController();
    }
    state = state.copyWith(
      mapController: controller,
      cameraCenterLatLng: initialCenter ?? state.cameraCenterLatLng,
    );
    _onPinTapHandler = onPinTap;
    _registerTapHandlers(controller);
    await setPin();
    if (_styleLoadPending) {
      _styleLoadPending = false;
      await _mutateMap(_handleStyleLoaded);
    }
  }

  /// エラー表示で地図ウィジェットが外れたとき、破棄済みのコントローラーを触らないよう手放す
  void detachMapController() {
    if (state.mapController == null) {
      return;
    }
    _cameraIdleDebounceTimer?.cancel();
    _cameraIdleDebounceTimer = null;
    _resetForNewController();
    state = state.copyWith(mapController: null, isLoading: false);
  }

  /// エラー後の再試行などで地図が作り直されたとき、前の地図に紐づく状態を捨てる。
  /// 新しい地図はスタイル未読込・リスナー未登録・画像未登録から始まる。
  void _resetForNewController() {
    _styleEpoch++;
    _styleReady = false;
    _styleLoadPending = false;
    _tapHandlerRegistered = false;
    _pinLoader.clearRegisteredKeys();
    _heatmapLayerAdded = false;
    _dotsLayerReady = false;
    _symbolLayerReady = false;
    _isDotMode = null;
    _lastPinIconZoom = null;
    _searchResultPinLatLng = null;
  }

  void _registerTapHandlers(MapLibreMapController controller) {
    if (_tapHandlerRegistered) {
      return;
    }
    _tapHandlerRegistered = true;

    // 赤点とカテゴリピン（どちらも同じ GeoJSON）
    controller.onFeatureTapped.add((point, latLng, id, layerId, annotation) {
      final isDot = layerId == MapOverlayConstants.runtimeDotsLayerId;
      final isPin = layerId == MapOverlayConstants.runtimeLayerId;
      if (!isDot && !isPin) {
        return;
      }
      unawaited(_handlePinTap(latLng));
    });

    // カスタムピン（Annotation）のタップ
    controller.onSymbolTapped.add((symbol) {
      final latLng = symbol.options.geometry;
      if (latLng == null) {
        return;
      }
      unawaited(_handlePinTap(latLng));
    });
  }

  /// ネイティブの当たり判定は iOS がタップ1点、Android が ±10px と狭い。
  /// ピン判定から漏れたタップでも、近くにピンがあればピンのタップとして扱う。
  void handleMapClick(LatLng latLng) {
    if (_heatmapLayerAdded) {
      return;
    }
    if (_nearestPost(latLng, radiusPx: _missedTapRadiusPx) == null) {
      return;
    }
    unawaited(_handlePinTap(latLng));
  }

  /// ピン判定から漏れたタップを拾う半径（論理px）
  static const _missedTapRadiusPx = 28.0;

  /// ピン判定に当たったタップを投稿座標へ寄せる半径（論理px）
  static const _hitTapSnapRadiusPx = 112.0;

  /// 手元に投稿が無いときだけ通信する。回線が悪いと地図操作を塞ぎ続けるので打ち切る
  static const _pinTapFetchTimeout = Duration(seconds: 8);

  Future<void> _handlePinTap(LatLng latLng) async {
    if (_isHandlingPinTap) {
      return;
    }
    _isHandlingPinTap = true;
    try {
      // タップ座標はピン画像の端になり、投稿座標と1m以上ずれる。
      // 画面上で一番近いピンの座標で店舗を開く。
      final snapped = _nearestPost(latLng, radiusPx: _hitTapSnapRadiusPx);
      final targetLat = snapped?.lat ?? latLng.latitude;
      final targetLng = snapped?.lng ?? latLng.longitude;
      var posts = _postsAt(snapped);
      if (posts.isEmpty) {
        posts = await _fetchRestaurantPosts(lat: targetLat, lng: targetLng);
      }
      final handler = _onPinTapHandler;
      if (handler != null && posts.isNotEmpty) {
        handler(posts);
      }
      // ズームは変えず、ピンが下部カードに隠れない位置へ平行移動する。
      // アニメーション中も次のピンをタップできるよう、完了は待たない。
      unawaited(
        animateToLatLng(
          lat: targetLat,
          lng: targetLng,
          keepZoom: true,
          focusAboveSheet: true,
        ),
      );
    } finally {
      _isHandlingPinTap = false;
    }
  }

  Future<List<Posts>> _fetchRestaurantPosts({
    required double lat,
    required double lng,
  }) async {
    state = state.copyWith(isLoading: true, hasError: false);
    try {
      final result = await _traced(
        'getRestaurantPosts',
        () => ref
            .read(mapPostRepositoryProvider.notifier)
            .getRestaurantPosts(lat: lat, lng: lng)
            .timeout(_pinTapFetchTimeout),
      );
      final posts = result.whenOrNull(success: (posts) => posts);
      return posts ?? const [];
    } on TimeoutException catch (_) {
      return const [];
    } finally {
      state = state.copyWith(isLoading: false);
    }
  }

  final _openWatch = Stopwatch()..start();
  var _firstPinsLogged = false;

  /// 地図を開いてからピンを載せ終わるまでの体感時間
  void _logFirstPins() {
    if (!kDebugMode || _firstPinsLogged) {
      return;
    }
    _firstPinsLogged = true;
    debugPrint('[MapPerf] firstPins: ${_openWatch.elapsedMilliseconds}ms');
  }

  /// この時間を超えた地図処理をデバッグログに出す
  static const _slowThreshold = Duration(milliseconds: 300);

  Future<T> _traced<T>(String label, Future<T> Function() action) async {
    if (!kDebugMode) {
      return action();
    }
    final watch = Stopwatch()..start();
    try {
      return await action();
    } finally {
      if (watch.elapsed >= _slowThreshold) {
        debugPrint('[MapPerf] $label: ${watch.elapsedMilliseconds}ms');
      }
    }
  }

  /// タップ地点から [radiusPx]（論理px）以内で一番近い投稿
  Posts? _nearestPost(LatLng tap, {required double radiusPx}) {
    final posts = _cachedPosts;
    if (posts == null || posts.isEmpty) {
      return null;
    }
    final zoom = state.mapController?.cameraPosition?.zoom ??
        MapOverlayConstants.initial;
    // MapLibre のズームは 512 論理px タイル基準
    final metersPerPixel = 78271.51696 *
        math.cos(tap.latitude * math.pi / 180) /
        math.pow(2, zoom);
    final maxMeters = metersPerPixel * radiusPx;
    Posts? nearest;
    var nearestMeters = maxMeters;
    for (final post in posts) {
      final meters = geoMeters(
        lat1: tap.latitude,
        lon1: tap.longitude,
        lat2: post.lat,
        lon2: post.lng,
      );
      if (meters <= nearestMeters) {
        nearestMeters = meters;
        nearest = post;
      }
    }
    return nearest;
  }

  List<Posts> _postsAt(Posts? anchor) {
    if (anchor == null) {
      return const [];
    }
    final all =
        ref.read(filteredMapPostsProvider).value ?? const <Posts>[];
    final others = all.where(
      (post) =>
          post.id != anchor.id &&
          geoMeters(
                lat1: anchor.lat,
                lon1: anchor.lng,
                lat2: post.lat,
                lon2: post.lng,
              ) <
              2,
    );
    return [anchor, ...others];
  }

  Future<void> setPin() {
    return _mutateMap(_applyPins);
  }

  /// スタイル読込前の GeoJSON 更新と、連続したソース作り直しを重ねない。
  Future<void> _mutateMap(Future<void> Function() action) {
    final epoch = _styleEpoch;
    final run = _traced('mapMutation(wait+run)', () async {
      await _mapMutation.catchError((Object _) {});
      if (epoch != _styleEpoch) {
        return;
      }
      await action();
    });
    _mapMutation = run;
    return run;
  }

  bool _isLiveStyle(int epoch) =>
      epoch == _styleEpoch && _styleReady && state.mapController != null;

  Future<void> _applyPins() async {
    if (!_styleReady || state.mapController == null) {
      return;
    }
    final epoch = _styleEpoch;
    try {
      final posts =
          ref.read(filteredMapPostsProvider).whenOrNull(data: (v) => v) ??
              const <Posts>[];
      if (posts.isEmpty) {
        _cachedPosts = const <Posts>[];
        _cachedImageKeys = const <String, String>{};
        _cachedOwnLatLngKeys = const {};
        _dotsLayerReady = false;
        _symbolLayerReady = false;
        _isDotMode = null;
        if (!_isLiveStyle(epoch)) {
          return;
        }
        await MapRuntimeLayer.clearPosts(state.mapController!);
        await _refreshSearchHighlightOnly();
        return;
      }
      final currentUserId = ref.read(currentUserProvider);
      final ownLatLngKeys = MapPinData.ownLatLngKeys(posts, currentUserId);
      final unique = MapPinData.dedupeByLatLng(posts);
      _cachedPosts = unique;
      _cachedOwnLatLngKeys = ownLatLngKeys;
      final imageTypes = MapPinData.collectImageTypes(unique);
      final ownImageTypes = MapPinData.collectImageTypes(
        unique
            .where((post) => MapPinData.isOwnLocation(post, ownLatLngKeys))
            .toList(),
      );
      final controller = state.mapController!;
      final imageKeys = MapPinImageLoader.imageKeysFor(
        imageTypes,
        ownImageTypes: ownImageTypes,
      );
      _cachedImageKeys = imageKeys;
      // 画像が端末に揃っていれば、登録してから GeoJSON を1回だけ送る
      if (await _pinLoader.loadFromDisk(imageKeys.keys)) {
        if (!_isLiveStyle(epoch)) {
          return;
        }
        await _traced(
          'registerCachedPinImages(${imageKeys.length})',
          () => _pinLoader.generatePinImages(
            controller,
            imageTypes,
            unique,
            ownImageTypes: ownImageTypes,
          ),
        );
        await _traced(
          'installPins(${unique.length})',
          () => _installPins(controller, unique, imageKeys),
        );
        _logFirstPins();
        return;
      }
      if (!_isLiveStyle(epoch)) {
        return;
      }
      // 赤点は画像不要なので、ピン画像の撮影を待たずに GeoJSON を載せる。
      await Future.wait([
        _traced(
          'generatePinImages(${imageKeys.length})',
          () => _pinLoader.generatePinImages(
            controller,
            imageTypes,
            unique,
            ownImageTypes: ownImageTypes,
          ),
        ),
        _traced(
          'installPins(${unique.length})',
          () => _installPins(controller, unique, imageKeys),
        ),
      ]);
      if (!_isLiveStyle(epoch)) {
        return;
      }
      await _relayoutPinsAfterImages(controller, unique, imageKeys);
      _logFirstPins();
    } on PlatformException catch (_) {
      state = state.copyWith(isLoading: false, hasError: true);
    }
  }

  /// ピン画像より先に載せたシンボルを、画像が揃ってから描き直す
  Future<void> _relayoutPinsAfterImages(
    MapLibreMapController controller,
    List<Posts> posts,
    Map<String, String> imageKeys,
  ) async {
    if (_symbolLayerReady) {
      await MapRuntimeLayer.relayoutPosts(
        controller,
        posts,
        imageKeys,
        ownLatLngKeys: _cachedOwnLatLngKeys,
      );
      return;
    }
    if (_isDotMode == false) {
      await _addNormalPinSymbols(controller, posts, imageKeys);
    }
  }

  /// 1つの GeoJSON に赤点とカテゴリピンを載せる。
  /// レイヤーを足せない端末だけ、従来の Annotation に落とす。
  Future<void> _installPins(
    MapLibreMapController controller,
    List<Posts> posts,
    Map<String, String> imageKeys,
  ) async {
    final epoch = _styleEpoch;
    if (!_isLiveStyle(epoch)) {
      return;
    }
    final result = await MapRuntimeLayer.setupPosts(
      controller,
      posts,
      imageKeys,
      ownLatLngKeys: _cachedOwnLatLngKeys,
    );
    if (!_isLiveStyle(epoch)) {
      return;
    }
    _dotsLayerReady = result.dotsReady;
    _symbolLayerReady = result.pinsReady;
    if (result.pinsReady) {
      await _refreshSearchHighlightOnly();
      return;
    }

    final zoom =
        controller.cameraPosition?.zoom ?? MapOverlayConstants.localeFallback;
    final wantDots = zoom < MapOverlayConstants.smallDotZoomThreshold;
    _isDotMode = null;
    await _applyPinMode(
      controller,
      wantDots: wantDots,
      posts: posts,
      imageKeys: imageKeys,
    );
  }

  /// 赤点 visibility と Annotation ピンを排他で切り替える
  Future<void> _applyPinMode(
    MapLibreMapController controller, {
    required bool wantDots,
    required List<Posts> posts,
    required Map<String, String> imageKeys,
  }) async {
    final epoch = _styleEpoch;
    if (!_isLiveStyle(epoch)) {
      return;
    }

    if (_dotsLayerReady) {
      await MapRuntimeLayer.setDotsVisible(controller, visible: wantDots);
      if (!_isLiveStyle(epoch)) {
        return;
      }
    }

    if (wantDots) {
      // 広域: Annotation ピンは消して赤点だけ
      _lastPinIconZoom = null;
      if (_dotsLayerReady) {
        await _refreshSearchHighlightOnly();
      } else {
        // Circle がダメなら Annotation の赤点で代用
        await _addSmallRedDotSymbols(controller, posts);
      }
      if (!_isLiveStyle(epoch)) {
        return;
      }
      _isDotMode = true;
    } else {
      // 近景: カスタムピン（Annotation）を出す
      await _addNormalPinSymbols(controller, posts, imageKeys);
      if (!_isLiveStyle(epoch)) {
        return;
      }
      _lastPinIconZoom =
          controller.cameraPosition?.zoom ?? MapOverlayConstants.localeFallback;
      _isDotMode = false;
    }
  }

  Future<void> _addSmallRedDotSymbols(
    MapLibreMapController controller,
    List<Posts> posts,
  ) async {
    final epoch = _styleEpoch;
    if (!_isLiveStyle(epoch)) {
      return;
    }
    const redKey = MapPinImageLoader.smallRedDotKey;
    const orangeKey = MapPinImageLoader.smallOrangeDotKey;
    if (!_pinLoader.cache.containsKey(redKey) ||
        !_pinLoader.cache.containsKey(orangeKey)) {
      await _pinLoader.preload();
      if (!_isLiveStyle(epoch)) {
        return;
      }
    }
    final redBytes = _pinLoader.cache[redKey];
    if (redBytes == null) {
      // 点が作れないときだけ通常ピン（何も出さないよりマシ）
      if (_cachedImageKeys != null) {
        await _addNormalPinSymbols(controller, posts, _cachedImageKeys!);
      }
      return;
    }
    if (!_pinLoader.registeredKeys.contains(redKey)) {
      await _pinLoader.registerImage(controller, redKey, redBytes);
      if (!_isLiveStyle(epoch)) {
        return;
      }
    }
    final orangeBytes = _pinLoader.cache[orangeKey];
    if (orangeBytes != null && !_pinLoader.registeredKeys.contains(orangeKey)) {
      await _pinLoader.registerImage(controller, orangeKey, orangeBytes);
      if (!_isLiveStyle(epoch)) {
        return;
      }
    }
    final zoom =
        controller.cameraPosition?.zoom ?? MapOverlayConstants.localeFallback;
    final symbols = MapPinStyle.smallDotSymbols(
      posts,
      ownLatLngKeys: orangeBytes == null ? const {} : _cachedOwnLatLngKeys,
    );
    final append = _searchHighlightSymbolOptions(zoom);
    if (symbols.isNotEmpty || append != null) {
      await MapPinStyle.addSymbolsToMap(
        controller,
        symbols,
        appendSymbol: append,
      );
    }
  }

  Future<void> moveToCurrentLocation() async {
    await ref.read(locationProvider).whenOrNull(
          data: (loc) => state.mapController?.animateCamera(
            CameraUpdate.newLatLngZoom(
              LatLng(loc.latitude, loc.longitude),
              MapOverlayConstants.currentLocation,
            ),
          ),
        );
  }

  Future<void> setNearbySearchCenterFromCamera() async {
    final ctrl = state.mapController;
    if (ctrl == null) {
      return;
    }

    var target = ctrl.cameraPosition?.target ?? _latestCameraTarget;
    try {
      final bounds = await ctrl.getVisibleRegion();
      target = LatLng(
        (bounds.southwest.latitude + bounds.northeast.latitude) / 2,
        (bounds.southwest.longitude + bounds.northeast.longitude) / 2,
      );
    } on Exception catch (_) {}

    if (target == null) {
      return;
    }
    if (target.latitude == 0 && target.longitude == 0) {
      return;
    }
    state = state.copyWith(cameraCenterLatLng: target);
  }

  void setNearbySearchCenterFromLatLng({
    required double lat,
    required double lng,
  }) {
    state = state.copyWith(cameraCenterLatLng: LatLng(lat, lng));
  }

  Future<void> animateToLatLng({
    required double lat,
    required double lng,
    double zoom = MapOverlayConstants.pinTap,
    bool keepZoom = false,
    bool focusAboveSheet = false,
    Duration duration = const Duration(milliseconds: 500),
  }) async {
    final ctrl = state.mapController;
    if (ctrl == null) {
      return;
    }
    final pos = ctrl.cameraPosition;
    final targetZoom =
        keepZoom ? (pos?.zoom ?? MapOverlayConstants.initial) : zoom;
    var target = LatLng(lat, lng);
    if (focusAboveSheet) {
      target = await _offsetTargetAboveSheet(
        target,
        zoom: targetZoom,
        bearing: pos?.bearing ?? 0,
      );
    }
    await ctrl.animateCamera(
      CameraUpdate.newCameraPosition(
        CameraPosition(
          target: target,
          zoom: targetZoom,
          bearing: pos?.bearing ?? 0,
          tilt: pos?.tilt ?? 0,
        ),
      ),
      duration: duration,
    );
  }

  /// 詳細シート上端の少し上にピンが来るよう、カメラ中心を画面下方向へずらす。
  /// 変換は目的のズームと現在の bearing で行い、ピンがシートに隠れない位置へ置く。
  Future<LatLng> _offsetTargetAboveSheet(
    LatLng pin, {
    required double zoom,
    required double bearing,
  }) async {
    final ctrl = state.mapController;
    if (ctrl == null) {
      return pin;
    }
    final pos = ctrl.cameraPosition;
    try {
      final currentZoom = pos?.zoom ?? zoom;
      final scale = math.pow(2, currentZoom - zoom).toDouble();
      final mapHeight = await _mapViewHeightPx(ctrl, pos?.target ?? pin);
      final offsetY =
          MapOverlayConstants.pinTapFocusOffsetY(mapHeight: mapHeight) * scale;
      final screen = await ctrl.toScreenLocation(pin);
      return await ctrl.toLatLng(
        math.Point<num>(screen.x, screen.y + offsetY),
      );
    } on Exception catch (_) {
      try {
        final currentZoom = pos?.zoom ?? zoom;
        final metersPerPixel =
            await ctrl.getMetersPerPixelAtLatitude(pin.latitude) *
                math.pow(2, currentZoom - zoom);
        final mapHeight = await _mapViewHeightPx(ctrl, pos?.target ?? pin);
        final offsetMeters =
            MapOverlayConstants.pinTapFocusOffsetY(mapHeight: mapHeight) *
                metersPerPixel;
        const metersPerDegreeLat = 111320.0;
        final latRad = pin.latitude * math.pi / 180;
        final metersPerDegreeLng =
            metersPerDegreeLat * math.cos(latRad).clamp(0.01, 1);
        final bearingRad = bearing * math.pi / 180;
        final dNorth = -offsetMeters * math.cos(bearingRad);
        final dEast = -offsetMeters * math.sin(bearingRad);
        return LatLng(
          pin.latitude + dNorth / metersPerDegreeLat,
          pin.longitude + dEast / metersPerDegreeLng,
        );
      } on Exception catch (_) {
        return pin;
      }
    }
  }

  /// カメラ中心のスクリーン座標からマップビューの高さを推定する
  Future<double> _mapViewHeightPx(
    MapLibreMapController ctrl,
    LatLng cameraTarget,
  ) async {
    try {
      final center = await ctrl.toScreenLocation(cameraTarget);
      final height = center.y * 2;
      if (height > 0) {
        return height.toDouble();
      }
    } on Exception catch (_) {}
    return 0;
  }

  Future<void> resetBearing() async {
    final ctrl = state.mapController;
    if (ctrl == null) {
      return;
    }
    final pos = ctrl.cameraPosition;
    await ctrl.animateCamera(
      CameraUpdate.newCameraPosition(
        CameraPosition(
          target: pos?.target ?? const LatLng(0, 0),
          zoom: pos?.zoom ?? 0,
          tilt: pos?.tilt ?? 0,
        ),
      ),
    );
  }

  void handleStyleChange() {
    _styleEpoch++;
    _styleReady = false;
    state.mapController?.clearSymbols();
    _pinLoader.clearRegisteredKeys();
    _tapHandlerRegistered = false;
    _searchResultPinLatLng = null;
    _dotsLayerReady = false;
    _symbolLayerReady = false;
    _isDotMode = null;
  }

  Future<void> setSearchResultPin(double lat, double lng) async {
    _searchResultPinLatLng = LatLng(lat, lng);
    await _refreshSearchHighlightOnly();
  }

  Future<void> clearSearchResultPin() async {
    if (_searchResultPinLatLng == null) {
      return;
    }
    _searchResultPinLatLng = null;
    await _refreshSearchHighlightOnly();
  }

  SymbolOptions? _searchHighlightSymbolOptions(double zoom) {
    final g = _searchResultPinLatLng;
    if (g == null) {
      return null;
    }
    return SymbolOptions(
      geometry: g,
      iconImage: MapOverlayConstants.styleDefaultMarkerIconId,
      iconSize: math.max(1.2, MapPinStyle.interpolatedIconSize(zoom) * 2.6),
      iconAnchor: 'bottom',
    );
  }

  Future<void> _refreshSearchHighlightOnly() async {
    final ctrl = state.mapController;
    if (ctrl == null || !_styleReady) {
      return;
    }
    final epoch = _styleEpoch;
    final zoom =
        ctrl.cameraPosition?.zoom ?? MapOverlayConstants.localeFallback;
    final opt = _searchHighlightSymbolOptions(zoom);
    await ctrl.clearSymbols();
    if (!_isLiveStyle(epoch)) {
      return;
    }
    if (opt == null) {
      return;
    }
    await ctrl.addSymbol(opt);
    if (!_isLiveStyle(epoch)) {
      return;
    }
    await ctrl.setSymbolIconIgnorePlacement(true);
    if (!_isLiveStyle(epoch)) {
      return;
    }
    await ctrl.setSymbolIconAllowOverlap(true);
  }

  void onStyleLoaded() {
    _styleReady = true;
    if (state.mapController == null) {
      _styleLoadPending = true;
      return;
    }
    unawaited(_mutateMap(_handleStyleLoaded));
  }

  Future<void> _handleStyleLoaded() async {
    final controller = state.mapController;
    if (!_styleReady || controller == null) {
      _styleLoadPending = true;
      return;
    }
    final epoch = _styleEpoch;
    _pinLoader.clearRegisteredKeys();
    _heatmapLayerAdded = false;
    _dotsLayerReady = false;
    _symbolLayerReady = false;
    _isDotMode = null;
    _registerTapHandlers(controller);
    if (!_isLiveStyle(epoch)) {
      return;
    }
    await _applyPins();
  }

  /// ジェスチャ中のズーム変化で、閾値を跨いだら即時切替する。
  void onCameraMove(CameraPosition position) {
    _latestCameraTarget = position.target;
    unawaited(_syncPinModeForZoom(position.zoom));
  }

  /// カメラ停止後: モード切替 + ピンサイズ更新 + ヒートマップ
  void scheduleUpdateAfterCameraIdle() {
    final zoom = state.mapController?.cameraPosition?.zoom ??
        MapOverlayConstants.localeFallback;
    unawaited(_syncPinModeForZoom(zoom, refreshPinSize: true));

    _cameraIdleDebounceTimer?.cancel();
    _cameraIdleDebounceTimer = Timer(_cameraIdleDebounceDuration, () {
      _cameraIdleDebounceTimer = null;
      unawaited(_updateHeatmapIfNeeded());
    });
  }

  /// ズームから赤点 / カスタムピンを切り替える。
  /// [refreshPinSize] が true なら、ピンモード中のサイズもズームに追従させる。
  Future<void> _syncPinModeForZoom(
    double zoom, {
    bool refreshPinSize = false,
  }) async {
    final ctrl = state.mapController;
    // SymbolLayer は minzoom / icon-size で切り替えるので、ズームでは触らない。
    if (ctrl == null || !_styleReady || _symbolLayerReady) {
      return;
    }
    final epoch = _styleEpoch;
    final wantDots = zoom < MapOverlayConstants.smallDotZoomThreshold;
    final modeChanged = _isDotMode != wantDots;

    if (!modeChanged) {
      // ピンモード中: idle 時だけサイズをズームに合わせて付け直し
      if (refreshPinSize &&
          !wantDots &&
          _cachedPosts != null &&
          _cachedPosts!.isNotEmpty &&
          _cachedImageKeys != null) {
        final last = _lastPinIconZoom;
        if (last == null || (zoom - last).abs() >= _pinSizeRefreshZoomDelta) {
          await _addNormalPinSymbols(ctrl, _cachedPosts!, _cachedImageKeys!);
          if (!_isLiveStyle(epoch)) {
            return;
          }
          _lastPinIconZoom = zoom;
        }
      }
      return;
    }

    if (_cachedPosts == null ||
        _cachedPosts!.isEmpty ||
        _cachedImageKeys == null) {
      return;
    }
    await _applyPinMode(
      ctrl,
      wantDots: wantDots,
      posts: _cachedPosts!,
      imageKeys: _cachedImageKeys!,
    );
  }

  /// 互換のため残す（カテゴリ変更などから呼ばれる）
  Future<void> updateVisibleMealsCount() async {
    await _updateHeatmapIfNeeded();
  }

  Future<void> _updateHeatmapIfNeeded() async {
    final ctrl = state.mapController;
    if (ctrl == null ||
        !_styleReady ||
        _cachedPosts == null ||
        _cachedPosts!.isEmpty) {
      return;
    }
    final zoom =
        ctrl.cameraPosition?.zoom ?? MapOverlayConstants.localeFallback;
    if (zoom <= MapOverlayConstants.heatmapZoomThreshold) {
      if (_heatmapLayerAdded) {
        return;
      }
      if (_dotsLayerReady) {
        await MapRuntimeLayer.setDotsVisible(ctrl, visible: false);
      }
      if (_symbolLayerReady) {
        await MapRuntimeLayer.setPinsVisible(ctrl, visible: false);
      }
      await ctrl.clearSymbols();
      final added = await _traced(
        'heatmapAdd',
        () => MapHeatmapLayer.add(ctrl, _cachedPosts!),
      );
      if (added) {
        _heatmapLayerAdded = true;
      }
      await _refreshSearchHighlightOnly();
    } else if (_heatmapLayerAdded) {
      await MapHeatmapLayer.remove(ctrl);
      _heatmapLayerAdded = false;
      _isDotMode = null;
      if (_symbolLayerReady) {
        await MapRuntimeLayer.setDotsVisible(ctrl, visible: true);
        await MapRuntimeLayer.setPinsVisible(ctrl, visible: true);
        await _refreshSearchHighlightOnly();
        return;
      }
      final z = ctrl.cameraPosition?.zoom ?? MapOverlayConstants.localeFallback;
      if (_cachedImageKeys != null) {
        await _syncPinModeForZoom(z);
      } else {
        await _refreshSearchHighlightOnly();
      }
    }
  }

  Future<void> refreshPinsForCategoryFilter() {
    return _mutateMap(() async {
      if (state.mapController == null) {
        return;
      }
      _heatmapLayerAdded = false;
      await _applyPins();
    });
  }

  Future<void> _addNormalPinSymbols(
    MapLibreMapController controller,
    List<Posts> posts,
    Map<String, String> imageKeys,
  ) async {
    final epoch = _styleEpoch;
    if (!_isLiveStyle(epoch)) {
      return;
    }
    final zoom =
        controller.cameraPosition?.zoom ?? MapOverlayConstants.localeFallback;
    final symbols = MapPinStyle.normalPinSymbols(
      posts,
      imageKeys,
      zoom,
      ownLatLngKeys: _cachedOwnLatLngKeys,
    );
    final append = _searchHighlightSymbolOptions(zoom);
    if (symbols.isNotEmpty || append != null) {
      await MapPinStyle.addSymbolsToMap(
        controller,
        symbols,
        appendSymbol: append,
      );
    }
  }
}
