import 'package:food_gram_app/core/home_widget/home_widget_install.dart';
import 'package:food_gram_app/core/local/shared_preference.dart';

/// デバッグ用の強制表示。
/// 確認したいときは `true` にする（本番では必ず `false` のまま）。
const debugForceHomeWidgetPromo = false;

const _suppressDuration = Duration(days: 30);
const _postsRequiredInCycle = 2;

/// 投稿成功時に呼び、自動訴求を出すべきか判定する。
///
/// ルール:
/// - iOS 17 未満では出さない・カウントもしない（ウィジェット拡張が 17+）
/// - ウィジェット未追加のときだけ対象
/// - 抑制中（前回表示から30日以内）は出さない・カウントもしない
/// - 抑制が明けたら投稿を数え、**2投稿目**で出す
/// - 出したあと閉じたら、また30日抑制 → 明けたらまた2投稿で出す
Future<bool> registerPostAndShouldShowHomeWidgetPromo({
  Preference? preference,
}) async {
  if (debugForceHomeWidgetPromo) {
    return true;
  }

  if (!await isHomeWidgetPromoSupportedOnThisOs()) {
    return false;
  }

  if (await hasAnyFoodGramHomeWidgetInstalled()) {
    return false;
  }

  final prefs = preference ?? Preference();
  if (await _isSuppressActive(prefs)) {
    return false;
  }

  final count =
      await prefs.getInt(PreferenceKey.homeWidgetPromoCyclePostCount) + 1;
  await prefs.setInt(PreferenceKey.homeWidgetPromoCyclePostCount, count);
  return count >= _postsRequiredInCycle;
}

/// 自動訴求シートを閉じたあと（スワイプ含む）。30日抑制を開始し、投稿カウントをリセット。
Future<void> markHomeWidgetPromoCycleClosed({Preference? preference}) async {
  if (debugForceHomeWidgetPromo) {
    return;
  }
  final prefs = preference ?? Preference();
  final until = DateTime.now().toUtc().add(_suppressDuration);
  await prefs.setString(
    PreferenceKey.homeWidgetPromoSuppressUntil,
    until.toIso8601String(),
  );
  await prefs.setInt(PreferenceKey.homeWidgetPromoCyclePostCount, 0);
}

Future<bool> _isSuppressActive(Preference prefs) async {
  final suppressRaw =
      await prefs.getString(PreferenceKey.homeWidgetPromoSuppressUntil);
  if (suppressRaw.isEmpty) {
    return false;
  }
  final until = DateTime.tryParse(suppressRaw);
  if (until == null) {
    return false;
  }
  return DateTime.now().toUtc().isBefore(until.toUtc());
}
