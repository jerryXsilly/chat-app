import {
  BadRequestException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { MessageType } from '@prisma/client';
import { PrismaService } from '../../prisma/prisma.service';
import { ConversationsService } from '../conversations/conversations.service';
import { SendMessageDto } from './dto/message.dto';

@Injectable()
export class MessagesService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly conversationsService: ConversationsService,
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
      include: {
        replyTo: {
          select: {
            id: true,
            senderId: true,
            type: true,
            ciphertext: true,
            nonce: true,
            ephemeralPubKey: true,
            deletedForEveryoneAt: true,
          },
        },
        receipts: true,
        attachments: true,
      },
    });
    if (existing) {
      const participants = await this.prisma.conversationParticipant.findMany({
        where: { conversationId: dto.conversationId },
        select: { userId: true },
      });
      return {
        message: existing,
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

    if (dto.replyToId) {
      const replyTarget = await this.prisma.message.findFirst({
        where: { id: dto.replyToId, conversationId: dto.conversationId },
      });
      if (!replyTarget) {
        throw new BadRequestException('Reply target message not found in conversation');
      }
    }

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
        include: {
          replyTo: {
            select: {
              id: true,
              senderId: true,
              type: true,
              ciphertext: true,
              nonce: true,
              ephemeralPubKey: true,
              deletedForEveryoneAt: true,
            },
          },
          receipts: true,
          attachments: true,
        },
      });

      if (dto.attachmentIds && dto.attachmentIds.length > 0) {
        await tx.mediaAttachment.updateMany({
          where: {
            id: { in: dto.attachmentIds },
            uploaderId: senderId,
          },
          data: { messageId: created.id },
        });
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

      return created;
    });

    return {
      message,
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
    if (message.senderId === userId) {
      return null;
    }

    const now = new Date();
    await this.prisma.messageReceipt.upsert({
      where: {
        messageId_userId: { messageId, userId },
      },
      update: {
        deliveredAt: now,
      },
      create: {
        messageId,
        userId,
        deliveredAt: now,
      },
    });

    return {
      messageId,
      conversationId: message.conversationId,
      senderId: message.senderId,
      deliveredAt: now,
    };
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
      await this.prisma.message.update({
        where: { id: messageId },
        data: {
          deletedForEveryoneAt: now,
          ciphertext: '',
          nonce: null,
          ephemeralPubKey: null,
        },
      });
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
