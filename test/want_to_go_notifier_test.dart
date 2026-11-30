import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:food_gram_app/core/local/providers/want_to_go_notifier.dart';
import 'package:food_gram_app/core/model/want_to_go_item.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

class _FlakyStore extends InMemorySharedPreferencesStore {
  _FlakyStore(super.data) : super.withData();

  bool failLoad = true;

  @override
  Future<Map<String, Object>> getAllWithParameters(
    GetAllParameters parameters,
  ) {
    if (failLoad) {
      throw Exception('load failed');
    }
    return super.getAllWithParameters(parameters);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final stored = WantToGoStore([WantToGoItem.fromLegacyName('Ramen')])
      .toJsonString();
  late _FlakyStore store;

  setUp(() {
    store = _FlakyStore({'flutter.wantToGoList': stored});
    SharedPreferencesStorePlatform.instance = store;
    SharedPreferences.resetStatic();
  });

  ProviderContainer createContainer() =>
      ProviderContainer(retry: (_, _) => null);

  test('読み込み失敗後の削除は保存済みの一覧を上書きしない', () async {
    final container = createContainer();
    addTearDown(container.dispose);

    await expectLater(
      container.read(wantToGoProvider.future),
      throwsException,
    );

    store.failLoad = false;
    await expectLater(
      container.read(wantToGoProvider.notifier).removeById('unknown'),
      throwsException,
    );

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('wantToGoList'), stored);
  });

  test('再読み込みすると保存済みの一覧が読み込まれる', () async {
    final container = createContainer();
    addTearDown(container.dispose);

    await expectLater(
      container.read(wantToGoProvider.future),
      throwsException,
    );

    store.failLoad = false;
    container.invalidate(wantToGoProvider);
    final items = await container.read(wantToGoProvider.future);
    expect(items.map((e) => e.name), ['Ramen']);
  });
}
