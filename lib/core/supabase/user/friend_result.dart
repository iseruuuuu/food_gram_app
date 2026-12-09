/// フレンド追加の結果。UI 側で i18n にマッピングする。
enum AddFriendResult {
  success,
  notFound,
  self,
  alreadyFriend,
  alreadyRequested,
  incomingRequest,
  emptyCode,
  failed,
}
