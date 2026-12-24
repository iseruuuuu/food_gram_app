import 'dart:io';

import 'package:food_gram_app/core/api/restaurant/google_place_type_filter.dart';
import 'package:food_gram_app/core/api/restaurant/google_places_language.dart';
import 'package:food_gram_app/core/model/restaurant.dart';
import 'package:food_gram_app/core/supabase/current_user_provider.dart';
import 'package:food_gram_app/core/utils/provider/location.dart';
import 'package:logger/logger.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'google_restaurant_service.g.dart';

typedef PaginationList<T> = List<T>;

/// 検索中の await で Ref が dispose されないよう keepAlive。
@Riverpod(keepAlive: true)
Future<PaginationList<Restaurant>> googleRestaurantServices(
  Ref ref,
  String keyword,
) async {
  final trimmed = keyword.trim();
  if (trimmed.isEmpty) {
    return <Restaurant>[];
  }
  final restaurants = <Restaurant>[];
  final googleRestaurants = await _search(ref, trimmed);
  restaurants.addAll(googleRestaurants);
  return restaurants;
}

/// 指定座標の近くで店名検索する。住所取得など、現在地以外を使うときに使う。
Future<List<Restaurant>> searchGoogleRestaurantsNear({
  required Ref ref,
  required String keyword,
  required double lat,
  required double lng,
}) {
  final trimmed = keyword.trim();
  if (trimmed.isEmpty) {
    return Future.value(<Restaurant>[]);
  }
  return _search(ref, trimmed, location: '$lat,$lng');
}

Future<List<Restaurant>> _search(
  Ref ref,
  String keyword, {
  String? location,
}) async {
  final logger = Logger();
  // await 前に依存を確保（UnmountedRefException 対策）
  final supabase = ref.read(supabaseProvider);
  try {
    var resolvedLocation = location;
    if (resolvedLocation == null) {
      try {
        final currentLocation = await ref.read(locationProvider.future);
        if (!ref.mounted) {
          return <Restaurant>[];
        }
        resolvedLocation =
            '${currentLocation.latitude},${currentLocation.longitude}';
      } on Object catch (e) {
        logger.w('Google location fetch failed, fallback without location: $e');
      }
    }
    final response = await supabase.functions.invoke(
      'Google-Place-Restaurant-Search-',
      body: {
        'query': keyword,
        'language': googlePlacesLanguageCode(),
        'location': ?resolvedLocation,
        // 端末別キー利用のため、Edge側で分岐できるようにplatformを送る
        'platform': Platform.isIOS ? 'ios' : 'android',
      },
    );
    if (!ref.mounted) {
      return <Restaurant>[];
    }
    if (response.status == 200) {
      final raw = response.data;
      final data = raw is Map
          ? Map<String, dynamic>.from(raw)
          : <String, dynamic>{};
      final results = data['results'];
      if (results is! List) {
        logger.w(
          'Google Edge Function missing results: '
          'status=${response.status}, data=${response.data}, '
          'query="$keyword"',
        );
        return <Restaurant>[];
      }
      final restaurants = <Restaurant>[];
      var excludedCount = 0;
      for (final value in results) {
        if (value is! Map) {
          continue;
        }
        final json = Map<String, dynamic>.from(value);
        if (isGoogleNonFoodPlace(json)) {
          excludedCount++;
          continue;
        }
        try {
          restaurants.add(Restaurant.fromJson(json));
        } on Object catch (err, st) {
          logger.w(
            'Skip invalid Google restaurant row',
            error: err,
            stackTrace: st,
          );
        }
      }
      logger.i(
        'Google Edge OK: count=${restaurants.length}, '
        'excluded=$excludedCount, query="$keyword"',
      );
      return restaurants;
    } else {
      logger.w(
        'Google Edge Function returned non-200: '
        'status=${response.status}, data=${response.data}, '
        'query="$keyword"',
      );
      return <Restaurant>[];
    }
  } on Object catch (e, st) {
    logger.e(
      'Google API Error via Edge Function: $e',
      error: e,
      stackTrace: st,
    );
    rethrow;
  }
}
