import 'package:food_gram_app/core/api/restaurant/services/google_restaurant_service.dart';
import 'package:food_gram_app/core/local/providers/restaurant_search_history_notifier.dart';
import 'package:food_gram_app/core/local/providers/want_to_go_notifier.dart';
import 'package:food_gram_app/core/local/shared_preference.dart';
import 'package:food_gram_app/core/model/restaurant_address_cache.dart';
import 'package:food_gram_app/core/utils/restaurant/restaurant_address_resolver.dart';
import 'package:logger/logger.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'restaurant_address_lookup.g.dart';

/// レストラン詳細用の住所。キャッシュが無ければ Google から階付きで取る。
@riverpod
Future<String> restaurantAddressLookup(
  Ref ref, {
  required String name,
  required double lat,
  required double lng,
}) async {
  if (!canLookupRestaurantAddress(name: name, lat: lat, lng: lng)) {
    return '';
  }

  final preference = Preference();
  final cacheKey = restaurantAddressCacheKey(name: name, lat: lat, lng: lng);
  final history = await ref.read(restaurantSearchHistoryProvider.future);
  if (!ref.mounted) {
    return '';
  }
  final wantToGo = await ref.read(wantToGoProvider.future);
  if (!ref.mounted) {
    return '';
  }

  final localAddress =
      localRestaurantAddress(
        name: name,
        lat: lat,
        lng: lng,
        searchHistory: history,
        wantToGoItems: wantToGo,
      ) ??
      '';

  final cache = RestaurantAddressCacheStore.fromJsonString(
    await preference.getRestaurantAddressCache(),
  );
  final cached = cache.lookup(cacheKey);
  if (cached != null) {
    return appendRestaurantFloorIfMissing(
      address: cached,
      restaurantName: name,
    );
  }

  try {
    final results = await searchGoogleRestaurantsNear(
      ref: ref,
      keyword: name,
      lat: lat,
      lng: lng,
    );
    if (!ref.mounted) {
      return '';
    }
    final googleAddress =
        pickRestaurantAddressFromSearch(
          name: name,
          lat: lat,
          lng: lng,
          results: results,
        ) ??
        '';
    final address = appendRestaurantFloorIfMissing(
      address: googleAddress.isNotEmpty ? googleAddress : localAddress,
      restaurantName: name,
    );
    if (address.isNotEmpty) {
      await _saveCache(preference, cacheKey, address);
    }
    return address;
  } on Object catch (e, st) {
    Logger().w(
      'Restaurant address lookup failed: $e',
      error: e,
      stackTrace: st,
    );
    return appendRestaurantFloorIfMissing(
      address: localAddress,
      restaurantName: name,
    );
  }
}

Future<void> _saveCache(
  Preference preference,
  String key,
  String address,
) async {
  final current = RestaurantAddressCacheStore.fromJsonString(
    await preference.getRestaurantAddressCache(),
  );
  await preference.saveRestaurantAddressCache(
    current.put(key: key, address: address).toJsonString(),
  );
}
