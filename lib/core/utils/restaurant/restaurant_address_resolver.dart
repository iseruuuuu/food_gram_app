import 'package:food_gram_app/core/model/restaurant.dart';
import 'package:food_gram_app/core/model/restaurant_search_history.dart';
import 'package:food_gram_app/core/model/want_to_go_item.dart';
import 'package:food_gram_app/core/utils/geo_distance.dart';

/// 投稿座標と店舗検索結果を同じ店とみなす距離。
const restaurantAddressMatchMeters = 250.0;

/// 端末内の履歴・行きたいリストを同じ店とみなす距離。
const restaurantAddressLocalMatchMeters = 50.0;

String restaurantAddressCacheKey({
  required String name,
  required double lat,
  required double lng,
}) {
  return '${RestaurantSearchHistoryStore.identityKey(
    Restaurant(name: name, address: '', lat: lat, lng: lng),
  )}|floor1';
}

bool canLookupRestaurantAddress({
  required String name,
  required double lat,
  required double lng,
}) {
  final trimmed = name.trim();
  if (trimmed.isEmpty || isUnknownRestaurantName(trimmed)) {
    return false;
  }
  return lat != 0 || lng != 0;
}

/// 検索履歴と行きたいリストから、同じ店の住所を探す。
String? localRestaurantAddress({
  required String name,
  required double lat,
  required double lng,
  required List<Restaurant> searchHistory,
  required List<WantToGoItem> wantToGoItems,
}) {
  for (final restaurant in searchHistory) {
    final address = restaurant.address.trim();
    if (address.isEmpty) {
      continue;
    }
    if (_isSameLocalRestaurant(
      name: name,
      lat: lat,
      lng: lng,
      otherName: restaurant.name,
      otherLat: restaurant.lat,
      otherLng: restaurant.lng,
    )) {
      return address;
    }
  }
  for (final item in wantToGoItems) {
    final address = item.address.trim();
    if (address.isEmpty) {
      continue;
    }
    if (_isSameLocalRestaurant(
      name: name,
      lat: lat,
      lng: lng,
      otherName: item.name,
      otherLat: item.lat,
      otherLng: item.lng,
    )) {
      return address;
    }
  }
  return null;
}

/// Google の検索結果から、座標と店名がいちばん近い住所を選ぶ。
String? pickRestaurantAddressFromSearch({
  required String name,
  required double lat,
  required double lng,
  required List<Restaurant> results,
}) {
  Restaurant? namedBest;
  var namedBestMeters = restaurantAddressMatchMeters;
  Restaurant? nearbyBest;
  var nearbyBestMeters = restaurantAddressLocalMatchMeters;

  for (final restaurant in results) {
    final address = restaurant.address.trim();
    if (address.isEmpty) {
      continue;
    }
    final meters = geoMeters(
      lat1: lat,
      lon1: lng,
      lat2: restaurant.lat,
      lon2: restaurant.lng,
    );
    if (meters <= restaurantAddressMatchMeters &&
        restaurantNamesMatch(name, restaurant.name) &&
        meters <= namedBestMeters) {
      namedBest = restaurant;
      namedBestMeters = meters;
    }
    if (meters <= restaurantAddressLocalMatchMeters &&
        meters <= nearbyBestMeters) {
      nearbyBest = restaurant;
      nearbyBestMeters = meters;
    }
  }

  return (namedBest ?? nearbyBest)?.address.trim();
}

final _restaurantFloorHintPattern = RegExp(
  r'(地下\s*\d+\s*階|[Bb]\d+\s*[Ff階]?|\d+\s*階|\d+\s*[Ff])',
);

/// 店名や住所に含まれる階の表記を返す。
String? extractRestaurantFloorHint(String text) {
  final match = _restaurantFloorHintPattern.firstMatch(text);
  final value = match?.group(0)?.replaceAll(RegExp(r'\s+'), '');
  if (value == null || value.isEmpty) {
    return null;
  }
  return value;
}

/// 住所に階が無ければ、店名などから拾った階を後ろに足す。
String appendRestaurantFloorIfMissing({
  required String address,
  required String restaurantName,
}) {
  final trimmedAddress = address.trim();
  if (extractRestaurantFloorHint(trimmedAddress) != null) {
    return trimmedAddress;
  }
  final floor = extractRestaurantFloorHint(restaurantName);
  if (floor == null) {
    return trimmedAddress;
  }
  if (trimmedAddress.isEmpty) {
    return floor;
  }
  return '$trimmedAddress $floor';
}

double? averageRestaurantStar(Iterable<double> stars) {
  final rated = stars.where((star) => star > 0).toList();
  if (rated.isEmpty) {
    return null;
  }
  return rated.reduce((a, b) => a + b) / rated.length;
}

bool restaurantNamesMatch(String a, String b) {
  final left = _normalizeRestaurantName(a);
  final right = _normalizeRestaurantName(b);
  if (left.isEmpty || right.isEmpty) {
    return false;
  }
  return left == right || left.contains(right) || right.contains(left);
}

bool _isSameLocalRestaurant({
  required String name,
  required double lat,
  required double lng,
  required String otherName,
  required double otherLat,
  required double otherLng,
}) {
  if (!restaurantNamesMatch(name, otherName)) {
    return false;
  }
  if (restaurantAddressCacheKey(name: name, lat: lat, lng: lng) ==
      restaurantAddressCacheKey(
        name: otherName,
        lat: otherLat,
        lng: otherLng,
      )) {
    return true;
  }
  return geoMeters(
        lat1: lat,
        lon1: lng,
        lat2: otherLat,
        lon2: otherLng,
      ) <=
      restaurantAddressLocalMatchMeters;
}

String _normalizeRestaurantName(String name) =>
    name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '');
