import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/network/api_client.dart';
import 'chat_models.dart';

class ChatRepository {
  ChatRepository(this._client);

  final ApiClient _client;

  Future<List<Map<String, dynamic>>> fetchConversationsRaw() async {
    try {
      final res = await _client.dio.get<List<dynamic>>('/conversations');
      return res.data!.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  /// One conversation with the peer's current profile and block state.
  Future<ConversationModel> fetchConversation(String conversationId) async {
    try {
      final res = await _client.dio.get<Map<String, dynamic>>('/conversations/$conversationId');
      return ConversationModel.fromJson(res.data!);
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  Future<ConversationModel> openDirectConversation(String targetUserId) async {
    try {
      final res = await _client.dio.post<Map<String, dynamic>>(
        '/conversations/direct',
        data: {'targetUserId': targetUserId},
      );
      return ConversationModel.fromJson(res.data!);
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  Future<({List<MessageModel> items, String? nextCursor})> fetchMessages(
    String conversationId, {
    String? cursor,
  }) async {
    try {
      final res = await _client.dio.get<Map<String, dynamic>>(
        '/conversations/$conversationId/messages',
        queryParameters: {
          if (cursor != null) 'cursor': cursor,
          'limit': 40,
        },
      );
      final items = (res.data!['items'] as List<dynamic>)
          .map((e) => MessageModel.fromJson(e as Map<String, dynamic>))
          .toList();
      return (items: items, nextCursor: res.data!['nextCursor'] as String?);
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  Future<MessageModel> sendMessageRest({
    required String conversationId,
    required String clientMsgId,
    required String type,
    required String ciphertext,
    String? nonce,
    String? ephemeralPubKey,
    String? replyToId,
    List<String>? attachmentIds,
  }) async {
    try {
      final res = await _client.dio.post<Map<String, dynamic>>(
        '/messages',
        data: {
          'conversationId': conversationId,
          'clientMsgId': clientMsgId,
          'type': type,
          'ciphertext': ciphertext,
          if (nonce != null) 'nonce': nonce,
          if (ephemeralPubKey != null) 'ephemeralPubKey': ephemeralPubKey,
          if (replyToId != null) 'replyToId': replyToId,
          if (attachmentIds != null) 'attachmentIds': attachmentIds,
        },
      );
      return MessageModel.fromJson(res.data!);
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  Future<void> markConversationRead(String conversationId) async {
    try {
      await _client.dio.post<void>('/conversations/$conversationId/read');
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  Future<void> deleteMessage(String messageId, {required String scope}) async {
    try {
      await _client.dio.delete<void>(
        '/messages/$messageId',
        queryParameters: {'scope': scope},
      );
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }
}

final chatRepositoryProvider = Provider<ChatRepository>((ref) {
  return ChatRepository(ref.watch(apiClientProvider));
});
