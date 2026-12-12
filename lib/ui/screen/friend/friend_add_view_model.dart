import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:food_gram_app/core/analytics/analytics_event.dart';
import 'package:food_gram_app/core/analytics/firebase_analytics_service.dart';
import 'package:food_gram_app/core/model/result.dart';
import 'package:food_gram_app/core/supabase/post/providers/timeline_posts_provider.dart';
import 'package:food_gram_app/core/supabase/user/friend_result.dart';
import 'package:food_gram_app/core/supabase/user/providers/friend_user_ids_provider.dart';
import 'package:food_gram_app/core/supabase/user/repository/friend_repository.dart';
import 'package:food_gram_app/core/supabase/user/repository/user_repository.dart';
import 'package:food_gram_app/core/utils/helpers/snack_bar_helper.dart';
import 'package:food_gram_app/core/utils/provider/loading.dart';
import 'package:food_gram_app/gen/strings.g.dart';
import 'package:food_gram_app/ui/screen/friend/friend_add_state.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'friend_add_view_model.g.dart';

@riverpod
class FriendAddViewModel extends _$FriendAddViewModel {
  Future<void> _requestsOpChain = Future<void>.value();

  @override
  FriendAddState build({
    FriendAddState initState = const FriendAddState(),
  }) {
    _loadMyFriendCode();
    unawaited(refreshIncomingRequests());
    return initState;
  }

  Loading get _loading => ref.read(loadingProvider.notifier);

  Future<T> _runSerializedRequestsOp<T>(Future<T> Function() action) {
    final previous = _requestsOpChain;
    final completer = Completer<void>();
    _requestsOpChain = previous
        .catchError((_) {})
        .then((_) => completer.future);
    return previous.catchError((_) {}).then((_) async {
      try {
        return await action();
      } finally {
        completer.complete();
      }
    });
  }

  void _logAddFailed() {
    ref
        .read(firebaseAnalyticsServiceProvider)
        .logEventUnawaited(
          name: AnalyticsEvent.friendAddFailed,
        );
  }

  Future<void> _loadMyFriendCode() async {
    final result = await ref
        .read(userRepositoryProvider.notifier)
        .getCurrentUser();
    if (!ref.mounted) {
      return;
    }
    result.when(
      success: (user) {
        state = state.copyWith(
          myFriendCode: user.friendCode,
          isLoadingCode: false,
        );
      },
      failure: (_) {
        state = state.copyWith(isLoadingCode: false);
      },
    );
  }

  Future<void> _loadIncomingRequests() async {
    try {
      final requests = await ref
          .read(friendRepositoryProvider.notifier)
          .getIncomingFriendRequests();
      if (!ref.mounted) {
        return;
      }
      state = state.copyWith(
        incomingRequests: requests,
        isLoadingRequests: false,
        hasRequestLoadError: false,
      );
    } on Exception {
      if (!ref.mounted) {
        return;
      }
      state = state.copyWith(
        isLoadingRequests: false,
        hasRequestLoadError: true,
      );
    }
  }

  Future<void> refreshIncomingRequests() {
    return _runSerializedRequestsOp(() async {
      if (ref.mounted) {
        state = state.copyWith(isLoadingRequests: true);
      }
      await _loadIncomingRequests();
    });
  }

  /// フレンド申請を送る。成功時 true。
  Future<bool> addFriend(BuildContext context, String rawCode) async {
    final t = Translations.of(context);
    _loading.state = true;
    final result = await ref
        .read(friendRepositoryProvider.notifier)
        .addFriendByCode(rawCode);
    _loading.state = false;
    if (!context.mounted) {
      return result == AddFriendResult.success;
    }
    switch (result) {
      case AddFriendResult.success:
        ref
            .read(firebaseAnalyticsServiceProvider)
            .logEventUnawaited(
              name: AnalyticsEvent.friendAddSuccess,
            );
        SnackBarHelper().openSuccessSnackBar(
          context,
          t.friend.requestSent,
          '',
        );
        return true;
      case AddFriendResult.notFound:
        _logAddFailed();
        SnackBarHelper().openErrorSnackBar(context, t.friend.notFound, '');
      case AddFriendResult.self:
        _logAddFailed();
        SnackBarHelper().openErrorSnackBar(context, t.friend.cannotAddSelf, '');
      case AddFriendResult.alreadyFriend:
        _logAddFailed();
        SnackBarHelper().openErrorSnackBar(context, t.friend.alreadyFriend, '');
      case AddFriendResult.alreadyRequested:
        SnackBarHelper().openErrorSnackBar(
          context,
          t.friend.alreadyRequested,
          '',
        );
      case AddFriendResult.incomingRequest:
        SnackBarHelper().openErrorSnackBar(
          context,
          t.friend.incomingRequestExists,
          '',
        );
      case AddFriendResult.emptyCode:
        SnackBarHelper().openErrorSnackBar(context, t.friend.emptyCode, '');
      case AddFriendResult.failed:
        _logAddFailed();
        SnackBarHelper().openErrorSnackBar(context, t.friend.addFailed, '');
    }
    return false;
  }

  Future<void> respondToRequest(
    BuildContext context, {
    required String requestId,
    required bool accept,
  }) async {
    final t = Translations.of(context);
    final container = ProviderScope.containerOf(context, listen: false);
    await _runSerializedRequestsOp(() async {
      if (!ref.mounted) {
        return;
      }
      if (state.processingRequestIds.contains(requestId)) {
        return;
      }
      if (!state.incomingRequests.any((request) => request.id == requestId)) {
        return;
      }
      state = state.copyWith(
        processingRequestIds: {...state.processingRequestIds, requestId},
      );

      final success = await ref
          .read(friendRepositoryProvider.notifier)
          .respondToFriendRequest(requestId: requestId, accept: accept);

      if (success && accept) {
        container.invalidate(friendUserIdsProvider);
        try {
          await container.read(friendUserIdsProvider.future);
        } on Exception {
          // 承認自体は完了済み。次の画面表示・更新時にも再取得される。
        }
        container.invalidate(timelinePostsProvider(friendsOnly: true));
      }

      if (ref.mounted) {
        if (success) {
          state = state.copyWith(
            incomingRequests: state.incomingRequests
                .where((request) => request.id != requestId)
                .toList(growable: false),
          );
        }
        final processingIds = {...state.processingRequestIds}
          ..remove(requestId);
        state = state.copyWith(processingRequestIds: processingIds);
      }

      if (!context.mounted) {
        return;
      }
      if (success) {
        SnackBarHelper().openSuccessSnackBar(
          context,
          accept ? t.friend.requestAccepted : t.friend.requestDeclined,
          '',
        );
      } else {
        SnackBarHelper().openErrorSnackBar(
          context,
          t.friend.responseFailed,
          '',
        );
      }
    });
  }
}
