import 'package:food_gram_app/core/model/posts.dart';
import 'package:freezed_annotation/freezed_annotation.dart';

part 'timeline_posts_state.freezed.dart';

@freezed
abstract class TimelinePostsState with _$TimelinePostsState {
  const factory TimelinePostsState({
    @Default([]) List<Posts> posts,
    @Default(false) bool hasMore,
    @Default(false) bool isLoadingMore,

    /// 直前の追加読み込みが失敗した。再試行されるまで自動では読みにいかない。
    @Default(false) bool loadMoreFailed,
  }) = _TimelinePostsState;
}
