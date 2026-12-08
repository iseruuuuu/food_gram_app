import 'package:food_gram_app/core/model/posts.dart';
import 'package:freezed_annotation/freezed_annotation.dart';

part 'timeline_posts_state.freezed.dart';

@freezed
abstract class TimelinePostsState with _$TimelinePostsState {
  const factory TimelinePostsState({
    @Default([]) List<Posts> posts,
    @Default(false) bool hasMore,
    @Default(false) bool isLoadingMore,
  }) = _TimelinePostsState;
}
