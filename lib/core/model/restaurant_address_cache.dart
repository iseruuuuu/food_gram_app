import 'dart:convert';

/// レストラン住所の端末キャッシュ。同じ店の再表示で Google を呼ばないために使う。
class RestaurantAddressCacheStore {
  const RestaurantAddressCacheStore(this.items);

  factory RestaurantAddressCacheStore.fromJsonString(String raw) {
    if (raw.isEmpty) {
      return const RestaurantAddressCacheStore([]);
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        return const RestaurantAddressCacheStore([]);
      }
      final items = <RestaurantAddressCacheEntry>[];
      for (final e in decoded) {
        final entry = RestaurantAddressCacheEntry.fromJson(e);
        if (entry != null) {
          items.add(entry);
        }
      }
      return RestaurantAddressCacheStore(items);
    } on Object {
      return const RestaurantAddressCacheStore([]);
    }
  }

  static const maxItems = 80;

  final List<RestaurantAddressCacheEntry> items;

  String toJsonString() => jsonEncode(items.map((e) => e.toJson()).toList());

  /// キャッシュ済みなら住所を返す。未取得なら null。
  String? lookup(String key) {
    for (final item in items) {
      if (item.key == key) {
        return item.address;
      }
    }
    return null;
  }

  /// 直近の保存を先頭に置き、件数は [maxItems] まで。
  RestaurantAddressCacheStore put({
    required String key,
    required String address,
  }) {
    final next = [
      RestaurantAddressCacheEntry(key: key, address: address),
      ...items.where((e) => e.key != key),
    ];
    if (next.length > maxItems) {
      return RestaurantAddressCacheStore(next.take(maxItems).toList());
    }
    return RestaurantAddressCacheStore(next);
  }
}

class RestaurantAddressCacheEntry {
  const RestaurantAddressCacheEntry({
    required this.key,
    required this.address,
  });

  static RestaurantAddressCacheEntry? fromJson(Object? json) {
    if (json is! Map) {
      return null;
    }
    final map = Map<String, dynamic>.from(json);
    final key = (map['key'] as String?)?.trim() ?? '';
    if (key.isEmpty) {
      return null;
    }
    return RestaurantAddressCacheEntry(
      key: key,
      address: map['address'] as String? ?? '',
    );
  }

  final String key;
  final String address;

  Map<String, dynamic> toJson() => {
    'key': key,
    'address': address,
  };
}
