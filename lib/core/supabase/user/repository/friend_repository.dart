import 'package:food_gram_app/core/supabase/current_user_provider.dart';
import 'package:food_gram_app/core/supabase/user/friend_request.dart';
import 'package:food_gram_app/core/supabase/user/friend_result.dart';
import 'package:food_gram_app/core/supabase/user/services/friend_service.dart';
import 'package:logger/logger.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

part 'friend_repository.g.dart';

@Riverpod(keepAlive: true)
class FriendRepository extends _$FriendRepository {
  @override
  Future<void> build() async {}

  final logger = Logger();

  FriendService get _friendService => ref.read(friendServiceProvider.notifier);

  /// ローカル保存しているフレンドの user_id 一覧
  Future<List<String>> getFriendUserIds() async {
    try {
      return await _friendService.getFriendUserIds();
    } on Exception catch (e) {
      logger.e('Unexpected error fetching friend ids: $e');
      rethrow;
    }
  }

  Future<List<FriendRequest>> getIncomingFriendRequests() async {
    try {
      return await _friendService.getIncomingFriendRequests();
    } on PostgrestException catch (e) {
      logger.e('Failed to fetch incoming friend requests: ${e.message}');
      rethrow;
    }
  }

  /// friend_code からフレンド申請を送る
  Future<AddFriendResult> addFriendByCode(String rawCode) async {
    final currentUserId = ref.read(currentUserProvider);
    if (currentUserId == null) {
      return AddFriendResult.failed;
    }

    final code = _friendService.normalizeFriendCode(rawCode);
    if (code.isEmpty) {
      return AddFriendResult.emptyCode;
    }

    try {
      final found = await _friendService.findUserByFriendCode(rawCode);
      if (found == null) {
        return AddFriendResult.notFound;
      }

      final targetUserId = found['user_id'] as String?;
      if (targetUserId == null || targetUserId.isEmpty) {
        return AddFriendResult.notFound;
      }
      if (targetUserId == currentUserId) {
        return AddFriendResult.self;
      }

      final friendship = await _friendService.getFriendshipWith(targetUserId);
      if (friendship != null) {
        final status = friendship['status'] as String?;
        final requesterId = friendship['requester_id'] as String?;
        if (status == 'accepted') {
          return AddFriendResult.alreadyFriend;
        }
        if (status == 'pending') {
          return requesterId == currentUserId
              ? AddFriendResult.alreadyRequested
              : AddFriendResult.incomingRequest;
        }
        if (status == 'declined') {
          if (requesterId == currentUserId) {
            await _friendService.resendFriendRequest(
              friendship['id'] as String,
            );
          } else {
            await _friendService.restartFriendRequestAsRequester(
              targetUserId: targetUserId,
            );
          }
          return AddFriendResult.success;
        }
        return AddFriendResult.failed;
      }

      await _friendService.createFriendRequest(targetUserId);
      return AddFriendResult.success;
    } on PostgrestException catch (e) {
      logger.e('Failed to add friend: ${e.message}');
      return AddFriendResult.failed;
    } on Exception catch (e) {
      logger.e('Unexpected error adding friend: $e');
      return AddFriendResult.failed;
    }
  }

  Future<bool> respondToFriendRequest({
    required String requestId,
    required bool accept,
  }) async {
    try {
      return await _friendService.respondToFriendRequest(
        requestId: requestId,
        accept: accept,
      );
    } on PostgrestException catch (e) {
      logger.e('Failed to respond to friend request: ${e.message}');
      return false;
    } on Exception catch (e) {
      logger.e('Unexpected error responding to friend request: $e');
      return false;
    }
  }
}
