import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:food_gram_app/core/model/posts.dart';
import 'package:food_gram_app/core/theme/app_theme.dart';
import 'package:food_gram_app/core/utils/atomic_file_write.dart';
import 'package:food_gram_app/ui/component/app_pin_widget.dart';
import 'package:food_gram_app/ui/screen/map/components/map_pin_data.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:screenshot/screenshot.dart';

/// ピン画像のキャッシュとマップへの登録
class MapPinImageLoader {
  MapPinImageLoader(this._screenshotController);

  final ScreenshotController _screenshotController;

  /// 撮影は重いので、地図画面を開き直しても使い回す
  static final Map<String, Uint8List> _cache = {};
  final Set<String> _registeredKeys = {};
  Future<void>? _baseImages;

  Map<String, Uint8List> get cache => _cache;
  Set<String> get registeredKeys => _registeredKeys;

  static const smallRedDotKey = 'small_red_dot';
  static const smallOrangeDotKey = 'small_orange_dot';

  /// デフォルト・赤ドットを事前生成
  Future<void> preload() {
    final running = _baseImages;
    if (running != null) {
      return running;
    }
    late final Future<void> run;
    run = () async {
      try {
        await _loadBaseImages();
      } on Object {
        if (identical(_baseImages, run)) {
          _baseImages = null;
        }
        rethrow;
      }
    }();
    _baseImages = run;
    return run;
  }

  Future<void> _loadBaseImages() async {
    await Future.wait([
      _ensureImage('default', const AppFoodTagPinWidget(foodTag: '')),
      _ensureImage(smallRedDotKey, const AppSmallRedDotWidget()),
      _ensureImage(
        smallOrangeDotKey,
        const AppSmallRedDotWidget(color: AppTheme.primaryOrange),
      ),
    ]);
  }

  /// 端末保存分をメモリに載せ、撮影せずに全部揃ったかを返す
  Future<bool> loadFromDisk(Iterable<String> cacheKeys) async {
    final results = await Future.wait(cacheKeys.map(_loadFromDisk));
    return results.every((ok) => ok);
  }

  Future<bool> _loadFromDisk(String cacheKey) async {
    if (_cache.containsKey(cacheKey)) {
      return true;
    }
    final file = await _diskFile(cacheKey);
    if (file == null || !file.existsSync()) {
      return false;
    }
    try {
      _cache[cacheKey] = await file.readAsBytes();
      return true;
    } on Object catch (_) {
      return false;
    }
  }

  /// メモリ → 端末保存 → 撮影の順に探し、[_cache] に載せる
  Future<Uint8List> _ensureImage(String cacheKey, Widget widget) async {
    if (await _loadFromDisk(cacheKey)) {
      return _cache[cacheKey]!;
    }
    final file = await _diskFile(cacheKey);
    final bytes = await _screenshotController.captureFromWidget(widget);
    final data = bytes.buffer.asUint8List();
    _cache[cacheKey] = data;
    if (file != null) {
      unawaited(
        writeFileAtomically(file, data).then<void>((_) {}, onError: (_) {}),
      );
    }
    return data;
  }

  static Future<Directory?>? _diskDir;

  /// ピンの見た目はビルドごとに変わりうるので、ビルド番号で保存先を分ける
  static Future<Directory?> _resolveDiskDir() async {
    try {
      final base = await getApplicationSupportDirectory();
      final info = await PackageInfo.fromPlatform();
      final dir = Directory('${base.path}/$_diskDirPrefix${info.buildNumber}');
      if (!dir.existsSync()) {
        await dir.create(recursive: true);
      }
      unawaited(_deleteOldDiskDirs(base, keep: dir.path));
      return dir;
    } on Object catch (_) {
      return null;
    }
  }

  static const _diskDirPrefix = 'map_pins_';

  /// アップデート前のビルドで保存したピン画像は二度と使わないので消す
  static Future<void> _deleteOldDiskDirs(
    Directory base, {
    required String keep,
  }) async {
    try {
      await for (final entity in base.list()) {
        if (entity is! Directory || entity.path == keep) {
          continue;
        }
        final name = entity.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
        if (name.startsWith(_diskDirPrefix)) {
          await entity.delete(recursive: true);
        }
      }
    } on Object catch (_) {}
  }

  Future<File?> _diskFile(String cacheKey) async {
    final dir = await (_diskDir ??= _resolveDiskDir());
    if (dir == null) {
      return null;
    }
    final name = base64Url.encode(utf8.encode(cacheKey));
    return File('${dir.path}/$name.png');
  }

  /// 画像の生成を待たずに GeoJSON を組めるよう、キーだけ先に決める。
  static Map<String, String> imageKeysFor(
    Set<String> imageTypes, {
    Set<String> ownImageTypes = const {},
  }) {
    return {
      for (final type in imageTypes) type: 'pin_$type',
      for (final type in ownImageTypes)
        MapPinData.ownImageType(type): 'pin_own_$type',
    };
  }

  /// imageTypes に応じて画像を並列生成し、コントローラーに登録する。
  Future<Map<String, String>> generatePinImages(
    MapLibreMapController controller,
    Set<String> imageTypes,
    List<Posts> posts, {
    Set<String> ownImageTypes = const {},
  }) async {
    final imageKeys = <String, String>{};
    final tasks = <Future<void>>[];

    for (final imageType in imageTypes) {
      _enqueuePin(
        tasks,
        imageKeys,
        controller,
        posts,
        cacheKey: imageType,
        imageKey: 'pin_$imageType',
        sampleType: imageType,
      );
    }
    for (final imageType in ownImageTypes) {
      _enqueuePin(
        tasks,
        imageKeys,
        controller,
        posts,
        cacheKey: MapPinData.ownImageType(imageType),
        imageKey: 'pin_own_$imageType',
        sampleType: imageType,
        isOwn: true,
      );
    }

    await Future.wait(tasks);
    return imageKeys;
  }

  void _enqueuePin(
    List<Future<void>> tasks,
    Map<String, String> imageKeys,
    MapLibreMapController controller,
    List<Posts> posts, {
    required String cacheKey,
    required String imageKey,
    required String sampleType,
    bool isOwn = false,
  }) {
    imageKeys[cacheKey] = imageKey;
    if (_cache.containsKey(cacheKey)) {
      if (!_registeredKeys.contains(imageKey)) {
        tasks.add(registerImage(controller, imageKey, _cache[cacheKey]!));
      }
      return;
    }
    final sample = _samplePost(sampleType, posts);
    tasks.add(() async {
      final bytes = await _ensureImage(
        cacheKey,
        AppFoodTagPinWidget(
          foodTag: sample?.foodTag ?? '',
          isOwn: isOwn,
        ),
      );
      await registerImage(controller, imageKey, bytes);
    }());
  }

  Posts? _samplePost(String imageType, List<Posts> posts) {
    for (final post in posts) {
      if (MapPinData.imageTypeFor(post) == imageType) {
        return post;
      }
    }
    if (imageType == 'default' || posts.isEmpty) {
      return null;
    }
    return posts.first;
  }

  /// 画像をコントローラーに1件登録（復元用）
  Future<void> registerImage(
    MapLibreMapController controller,
    String imageKey,
    Uint8List bytes,
  ) async {
    if (_registeredKeys.contains(imageKey)) {
      return;
    }
    await controller.addImage(imageKey, bytes);
    _registeredKeys.add(imageKey);
  }

  void clearRegisteredKeys() => _registeredKeys.clear();
}
