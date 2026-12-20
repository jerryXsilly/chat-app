import 'dart:convert';
import '../../auth/data/auth_models.dart';

/// Content of a FILE message. It is stored as JSON inside the end-to-end
/// encrypted message text, so the server never sees file names or types.
class FileMessageInfo {
  const FileMessageInfo({
    required this.name,
    required this.mimeType,
    required this.sizeBytes,
    this.caption,
  });

  static const _marker = 'vela-file';

  final String name;
  final String mimeType;
  final int sizeBytes;
  final String? caption;

  String encode() => jsonEncode({
        't': _marker,
        'v': 1,
        'name': name,
        'mime': mimeType,
        'size': sizeBytes,
        if (caption != null && caption!.isNotEmpty) 'caption': caption,
      });

  static FileMessageInfo? tryParse(String? text) {
    if (text == null || !text.startsWith('{')) return null;
    try {
      final data = jsonDecode(text);
      if (data is! Map || data['t'] != _marker) return null;
      final name = data['name'];
      if (name is! String || name.isEmpty) return null;
      final mime = data['mime'];
      final size = data['size'];
      final caption = data['caption'];
      return FileMessageInfo(
        name: name.length > 200 ? name.substring(0, 200) : name,
        mimeType: mime is String && mime.contains('/') && mime.length < 128 ? mime : 'application/octet-stream',
        sizeBytes: size is num ? size.toInt() : 0,
        caption: caption is String && caption.isNotEmpty ? caption : null,
      );
    } catch (_) {
      return null;
    }
  }

  String get readableSize => formatBytes(sizeBytes);
}

String formatBytes(int bytes) {
  if (bytes <= 0) return '';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

/// Placeholder captions older clients stored for media without a caption.
const _mediaPlaceholders = {'[Photo]', '[Video]'};

/// One-line summary of a message for the chat list and notifications.
String messagePreview({required String type, required String? text, bool deleted = false}) {
  if (deleted) return 'This message was deleted';
  final clean = (text ?? '').trim();
  switch (type) {
    case 'IMAGE':
      return clean.isEmpty || _mediaPlaceholders.contains(clean) || clean.startsWith('[') ? 'Photo' : 'Photo: $clean';
    case 'VIDEO':
      return clean.isEmpty || _mediaPlaceholders.contains(clean) || clean.startsWith('[') ? 'Video' : 'Video: $clean';
    case 'FILE':
      final info = FileMessageInfo.tryParse(text);
      return info == null ? 'File' : 'File: ${info.name}';
    default:
      return clean;
  }
}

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

  /// Name, type and size of a FILE message (null for other types).
  FileMessageInfo? get fileInfo => type == 'FILE' ? FileMessageInfo.tryParse(decryptedText) : null;

  /// Text shown inside the bubble (captions only for media and files).
  String get displayText {
    if (isDeletedForEveryone) return 'This message was deleted';
    final text = decryptedText ?? '';
    if (type == 'FILE') return fileInfo?.caption ?? (fileInfo == null ? text : '');
    if ((type == 'IMAGE' || type == 'VIDEO') && _mediaPlaceholders.contains(text.trim())) return '';
    return text;
  }

  String get preview => messagePreview(type: type, text: decryptedText, deleted: isDeletedForEveryone);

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
    this.blocked = false,
    this.blockedByMe = false,
  });

  final String id;
  final String type;
  final int unreadCount;
  final DateTime? lastMessageAt;
  final UserProfileModel? peer;
  final String? lastMessagePreview;
  final String? lastMessageSenderId;

  /// Either side blocked the other (only known from the conversation detail).
  final bool blocked;
  final bool blockedByMe;

  ConversationModel copyWith({
    int? unreadCount,
    DateTime? lastMessageAt,
    UserProfileModel? peer,
    String? lastMessagePreview,
    String? lastMessageSenderId,
    bool? blocked,
    bool? blockedByMe,
  }) {
    return ConversationModel(
      id: id,
      type: type,
      unreadCount: unreadCount ?? this.unreadCount,
      lastMessageAt: lastMessageAt ?? this.lastMessageAt,
      peer: peer ?? this.peer,
      lastMessagePreview: lastMessagePreview ?? this.lastMessagePreview,
      lastMessageSenderId: lastMessageSenderId ?? this.lastMessageSenderId,
      blocked: blocked ?? this.blocked,
      blockedByMe: blockedByMe ?? this.blockedByMe,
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
      blocked: (json['blocked'] as bool?) ?? false,
      blockedByMe: (json['blockedByMe'] as bool?) ?? false,
    );
  }
}
