/// 受信したフレンド申請の表示用モデル。
class FriendRequest {
  const FriendRequest({
    required this.id,
    required this.requesterId,
    required this.name,
    required this.image,
    required this.createdAt,
  });

  final String id;
  final String requesterId;
  final String name;
  final String image;
  final DateTime createdAt;
}
