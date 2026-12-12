import 'package:food_gram_app/core/supabase/user/friend_request.dart';

class FriendAddState {
  const FriendAddState({
    this.myFriendCode = '',
    this.isLoadingCode = true,
    this.incomingRequests = const [],
    this.isLoadingRequests = true,
    this.hasRequestLoadError = false,
    this.processingRequestIds = const {},
  });

  final String myFriendCode;
  final bool isLoadingCode;
  final List<FriendRequest> incomingRequests;
  final bool isLoadingRequests;
  final bool hasRequestLoadError;
  final Set<String> processingRequestIds;

  FriendAddState copyWith({
    String? myFriendCode,
    bool? isLoadingCode,
    List<FriendRequest>? incomingRequests,
    bool? isLoadingRequests,
    bool? hasRequestLoadError,
    Set<String>? processingRequestIds,
  }) {
    return FriendAddState(
      myFriendCode: myFriendCode ?? this.myFriendCode,
      isLoadingCode: isLoadingCode ?? this.isLoadingCode,
      incomingRequests: incomingRequests ?? this.incomingRequests,
      isLoadingRequests: isLoadingRequests ?? this.isLoadingRequests,
      hasRequestLoadError: hasRequestLoadError ?? this.hasRequestLoadError,
      processingRequestIds: processingRequestIds ?? this.processingRequestIds,
    );
  }
}
