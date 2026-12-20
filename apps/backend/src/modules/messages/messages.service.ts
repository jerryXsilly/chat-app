import {
  BadRequestException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { messageInclude, messageView } from './message-view';
import { AccountStatus, MessageType } from '@prisma/client';
import { PrismaService } from '../../prisma/prisma.service';
import { ConversationsService } from '../conversations/conversations.service';
import { SendMessageDto } from './dto/message.dto';
import { publishMessagesDelivered } from '../realtime/realtime-events';
import { MediaService } from '../media/media.service';

@Injectable()
export class MessagesService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly conversationsService: ConversationsService,
    private readonly media: MediaService,
  ) {}

  async sendMessage(senderId: string, dto: SendMessageDto) {
    await this.conversationsService.assertParticipant(dto.conversationId, senderId);

    const existing = await this.prisma.message.findUnique({
      where: {
        senderId_clientMsgId: {
          senderId,
          clientMsgId: dto.clientMsgId,
        },
      },
      include: messageInclude,
    });
    if (existing) {
      if(existing.conversationId!==dto.conversationId)throw new BadRequestException('Message ID already used');
      const participants = await this.prisma.conversationParticipant.findMany({
        where: { conversationId: dto.conversationId },
        select: { userId: true },
      });
      return {
        message: messageView(existing,senderId),
        participantIds: participants.map((p) => p.userId),
        deduplicated: true,
      };
    }

    const participants = await this.prisma.conversationParticipant.findMany({
      where: { conversationId: dto.conversationId },
      select: { userId: true },
    });
    const peerIds = participants.map((p) => p.userId).filter((id) => id !== senderId);

    for (const peerId of peerIds) {
      await this.conversationsService.ensureNotBlocked(senderId, peerId);
    }
    const inactivePeers = await this.prisma.user.count({
      where: { id: { in: peerIds }, status: { not: AccountStatus.ACTIVE } },
    });
    if (inactivePeers) throw new ForbiddenException('This account no longer exists');

    if (dto.replyToId) {
      const replyTarget = await this.prisma.message.findFirst({
        where: { id: dto.replyToId, conversationId: dto.conversationId },
      });
      if (!replyTarget) {
        throw new BadRequestException('Reply target message not found in conversation');
      }
    }

    if (dto.type === MessageType.SYSTEM) throw new BadRequestException('Invalid message type');
    const hasMedia = dto.type === MessageType.IMAGE || dto.type === MessageType.VIDEO || dto.type === MessageType.FILE;
    if (hasMedia) {
      if(dto.attachmentIds?.length!==1) throw new BadRequestException('Media requires an uploaded attachment');
    } else if(dto.attachmentIds?.length) throw new BadRequestException('Invalid attachment type');
    // Files are uploaded as opaque encrypted blobs; their real name and type
    // travel only inside the end-to-end encrypted message text.
    const mimeFilter =
      dto.type === MessageType.FILE
        ? { equals: 'application/octet-stream' }
        : { startsWith: dto.type === MessageType.VIDEO ? 'video/' : 'image/' };
    const message = await this.prisma.$transaction(async (tx) => {
      const created = await tx.message.create({
        data: {
          conversationId: dto.conversationId,
          senderId,
          clientMsgId: dto.clientMsgId,
          type: dto.type ?? MessageType.TEXT,
          ciphertext: dto.ciphertext,
          nonce: dto.nonce ?? null,
          ephemeralPubKey: dto.ephemeralPubKey ?? null,
          replyToId: dto.replyToId ?? null,
          receipts: {
            create: peerIds.map((peerId) => ({ userId: peerId })),
          },
        },
        include: messageInclude,
      });

      if (dto.attachmentIds && dto.attachmentIds.length > 0) {
        const attached=await tx.mediaAttachment.updateMany({
          where: {
            id: { in: dto.attachmentIds },
            uploaderId: senderId, messageId:null, status:'READY',objectKey:{startsWith:'chat-media/'+dto.conversationId+'/'},mimeType:mimeFilter,
          },
          data: { messageId: created.id },
        });
        if(attached.count!==dto.attachmentIds.length)throw new BadRequestException('Invalid or unavailable attachment');
      }

      await tx.conversation.update({
        where: { id: dto.conversationId },
        data: {
          lastMessageId: created.id,
          lastMessageAt: created.createdAt,
        },
      });

      if (peerIds.length > 0) {
        await tx.conversationParticipant.updateMany({
          where: {
            conversationId: dto.conversationId,
            userId: { in: peerIds },
          },
          data: {
            unreadCount: { increment: 1 },
          },
        });
      }

      return dto.attachmentIds?.length?tx.message.findUniqueOrThrow({where:{id:created.id},include:messageInclude}):created;
    });

    return {
      message:messageView(message),
      participantIds: participants.map((p) => p.userId),
      deduplicated: false,
    };
  }

  async markDelivered(userId: string, messageId: string) {
    const message = await this.prisma.message.findUnique({
      where: { id: messageId },
      select: { id: true, conversationId: true, senderId: true },
    });
    if (!message) {
      throw new NotFoundException('Message not found');
    }
    await this.conversationsService.assertParticipant(message.conversationId,userId);
    if (message.senderId === userId) {
      return null;
    }

    const now = new Date();
    const result=await this.prisma.messageReceipt.updateMany({where:{messageId,userId,deliveredAt:null},data:{deliveredAt:now}});
    if(!result.count)return null;

    return {
      messageId,
      conversationId: message.conversationId,
      senderId: message.senderId,
      deliveredAt: now,
    };
  }

  /**
   * Marks every message that reached this user while they were offline as
   * delivered and tells the senders. Called by clients after (re)connecting.
   */
  async markAllDelivered(userId: string) {
    const pending = await this.prisma.messageReceipt.findMany({
      where: { userId, deliveredAt: null, message: { senderId: { not: userId } } },
      select: { messageId: true, message: { select: { conversationId: true, senderId: true } } },
      orderBy: { message: { createdAt: 'asc' } },
      take: 500,
    });
    if (!pending.length) return 0;
    const now = new Date();
    await this.prisma.messageReceipt.updateMany({
      where: { userId, deliveredAt: null, messageId: { in: pending.map((p) => p.messageId) } },
      data: { deliveredAt: now },
    });
    publishMessagesDelivered({
      userId,
      receipts: pending.map((p) => ({
        messageId: p.messageId,
        conversationId: p.message.conversationId,
        senderId: p.message.senderId,
        deliveredAt: now,
      })),
    });
    return pending.length;
  }

  async deleteMessage(userId: string, messageId: string, scope: 'me' | 'everyone') {
    const message = await this.prisma.message.findUnique({
      where: { id: messageId },
      include: {
        conversation: {
          include: {
            participants: { select: { userId: true } },
          },
        },
      },
    });
    if (!message) {
      throw new NotFoundException('Message not found');
    }

    const participantIds = message.conversation.participants.map((p) => p.userId);
    if (!participantIds.includes(userId)) {
      throw new ForbiddenException('Not a participant in this conversation');
    }

    const now = new Date();
    if (scope === 'everyone') {
      if (message.senderId !== userId) {
        throw new ForbiddenException('Only the sender can delete a message for everyone');
      }
      if (message.deletedForEveryoneAt) {
        return { messageId, conversationId: message.conversationId, scope: 'everyone' as const, deletedAt: message.deletedForEveryoneAt, participantIds };
      }
      const unread = await this.prisma.messageReceipt.findMany({
        where: { messageId, readAt: null, userId: { not: userId } },
        select: { userId: true },
      });
      await this.prisma.$transaction([
        this.prisma.message.update({
          where: { id: messageId },
          data: {
            deletedForEveryoneAt: now,
            ciphertext: '',
            nonce: null,
            ephemeralPubKey: null,
          },
        }),
        // A deleted message no longer counts as unread for anyone.
        this.prisma.conversationParticipant.updateMany({
          where: { conversationId: message.conversationId, userId: { in: unread.map((u) => u.userId) }, unreadCount: { gt: 0 } },
          data: { unreadCount: { decrement: 1 } },
        }),
      ]);
      // Encrypted blobs of deleted media are removed from storage as well.
      await this.media.purgeMessageAttachments(messageId);
      return {
        messageId,
        conversationId: message.conversationId,
        scope: 'everyone' as const,
        deletedAt: now,
        participantIds,
      };
    }

    await this.prisma.messageReceipt.upsert({
      where: {
        messageId_userId: { messageId, userId },
      },
      update: { deletedAt: now },
      create: { messageId, userId, deletedAt: now },
    });

    return {
      messageId,
      conversationId: message.conversationId,
      scope: 'me' as const,
      deletedAt: now,
      participantIds: [userId],
    };
  }
}
