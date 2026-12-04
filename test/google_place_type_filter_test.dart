import 'package:flutter_test/flutter_test.dart';
import 'package:food_gram_app/core/api/restaurant/google_place_type_filter.dart';

void main() {
  group('isGoogleNonFoodPlace', () {
    test('交番・病院・銀行は除外する', () {
      for (final type in [
        'police',
        'neighborhood_police_station',
        'hospital',
        'bank',
        'parking_lot',
        'bus_stop',
        'apartment_building',
        'clothing_store',
      ]) {
        expect(
          isGoogleNonFoodPlace({
            'types': [type, 'point_of_interest', 'establishment'],
          }),
          isTrue,
          reason: type,
        );
      }
    });

    test('飲食店は残す', () {
      expect(
        isGoogleNonFoodPlace({
          'types': ['restaurant', 'food', 'point_of_interest'],
        }),
        isFalse,
      );
    });

    test('除外対象でも飲食系の種別を併せ持てば残す', () {
      expect(
        isGoogleNonFoodPlace({
          'types': ['hospital', 'cafe', 'establishment'],
        }),
        isFalse,
      );
    });

    test('ラーメン店など _restaurant 系の種別は飲食店として残す', () {
      expect(
        isGoogleNonFoodPlace({
          'types': ['ramen_restaurant', 'parking'],
        }),
        isFalse,
      );
    });

    test('学食・駅ナカ・ホテルを拾えるよう大学・駅・宿泊施設は残す', () {
      for (final type in ['university', 'train_station', 'lodging']) {
        expect(
          isGoogleNonFoodPlace({
            'types': [type, 'point_of_interest', 'establishment'],
          }),
          isFalse,
          reason: type,
        );
      }
    });

    test('住所だけの結果は除外し、地名は残す', () {
      expect(
        isGoogleNonFoodPlace({
          'types': ['subpremise', 'street_address'],
        }),
        isTrue,
      );
      expect(
        isGoogleNonFoodPlace({
          'types': ['locality', 'political'],
        }),
        isFalse,
      );
    });

    test('汎用種別しかない企業は名前で除外する', () {
      expect(
        isGoogleNonFoodPlace({
          'name': '三菱商事ケミカル株式会社',
          'types': ['point_of_interest', 'establishment'],
        }),
        isTrue,
      );
      expect(
        isGoogleNonFoodPlace({
          'name': 'エンワールド･ジャパン㈱',
          'types': ['point_of_interest', 'service', 'establishment'],
        }),
        isTrue,
      );
    });

    test('拠点を表す語が名前の末尾にあれば企業として除外する', () {
      for (final name in ['X Vision (本社）', '渋谷第一オフィス', '東京営業所']) {
        expect(
          isGoogleNonFoodPlace({
            'name': name,
            'types': ['point_of_interest', 'establishment'],
          }),
          isTrue,
          reason: name,
        );
      }
    });

    test('拠点を表す語が名前の途中にある店は残す', () {
      expect(
        isGoogleNonFoodPlace({
          'name': 'オフィス街食堂',
          'types': ['point_of_interest', 'establishment'],
        }),
        isFalse,
      );
    });

    test('企業名を含んでも飲食系の種別があれば残す', () {
      expect(
        isGoogleNonFoodPlace({
          'name': '株式会社〇〇 本店',
          'types': ['restaurant', 'establishment'],
        }),
        isFalse,
      );
    });

    test('汎用種別だけの個人店は残す', () {
      expect(
        isGoogleNonFoodPlace({
          'name': '食堂いしだ',
          'types': ['point_of_interest', 'establishment'],
        }),
        isFalse,
      );
    });

    test('types が無い・不正な場合は残す', () {
      expect(isGoogleNonFoodPlace({'types': <String>[]}), isFalse);
      expect(isGoogleNonFoodPlace({}), isFalse);
      expect(isGoogleNonFoodPlace({'types': 'police'}), isFalse);
    });
  });
}
