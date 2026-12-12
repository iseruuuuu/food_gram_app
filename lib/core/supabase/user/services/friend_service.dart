import 'package:food_gram_app/core/local/shared_preference.dart';
import 'package:food_gram_app/core/supabase/current_user_provider.dart';
import 'package:food_gram_app/core/supabase/user/friend_request.dart';
import 'package:logger/logger.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

part 'friend_service.g.dart';

@Riverpod(keepAlive: true)
class FriendService extends _$FriendService {
  final logger = Logger();

  String get _currentUserId {
    final userId = ref.read(currentUserProvider);
    if (userId == null) {
      throw Exception('User is not logged in');
    }
    return userId;
  }

  SupabaseClient get _supabase => ref.read(supabaseProvider);

  @override
  Future<void> build() async {
    await Preference().removeLegacyFriendLists();
  }

  /// 入力コードを trim + 大文字化する（DB の friend_code 形式に合わせる）
  String normalizeFriendCode(String raw) => raw.trim().toUpperCase();

  /// 現在アカウントに紐づくフレンドの user_id 一覧
  Future<List<String>> getFriendUserIds() async {
    final userId = _currentUserId;
    final rows = await _supabase
        .from('friendships')
        .select('requester_id, addressee_id')
        .eq('status', 'accepted')
        .or('requester_id.eq.$userId,addressee_id.eq.$userId');
    return rows
        .map((row) {
          final requesterId = row['requester_id'] as String;
          final addresseeId = row['addressee_id'] as String;
          return requesterId == userId ? addresseeId : requesterId;
        })
        .where((id) => id.isNotEmpty && id != userId)
        .toSet()
        .toList(growable: false);
  }

  /// friend_code からユーザー行を1件取得（なければ null）。
  /// [rawCode] を渡し、正規化ヒットしなければ trim のみの互換フォールバックを試す。
  Future<Map<String, dynamic>?> findUserByFriendCode(String rawCode) async {
    final normalized = normalizeFriendCode(rawCode);
    if (normalized.isEmpty) {
      return null;
    }
    final byNormalized = await _lookupByFriendCode(normalized);
    if (byNormalized != null) {
      return byNormalized;
    }
    final trimmed = rawCode.trim();
    if (trimmed.isEmpty || trimmed == normalized) {
      return null;
    }
    return _lookupByFriendCode(trimmed);
  }

  Future<Map<String, dynamic>?> getFriendshipWith(String targetUserId) async {
    final userId = _currentUserId;
    final row = await _supabase
        .from('friendships')
        .select('id, requester_id, addressee_id, status')
        .or(
          'and(requester_id.eq.$userId,addressee_id.eq.$targetUserId),'
          'and(requester_id.eq.$targetUserId,addressee_id.eq.$userId)',
        )
        .maybeSingle();
    return row == null ? null : Map<String, dynamic>.from(row);
  }

  Future<void> createFriendRequest(String targetUserId) async {
    await _supabase.from('friendships').insert({
      'requester_id': _currentUserId,
      'addressee_id': targetUserId,
      'status': 'pending',
    });
  }

  Future<void> resendFriendRequest(String friendshipId) async {
    final rows = await _supabase
        .from('friendships')
        .update({'status': 'pending'})
        .eq('id', friendshipId)
        .eq('requester_id', _currentUserId)
        .eq('status', 'declined')
        .select('id');
    if (rows.length != 1) {
      throw StateError('Failed to resend declined friendship');
    }
  }

  /// 拒否した側が、自分が申請者になる形で再申請する。
  ///
  /// 役割入れ替えは RLS の列更新制限を超えるため、security definer RPC を使う。
  Future<void> restartFriendRequestAsRequester({
    required String targetUserId,
  }) async {
    await _supabase.rpc<void>(
      'restart_declined_friend_request',
      params: {'target_user_id': targetUserId},
    );
  }

  Future<List<FriendRequest>> getIncomingFriendRequests() async {
    final rows = await _supabase
        .from('friendships')
        .select('id, requester_id, created_at')
        .eq('addressee_id', _currentUserId)
        .eq('status', 'pending')
        .order('created_at', ascending: false);
    if (rows.isEmpty) {
      return const [];
    }

    final requesterIds = rows
        .map((row) => row['requester_id'] as String)
        .toSet()
        .toList(growable: false);
    final userRows = await _supabase
        .from('users')
        .select('user_id, name, image, updated_at')
        .inFilter('user_id', requesterIds)
        .order('updated_at', ascending: false);
    final profiles = <String, Map<String, dynamic>>{};
    for (final row in userRows) {
      final userId = row['user_id'] as String?;
      if (userId != null) {
        profiles.putIfAbsent(userId, () => Map<String, dynamic>.from(row));
      }
    }

    return rows
        .map((row) {
          final requesterId = row['requester_id'] as String;
          final profile = profiles[requesterId];
          return FriendRequest(
            id: row['id'] as String,
            requesterId: requesterId,
            name: profile?['name'] as String? ?? '',
            image: profile?['image'] as String? ?? 'assets/icon/icon1.png',
            createdAt: DateTime.parse(row['created_at'] as String),
          );
        })
        .toList(growable: false);
  }

  Future<bool> respondToFriendRequest({
    required String requestId,
    required bool accept,
  }) async {
    final rows = await _supabase
        .from('friendships')
        .update({'status': accept ? 'accepted' : 'declined'})
        .eq('id', requestId)
        .eq('addressee_id', _currentUserId)
        .eq('status', 'pending')
        .select('id');
    return rows.length == 1;
  }

  Future<Map<String, dynamic>?> _lookupByFriendCode(String code) async {
    final rows = await _supabase
        .from('users')
        .select()
        .eq('friend_code', code)
        .order('updated_at', ascending: false)
        .limit(2);
    if (rows.isEmpty) {
      return null;
    }
    if (rows.length > 1) {
      logger.w('Duplicate friend_code values exist for "$code"');
    }
    return Map<String, dynamic>.from(rows.first as Map);
  }
}
