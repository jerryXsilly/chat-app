import {
  BadRequestException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { AccountStatus, ConversationType, VisibilityScope } from '@prisma/client';
import { PrismaService } from '../../prisma/prisma.service';

@Injectable()
export class ConversationsService {
  constructor(private readonly prisma: PrismaService) {}

  static buildDirectPairKey(userA: string, userB: string): string {
    return userA < userB ? `${userA}:${userB}` : `${userB}:${userA}`;
  }

  async ensureNotBlocked(userA: string, userB: string): Promise<void> {
    const block = await this.prisma.blockedUser.findFirst({
      where: {
        OR: [
          { blockerId: userA, blockedId: userB },
          { blockerId: userB, blockedId: userA },
        ],
      },
    });
    if (block) {
      throw new ForbiddenException('Interaction blocked between users');
    }
  }

  async getOrCreateDirect(currentUserId: string, targetUserId: string) {
    if (currentUserId === targetUserId) {
      throw new BadRequestException('Cannot create a conversation with yourself');
    }

    const targetUser = await this.prisma.user.findUnique({
      where: { id: targetUserId },
      include: { profile: true, privacySettings: true },
    });

    if (!targetUser || targetUser.status !== AccountStatus.ACTIVE || !targetUser.profile) {
      throw new NotFoundException('Target user not found');
    }

    await this.ensureNotBlocked(currentUserId, targetUserId);

    const directPairKey = ConversationsService.buildDirectPairKey(
      currentUserId,
      targetUserId,
    );

    const existing = await this.prisma.conversation.findUnique({
      where: { directPairKey },
      include: {
        participants: {
          include: {
            user: {
              select: {
                id: true,
                profile: true,
                privacySettings: true,
              },
            },
          },
        },
      },
    });

    if (existing) {
      return this.formatConversation(existing, currentUserId);
    }

    const created = await this.prisma.conversation.create({
      data: {
        type: ConversationType.DIRECT,
        directPairKey,
        participants: {
          create: [{ userId: currentUserId }, { userId: targetUserId }],
        },
      },
      include: {
        participants: {
          include: {
            user: {
              select: {
                id: true,
                profile: true,
                privacySettings: true,
              },
            },
          },
        },
      },
    });

    return this.formatConversation(created, currentUserId);
  }

  async listForUser(currentUserId: string) {
    const memberships = await this.prisma.conversationParticipant.findMany({
      where: {
        userId: currentUserId,
        archivedAt: null,
      },
      include: {
        conversation: {
          include: {
            participants: {
              include: {
                user: {
                  select: {
                    id: true,
                    status: true,
                    profile: true,
                    privacySettings: true,
                  },
                },
              },
            },
          },
        },
      },
      orderBy: {
        conversation: { lastMessageAt: 'desc' },
      },
    });

    const lastMessageIds = memberships
      .map((m) => m.conversation.lastMessageId)
      .filter((id): id is string => Boolean(id));

    const lastMessages = lastMessageIds.length
      ? await this.prisma.message.findMany({
          where: { id: { in: lastMessageIds } },
          include: {
            receipts: true,
          },
        })
      : [];

    const lastMessageMap = new Map(lastMessages.map((msg) => [msg.id, msg]));

    return memberships.map((membership) => {
      const base = this.formatConversation(membership.conversation, currentUserId);
      const lastMsg = membership.conversation.lastMessageId
        ? lastMessageMap.get(membership.conversation.lastMessageId) ?? null
        : null;

      return {
        ...base,
        unreadCount: membership.unreadCount,
        mutedUntil: membership.mutedUntil,
        lastMessage: lastMsg
          ? {
              id: lastMsg.id,
              senderId: lastMsg.senderId,
              type: lastMsg.type,
              ciphertext: lastMsg.deletedForEveryoneAt ? '' : lastMsg.ciphertext,
              nonce: lastMsg.nonce,
              ephemeralPubKey: lastMsg.ephemeralPubKey,
              deletedForEveryoneAt: lastMsg.deletedForEveryoneAt,
              createdAt: lastMsg.createdAt,
              receipts: lastMsg.receipts,
            }
          : null,
      };
    });
  }

  async assertParticipant(conversationId: string, userId: string) {
    const participant = await this.prisma.conversationParticipant.findUnique({
      where: {
        conversationId_userId: { conversationId, userId },
      },
    });
    if (!participant) {
      throw new ForbiddenException('You are not a participant in this conversation');
    }
    return participant;
  }

  async getMessages(
    conversationId: string,
    userId: string,
    cursor?: string,
    limit = 40,
  ) {
    await this.assertParticipant(conversationId, userId);

    const safeLimit = Math.min(Math.max(limit, 1), 100);
    const messages = await this.prisma.message.findMany({
      where: {
        conversationId,
        NOT: {
          receipts: {
            some: {
              userId,
              deletedAt: { not: null },
            },
          },
        },
      },
      take: safeLimit,
      ...(cursor
        ? {
            skip: 1,
            cursor: { id: cursor },
          }
        : {}),
      orderBy: { createdAt: 'desc' },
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

    return {
      items: messages,
      nextCursor: messages.length === safeLimit ? messages[messages.length - 1].id : null,
    };
  }

  async markConversationRead(conversationId: string, userId: string) {
    await this.assertParticipant(conversationId, userId);

    const now = new Date();
    const unreadReceipts = await this.prisma.messageReceipt.findMany({
      where: {
        userId,
        readAt: null,
        message: {
          conversationId,
          senderId: { not: userId },
        },
      },
      select: { messageId: true },
    });

    const messageIds = unreadReceipts.map((r) => r.messageId);

    await this.prisma.$transaction([
      ...(messageIds.length > 0
        ? [
            this.prisma.messageReceipt.updateMany({
              where: {
                userId,
                messageId: { in: messageIds },
              },
              data: {
                deliveredAt: now,
                readAt: now,
              },
            }),
          ]
        : []),
      this.prisma.conversationParticipant.update({
        where: {
          conversationId_userId: { conversationId, userId },
        },
        data: {
          unreadCount: 0,
          ...(messageIds.length > 0
            ? { lastReadMessageId: messageIds[messageIds.length - 1] }
            : {}),
        },
      }),
    ]);

    return {
      conversationId,
      readMessageIds: messageIds,
      readAt: now,
    };
  }

  private formatConversation(
    conversation: {
      id: string;
      type: ConversationType;
      lastMessageId: string | null;
      lastMessageAt: Date | null;
      createdAt: Date;
      participants: Array<{
        userId: string;
        unreadCount: number;
        user: {
          id: string;
          profile: {
            username: string;
            displayName: string;
            avatarObjectKey: string | null;
            publicIdentityKey: string | null;
            isOnline: boolean;
            lastSeenAt: Date | null;
          } | null;
          privacySettings: {
            lastSeenVisibility: VisibilityScope;
            onlineVisibility: VisibilityScope;
          } | null;
        };
      }>;
    },
    currentUserId: string,
  ) {
    const peerParticipant = conversation.participants.find((p) => p.userId !== currentUserId);
    const peerUser = peerParticipant?.user;
    const showOnline = peerUser?.privacySettings?.onlineVisibility !== VisibilityScope.NOBODY;
    const showLastSeen =
      peerUser?.privacySettings?.lastSeenVisibility !== VisibilityScope.NOBODY;

    return {
      id: conversation.id,
      type: conversation.type,
      lastMessageId: conversation.lastMessageId,
      lastMessageAt: conversation.lastMessageAt,
      createdAt: conversation.createdAt,
      unreadCount:
        conversation.participants.find((p) => p.userId === currentUserId)?.unreadCount ?? 0,
      peer: peerUser?.profile
        ? {
            userId: peerUser.id,
            username: peerUser.profile.username,
            displayName: peerUser.profile.displayName,
            avatarObjectKey: peerUser.profile.avatarObjectKey,
            publicIdentityKey: peerUser.profile.publicIdentityKey,
            isOnline: showOnline ? peerUser.profile.isOnline : false,
            lastSeenAt: showLastSeen ? peerUser.profile.lastSeenAt : null,
          }
        : null,
    };
  }
}
