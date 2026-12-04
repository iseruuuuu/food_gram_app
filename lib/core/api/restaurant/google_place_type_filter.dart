/// Google Places API (New) の `types` を見て、飲食店として明らかに不要な結果を除外する。
///
/// 許可リスト方式だと種別が付与されていない個人店などが落ちるため、除外リスト方式にしている。
/// 学食・駅ナカ・ホテル内レストランなどを拾えるよう、大学・駅・宿泊施設などは除外しない。
const googleNonFoodPlaceTypes = <String>{
  // 行政・公共
  'police',
  'neighborhood_police_station',
  'fire_station',
  'city_hall',
  'government_office',
  'local_government_office',
  'courthouse',
  'embassy',
  'post_office',
  // 医療
  'hospital',
  'doctor',
  'dentist',
  'dental_clinic',
  'medical_lab',
  'physiotherapist',
  'chiropractor',
  'pharmacy',
  'drugstore',
  'veterinary_care',
  // 教育（大学は学食があるため除外しない）
  'preschool',
  'primary_school',
  'secondary_school',
  'child_care_agency',
  // 金融・士業・不動産
  'bank',
  'atm',
  'accounting',
  'lawyer',
  'insurance_agency',
  'real_estate_agency',
  // 自動車
  'gas_station',
  'electric_vehicle_charging_station',
  'car_repair',
  'car_wash',
  'car_dealer',
  'car_rental',
  'parking',
  'parking_lot',
  'parking_garage',
  // 交通（駅は駅ナカがあるため除外しない）
  'bus_stop',
  'taxi_stand',
  // 住居・オフィス・公共施設
  'apartment_building',
  'apartment_complex',
  'condominium_complex',
  'housing_complex',
  'corporate_office',
  'public_bathroom',
  'library',
  'playground',
  // 食品を扱わない小売・ジム
  'clothing_store',
  'shoe_store',
  'electronics_store',
  'cell_phone_store',
  'furniture_store',
  'hardware_store',
  'home_improvement_store',
  'jewelry_store',
  'auto_parts_store',
  'bicycle_store',
  'pet_store',
  'gym',
  'fitness_center',
  // 生活サービス
  'funeral_home',
  'cemetery',
  'laundry',
  'storage',
  'moving_company',
  'courier_service',
  'locksmith',
  'electrician',
  'plumber',
  'painter',
  'roofing_contractor',
  'hair_care',
  'hair_salon',
  'barber_shop',
  'beauty_salon',
  'nail_salon',
  // 企業
  'employment_agency',
  'wholesaler',
  'manufacturer',
  'shipping_service',
  'finance',
  'consultant',
};

/// 企業の多くは `establishment` 等の汎用種別しか持たず種別で判別できないため、名前で判定する。
const googleCompanyNameKeywords = <String>[
  '株式会社',
  '有限会社',
  '合同会社',
  '合資会社',
  '㈱',
  '㈲',
  '(株)',
  '（株）',
  '(有)',
  '（有）',
];

/// 「オフィス街食堂」のような店名を残すため、拠点を表す語は名前の末尾にある場合だけ企業とみなす。
final _companySiteNameSuffix = RegExp(r'(本社|営業所|事務所|オフィス)[)）\]】\s]*$');

/// これらを含む場合は除外リストに該当しても残す（例: 病院内のカフェ）。
/// `ramen_restaurant` などの `_restaurant` 系は接尾辞で判定する。
const googleFoodPlaceTypes = <String>{
  'restaurant',
  'food',
  'cafe',
  'coffee_shop',
  'tea_house',
  'cafeteria',
  'food_court',
  'bar',
  'pub',
  'wine_bar',
  'bakery',
  'dessert_shop',
  'ice_cream_shop',
  'confectionery',
  'meal_takeaway',
  'meal_delivery',
};

/// 店舗ではなく住所そのものを表す種別。これだけで構成される結果は除外する（地名の locality 等は残す）。
const googleAddressOnlyPlaceTypes = <String>{
  'street_address',
  'street_number',
  'subpremise',
  'premise',
  'route',
  'intersection',
  'plus_code',
  'postal_code',
  'floor',
  'room',
};

bool _isFoodType(String type) =>
    googleFoodPlaceTypes.contains(type) || type.endsWith('_restaurant');

/// `types` が無い・不正な場合は判定できないため残す。
bool isGoogleNonFoodPlace(Map<String, dynamic> json) {
  final rawTypes = json['types'];
  if (rawTypes is! List) {
    return false;
  }
  final types = rawTypes.whereType<String>().toSet();
  if (types.any(_isFoodType)) {
    return false;
  }
  if (types.isNotEmpty && types.every(googleAddressOnlyPlaceTypes.contains)) {
    return true;
  }
  final name = json['name'];
  if (name is String &&
      (googleCompanyNameKeywords.any(name.contains) ||
          _companySiteNameSuffix.hasMatch(name))) {
    return true;
  }
  return types.any(googleNonFoodPlaceTypes.contains);
}
