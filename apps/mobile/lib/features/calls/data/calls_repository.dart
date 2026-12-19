import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/network/api_client.dart';
import '../../auth/data/auth_models.dart';

class CallHistoryModel {
  const CallHistoryModel({
    required this.id,
    required this.conversationId,
    required this.direction,
    required this.status,
    required this.startedAt,
    required this.durationSeconds,
    this.peer,
  });

  final String id;
  final String conversationId;
  final String direction;
  final String status;
  final DateTime startedAt;
  final int durationSeconds;
  final UserProfileModel? peer;

  bool get isMissed => status == 'MISSED';

  factory CallHistoryModel.fromJson(Map<String, dynamic> json) {
    return CallHistoryModel(
      id: json['id'] as String,
      conversationId: json['conversationId'] as String,
      direction: json['direction'] as String,
      status: json['status'] as String,
      startedAt: DateTime.parse(json['startedAt'] as String),
      durationSeconds: (json['durationSeconds'] as int?) ?? 0,
      peer: json['peer'] != null
          ? UserProfileModel.fromJson(json['peer'] as Map<String, dynamic>)
          : null,
    );
  }
}

class CallsRepository {
  CallsRepository(this._client);

  final ApiClient _client;

  Future<List<Map<String, dynamic>>> getIceServers() async {
    try {
      final res = await _client.dio.get<Map<String, dynamic>>('/calls/ice-servers');
      return (res.data!['iceServers'] as List<dynamic>)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }

  Future<List<CallHistoryModel>> getHistory() async {
    try {
      final res = await _client.dio.get<List<dynamic>>('/calls/history');
      return res.data!
          .map((e) => CallHistoryModel.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (e) {
      throw ApiClient.parseError(e);
    }
  }
}

final callsRepositoryProvider = Provider<CallsRepository>((ref) {
  return CallsRepository(ref.watch(apiClientProvider));
});
