import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:food_gram_app/core/model/posts.dart';
import 'package:food_gram_app/core/utils/atomic_file_write.dart';
import 'package:path_provider/path_provider.dart';

/// マップ用の全投稿を端末に残し、次回起動時に通信を待たずピンを出す。
/// 中身は表示の下書きで、最新は必ず通信で取り直す。
class MapPostsDiskCache {
  MapPostsDiskCache._();

  /// 保存形式を変えたら上げる
  static const _version = 1;

  static Future<File> _file(String viewerId) async {
    final dir = await getApplicationSupportDirectory();
    final name = base64Url.encode(utf8.encode(viewerId));
    return File('${dir.path}/map_posts_v${_version}_$name.json');
  }

  static Future<List<Posts>?> read(String viewerId) async {
    try {
      final file = await _file(viewerId);
      if (!file.existsSync()) {
        return null;
      }
      final raw = await file.readAsString();
      // 投稿数が多いと decode だけで数十 ms かかるので UI スレッドを避ける
      return await Isolate.run(
        () => (jsonDecode(raw) as List<dynamic>)
            .map((row) => Posts.fromJson(Map<String, dynamic>.from(row as Map)))
            .toList(),
      );
    } on Object catch (_) {
      return null;
    }
  }

  static Future<void> write(
    String viewerId,
    List<Map<String, dynamic>> rows,
  ) async {
    try {
      final file = await _file(viewerId);
      final bytes = await Isolate.run(() => utf8.encode(jsonEncode(rows)));
      await writeFileAtomically(file, bytes);
    } on Object catch (_) {}
  }
}
