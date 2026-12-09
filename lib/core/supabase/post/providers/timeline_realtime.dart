import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:food_gram_app/core/supabase/current_user_provider.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

part 'timeline_realtime.g.dart';

/// タイムライン用の `posts` の INSERT / DELETE 購読。
abstract interface class TimelineRealtime {
  /// [onSubscribed] は購読が有効になるたびに呼ばれる（再接続後の rejoin も含む）。
  /// 戻り値を呼ぶと購読をやめる。
  VoidCallback listen({
    required String topic,
    required void Function(Map<String, dynamic> record) onInsert,
    required void Function(Map<String, dynamic> oldRecord) onDelete,
    required VoidCallback onSubscribed,
  });
}

class SupabaseTimelineRealtime implements TimelineRealtime {
  SupabaseTimelineRealtime(this._client);

  final SupabaseClient _client;

  @override
  VoidCallback listen({
    required String topic,
    required void Function(Map<String, dynamic> record) onInsert,
    required void Function(Map<String, dynamic> oldRecord) onDelete,
    required VoidCallback onSubscribed,
  }) {
    final channel = _client
        .channel(topic)
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'posts',
          callback: (payload) => onInsert(payload.newRecord),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.delete,
          schema: 'public',
          table: 'posts',
          callback: (payload) => onDelete(payload.oldRecord),
        )
        .subscribe((status, [error]) {
          if (status == RealtimeSubscribeStatus.subscribed) {
            onSubscribed();
          }
        });
    return () => unawaited(_client.removeChannel(channel));
  }
}

@Riverpod(keepAlive: true)
TimelineRealtime timelineRealtime(Ref ref) {
  return SupabaseTimelineRealtime(ref.read(supabaseProvider));
}
