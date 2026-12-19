import '../../auth/data/auth_models.dart';

class MessageReceiptModel {
  const MessageReceiptModel({
    required this.messageId,
    required this.userId,
    this.deliveredAt,
    this.readAt,
  });

  final String messageId;
  final String userId;
  final DateTime? deliveredAt;
  final DateTime? readAt;

  factory MessageReceiptModel.fromJson(Map<String, dynamic> json) {
    return MessageReceiptModel(
      messageId: json['messageId'] as String,
      userId: json['userId'] as String,
      deliveredAt: json['deliveredAt'] != null
          ? DateTime.tryParse(json['deliveredAt'] as String)
          : null,
      readAt: json['readAt'] != null
          ? DateTime.tryParse(json['readAt'] as String)
          : null,
    );
  }
}

class ReplyPreviewModel {
  const ReplyPreviewModel({
    required this.id,
    required this.senderId,
    required this.type,
    required this.ciphertext,
    this.nonce,
    this.deletedForEveryoneAt,
    this.decryptedText,
  });

  final String id;
  final String senderId;
  final String type;
  final String ciphertext;
  final String? nonce;
  final DateTime? deletedForEveryoneAt;
  final String? decryptedText;

  factory ReplyPreviewModel.fromJson(Map<String, dynamic> json) {
    return ReplyPreviewModel(
      id: json['id'] as String,
      senderId: json['senderId'] as String,
      type: json['type'] as String,
      ciphertext: (json['ciphertext'] as String?) ?? '',
      nonce: json['nonce'] as String?,
      deletedForEveryoneAt: json['deletedForEveryoneAt'] != null
          ? DateTime.tryParse(json['deletedForEveryoneAt'] as String)
          : null,
    );
  }
}

class MediaAttachmentModel {
  const MediaAttachmentModel({
    required this.id,
    required this.mimeType,
    required this.sizeBytes,
    this.width,
    this.height,
    this.durationMs,
  });

  final String id;
  final String mimeType;
  final int sizeBytes;
  final int? width;
  final int? height;
  final int? durationMs;

  bool get isVideo => mimeType.startsWith('video/');

  factory MediaAttachmentModel.fromJson(Map<String, dynamic> json) {
    final sizeRaw = json['sizeBytes'];
    return MediaAttachmentModel(
      id: json['id'] as String,
      mimeType: (json['mimeType'] as String?) ?? 'application/octet-stream',
      sizeBytes: sizeRaw is int ? sizeRaw : int.tryParse(sizeRaw?.toString() ?? '0') ?? 0,
      width: json['width'] as int?,
      height: json['height'] as int?,
      durationMs: json['durationMs'] as int?,
    );
  }
}

class MessageModel {
  const MessageModel({
    required this.id,
    required this.conversationId,
    required this.senderId,
    required this.clientMsgId,
    required this.type,
    required this.ciphertext,
    this.nonce,
    this.ephemeralPubKey,
    this.replyToId,
    this.replyTo,
    this.deletedForEveryoneAt,
    required this.createdAt,
    this.receipts = const [],
    this.attachments = const [],
    this.decryptedText,
  });

  final String id;
  final String conversationId;
  final String senderId;
  final String clientMsgId;
  final String type;
  final String ciphertext;
  final String? nonce;
  final String? ephemeralPubKey;
  final String? replyToId;
  final ReplyPreviewModel? replyTo;
  final DateTime? deletedForEveryoneAt;
  final DateTime createdAt;
  final List<MessageReceiptModel> receipts;
  final List<MediaAttachmentModel> attachments;
  final String? decryptedText;

  bool get isDeletedForEveryone => deletedForEveryoneAt != null;
  bool get isDelivered => receipts.any((r) => r.deliveredAt != null);
  bool get isRead => receipts.any((r) => r.readAt != null);

  MessageModel copyWith({
    String? decryptedText,
    DateTime? deletedForEveryoneAt,
    List<MessageReceiptModel>? receipts,
    List<MediaAttachmentModel>? attachments,
    ReplyPreviewModel? replyTo,
  }) {
    return MessageModel(
      id: id,
      conversationId: conversationId,
      senderId: senderId,
      clientMsgId: clientMsgId,
      type: type,
      ciphertext: deletedForEveryoneAt != null ? '' : ciphertext,
      nonce: nonce,
      ephemeralPubKey: ephemeralPubKey,
      replyToId: replyToId,
      replyTo: replyTo ?? this.replyTo,
      deletedForEveryoneAt: deletedForEveryoneAt ?? this.deletedForEveryoneAt,
      createdAt: createdAt,
      receipts: receipts ?? this.receipts,
      attachments: attachments ?? this.attachments,
      decryptedText: decryptedText ?? this.decryptedText,
    );
  }

  factory MessageModel.fromJson(Map<String, dynamic> json) {
    return MessageModel(
      id: json['id'] as String,
      conversationId: json['conversationId'] as String,
      senderId: json['senderId'] as String,
      clientMsgId: (json['clientMsgId'] as String?) ?? (json['id'] as String),
      type: (json['type'] as String?) ?? 'TEXT',
      ciphertext: (json['ciphertext'] as String?) ?? '',
      nonce: json['nonce'] as String?,
      ephemeralPubKey: json['ephemeralPubKey'] as String?,
      replyToId: json['replyToId'] as String?,
      replyTo: json['replyTo'] != null
          ? ReplyPreviewModel.fromJson(json['replyTo'] as Map<String, dynamic>)
          : null,
      deletedForEveryoneAt: json['deletedForEveryoneAt'] != null
          ? DateTime.tryParse(json['deletedForEveryoneAt'] as String)
          : null,
      createdAt: DateTime.parse(json['createdAt'] as String),
      receipts: (json['receipts'] as List<dynamic>? ?? const [])
          .map((e) => MessageReceiptModel.fromJson(e as Map<String, dynamic>))
          .toList(),
      attachments: (json['attachments'] as List<dynamic>? ?? const [])
          .map((e) => MediaAttachmentModel.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}

class ConversationModel {
  const ConversationModel({
    required this.id,
    required this.type,
    required this.unreadCount,
    this.lastMessageAt,
    this.peer,
    this.lastMessagePreview,
    this.lastMessageSenderId,
  });

  final String id;
  final String type;
  final int unreadCount;
  final DateTime? lastMessageAt;
  final UserProfileModel? peer;
  final String? lastMessagePreview;
  final String? lastMessageSenderId;

  ConversationModel copyWith({
    int? unreadCount,
    DateTime? lastMessageAt,
    UserProfileModel? peer,
    String? lastMessagePreview,
    String? lastMessageSenderId,
  }) {
    return ConversationModel(
      id: id,
      type: type,
      unreadCount: unreadCount ?? this.unreadCount,
      lastMessageAt: lastMessageAt ?? this.lastMessageAt,
      peer: peer ?? this.peer,
      lastMessagePreview: lastMessagePreview ?? this.lastMessagePreview,
      lastMessageSenderId: lastMessageSenderId ?? this.lastMessageSenderId,
    );
  }

  factory ConversationModel.fromJson(Map<String, dynamic> json) {
    return ConversationModel(
      id: json['id'] as String,
      type: (json['type'] as String?) ?? 'DIRECT',
      unreadCount: (json['unreadCount'] as int?) ?? 0,
      lastMessageAt: json['lastMessageAt'] != null
          ? DateTime.tryParse(json['lastMessageAt'] as String)
          : null,
      peer: json['peer'] != null
          ? UserProfileModel.fromJson(json['peer'] as Map<String, dynamic>)
          : null,
    );
  }
}
