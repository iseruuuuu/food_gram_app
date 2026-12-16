import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:food_gram_app/core/home_widget/calendar_home_widget_sync.dart';
import 'package:food_gram_app/core/home_widget/map_stats_home_widget_sync.dart';
import 'package:food_gram_app/core/home_widget/recent_post_home_widget_sync.dart';
import 'package:home_widget/home_widget.dart';
import 'package:logger/logger.dart';

final _log = Logger();

/// Gradle `namespace` 上のクラス名。applicationId が異なってもこちらを使う。
const androidWidgetNamespace = 'com.food_gram_app';

/// ピン提案する Share ウィジェット（完全修飾名）。
const androidPinQualifiedClassName =
    '$androidWidgetNamespace.MyAppWidgetProvider';

const _androidWidgetClassNames = {
  '$androidWidgetNamespace.MyAppWidgetProvider',
  '$androidWidgetNamespace.MyAppWidgetProvider2',
  '$androidWidgetNamespace.MyAppWidgetProvider3',
  '$androidWidgetNamespace.MyAppWidgetProvider4',
};

/// この端末でホームウィジェット訴求が可能か（iOS は拡張が 17+）。
Future<bool> isHomeWidgetPromoSupportedOnThisOs() async {
  if (Platform.isAndroid) {
    return true;
  }
  if (!Platform.isIOS) {
    return false;
  }
  try {
    final info = await DeviceInfoPlugin().iosInfo;
    final major = int.tryParse(info.systemVersion.split('.').first) ?? 0;
    return major >= 17;
  } on Object catch (error, stackTrace) {
    _log.w(
      'isHomeWidgetPromoSupportedOnThisOs failed',
      error: error,
      stackTrace: stackTrace,
    );
    return false;
  }
}

/// FoodGram のホームウィジェットが1つでもホームにあるか。
Future<bool> hasAnyFoodGramHomeWidgetInstalled() async {
  try {
    final widgets = await HomeWidget.getInstalledWidgets();
    if (widgets.isEmpty) {
      return false;
    }
    if (Platform.isIOS) {
      const kinds = {
        RecentPostHomeWidgetSync.iosWidgetKind,
        CalendarHomeWidgetSync.iosWidgetKind,
        MapStatsHomeWidgetSync.iosWidgetKind,
      };
      return widgets.any((w) {
        final kind = w.iOSKind;
        return kind != null && kinds.contains(kind);
      });
    }
    return widgets.any((w) {
      final className = w.androidClassName ?? '';
      return _androidWidgetClassNames.contains(className) ||
          className.endsWith('.MyAppWidgetProvider') ||
          className.endsWith('.MyAppWidgetProvider2') ||
          className.endsWith('.MyAppWidgetProvider3') ||
          className.endsWith('.MyAppWidgetProvider4');
    });
  } on Object catch (error, stackTrace) {
    _log.w(
      'hasAnyFoodGramHomeWidgetInstalled failed',
      error: error,
      stackTrace: stackTrace,
    );
    return false;
  }
}

/// Android でピン提案が使えるか。
Future<bool> isAndroidHomeWidgetPinSupported() async {
  if (!Platform.isAndroid) {
    return false;
  }
  try {
    return await HomeWidget.isRequestPinWidgetSupported() ?? false;
  } on Object catch (error, stackTrace) {
    _log.w(
      'isAndroidHomeWidgetPinSupported failed',
      error: error,
      stackTrace: stackTrace,
    );
    return false;
  }
}

/// Android ランチャーへウィジェット追加を依頼する。失敗時は false。
///
/// applicationId が namespace と違っても動くよう、完全修飾名を渡す。
Future<bool> requestPinFoodGramHomeWidget() async {
  if (!Platform.isAndroid) {
    return false;
  }
  try {
    final supported = await isAndroidHomeWidgetPinSupported();
    if (!supported) {
      return false;
    }
    await HomeWidget.requestPinWidget(
      qualifiedAndroidName: androidPinQualifiedClassName,
    );
    return true;
  } on Object catch (error, stackTrace) {
    _log.w(
      'requestPinFoodGramHomeWidget failed',
      error: error,
      stackTrace: stackTrace,
    );
    return false;
  }
}
