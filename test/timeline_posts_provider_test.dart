import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:food_gram_app/core/supabase/current_user_provider.dart';
import 'package:food_gram_app/core/supabase/post/providers/block_list_provider.dart';
import 'package:food_gram_app/core/supabase/post/providers/timeline_posts_provider.dart';
import 'package:food_gram_app/core/supabase/post/services/fetch_post_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef _PageRequest = ({
  int? beforeId,
  Completer<List<Map<String, dynamic>>> completer,
});

class _FakeFetchPostService extends FetchPostService {
  final requests = <_PageRequest>[];

  @override
  Future<void> build() async {}

  @override
  Future<List<Map<String, dynamic>>> getTimelinePage({
    required int limit,
    int? beforeId,
    List<String>? userIds,
  }) {
    final completer = Completer<List<Map<String, dynamic>>>();
    requests.add((beforeId: beforeId, completer: completer));
    return completer.future;
  }
}

Map<String, dynamic> _row(int id, {String userId = 'other'}) => {
  'id': id,
  'food_image': '',
  'food_name': 'food $id',
  'restaurant': '',
  'comment': '',
  'created_at': DateTime(2026).add(Duration(minutes: id)).toIso8601String(),
  'lat': 0.0,
  'lng': 0.0,
  'user_id': userId,
  'heart': 0,
  'star': 0.0,
  'food_tag': '',
  'is_anonymous': false,
};

/// [from] から [to] まで新しい順の行
List<Map<String, dynamic>> _rows(int from, int to) => [
  for (var id = from; id >= to; id--) _row(id),
];

void main() {
  late _FakeFetchPostService service;
  late ProviderContainer container;
  final provider = timelinePostsProvider(friendsOnly: false);

  setUp(() {
    service = _FakeFetchPostService();
    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        fetchPostServiceProvider.overrideWith(() => service),
        blockListProvider.overrideWith((ref) => Future.value(const <String>[])),
        supabaseProvider.overrideWithValue(
          SupabaseClient('http://127.0.0.1:9', 'anon-key'),
        ),
      ],
    );
    container.listen(provider, (_, _) {});
  });

  tearDown(() => container.dispose());

  Future<void> flush() => Future<void>.delayed(Duration.zero);

  List<int> postIds() =>
      container.read(provider).value!.posts.map((post) => post.id).toList();

  test('リフレッシュ前に始まった追加読み込みの結果は捨てる', () async {
    await flush();
    service.requests.single.completer.complete(_rows(60, 31));
    await container.read(provider.future);

    unawaited(container.read(provider.notifier).loadMore());
    await flush();
    final staleRequest = service.requests.last;
    expect(staleRequest.beforeId, 31);

    container.invalidate(provider);
    await flush();
    service.requests.last.completer.complete(_rows(90, 61));
    await container.read(provider.future);

    staleRequest.completer.complete(_rows(30, 1));
    await flush();

    expect(postIds(), [for (var id = 90; id >= 61; id--) id]);
    expect(container.read(provider).value!.isLoadingMore, isFalse);
  });

  test('1ページ目の取得中に届いた INSERT を取りこぼさない', () async {
    await flush();
    container.read(provider.notifier).handleInsert(_row(61));
    service.requests.single.completer.complete(_rows(60, 31));
    await container.read(provider.future);

    expect(postIds().first, 61);
    expect(postIds().length, 31);
  });

  test('自分の投稿の INSERT も先頭に足し、同じ ID は重複させない', () async {
    await flush();
    service.requests.single.completer.complete(_rows(60, 31));
    await container.read(provider.future);

    final notifier = container.read(provider.notifier)
      ..handleInsert(_row(61, userId: 'me'));
    expect(postIds().first, 61);

    notifier.handleInsert(_row(61, userId: 'me'));
    expect(postIds().where((id) => id == 61).length, 1);
  });

  test('追加読み込みの失敗を記録し、再試行で読み込み中に戻る', () async {
    await flush();
    service.requests.single.completer.complete(_rows(60, 31));
    await container.read(provider.future);

    final notifier = container.read(provider.notifier);
    unawaited(notifier.loadMore());
    await flush();
    service.requests.last.completer.completeError(Exception('offline'));
    await flush();

    var state = container.read(provider).value!;
    expect(state.isLoadingMore, isFalse);
    expect(state.loadMoreFailed, isTrue);
    expect(state.hasMore, isTrue);

    unawaited(notifier.loadMore());
    await flush();
    state = container.read(provider).value!;
    expect(state.isLoadingMore, isTrue);
    expect(state.loadMoreFailed, isFalse);
  });
}
