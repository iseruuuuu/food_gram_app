import 'dart:io';

/// 途中で止まっても [file] に書きかけが残らないよう、一時ファイルに書き切ってから
/// 同じディレクトリ内で rename して置き換える。
Future<void> writeFileAtomically(File file, List<int> bytes) async {
  // 同じ file への同時書き込みで一時ファイルを共有しないよう名前を分ける
  final temp =
      File('${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp');
  try {
    await temp.writeAsBytes(bytes, flush: true);
    await temp.rename(file.path);
  } on Object {
    try {
      if (temp.existsSync()) {
        await temp.delete();
      }
    } on Object catch (_) {}
    rethrow;
  }
}
