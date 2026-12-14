import 'dart:io';

import 'package:food_gram_app/core/home_widget/calendar_home_widget_sync.dart';
import 'package:food_gram_app/core/home_widget/map_stats_home_widget_sync.dart';
import 'package:food_gram_app/core/home_widget/recent_post_home_widget_sync.dart';
import 'package:home_widget/home_widget.dart';
import 'package:logger/logger.dart';

final _log = Logger();

/// Android でピン提案するウィジェット（マニフェストの小・Share）。
const androidPinWidgetName = 'MyAppWidgetProvider';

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
    // Android はアプリ配下のインスタンスがあれば追加済みとみなす。
    return widgets.any(
      (w) => (w.androidClassName ?? '').contains('MyAppWidgetProvider'),
    );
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
Future<bool> requestPinFoodGramHomeWidget() async {
  if (!Platform.isAndroid) {
    return false;
  }
  try {
    final supported = await isAndroidHomeWidgetPinSupported();
    if (!supported) {
      return false;
    }
    await HomeWidget.requestPinWidget(androidName: androidPinWidgetName);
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
