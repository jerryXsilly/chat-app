import {
  BadRequestException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { AccountStatus, ConversationType, VisibilityScope } from '@prisma/client';
import {messageInclude,messageView} from '../messages/message-view';
import { PrismaService } from '../../prisma/prisma.service';
import { publishConversationRead } from '../realtime/realtime-events';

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
            messages:{where:{receipts:{none:{userId:currentUserId,deletedAt:{not:null}}}},orderBy:[{createdAt:'desc'},{id:'desc'}],take:1,include:messageInclude},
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
      // Conversations without messages go last (Postgres sorts NULL first on DESC).
      orderBy: [
        { conversation: { lastMessageAt: { sort: 'desc', nulls: 'last' } } },
        { conversation: { createdAt: 'desc' } },
      ],
    });

    const blocked=await this.prisma.blockedUser.findMany({where:{OR:[{blockerId:currentUserId},{blockedId:currentUserId}]}});
    const hidden=new Set(blocked.flatMap(b=>[b.blockerId,b.blockedId]));
    return memberships.map((membership) => {
      const base = this.formatConversation(membership.conversation, currentUserId);
      const last=membership.conversation.messages[0];
      if(base.peer && hidden.has(base.peer.userId)) {base.peer.isOnline=false;base.peer.lastSeenAt=null;}
      return {...base,unreadCount:membership.unreadCount,mutedUntil:membership.mutedUntil,lastMessageId:last?.id??null,lastMessageAt:last?.createdAt??null,lastMessage:last?messageView(last,currentUserId):null};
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
      orderBy:[{createdAt:'desc'},{id:'desc'}], include:messageInclude,
    });

    return {
      items: messages.map(m=>messageView(m,userId)),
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
      select: { messageId: true },orderBy:{message:{createdAt:'asc'}},
    });

    const messageIds = unreadReceipts.map((r) => r.messageId);

    await this.prisma.$transaction([
      ...(messageIds.length > 0
        ? [
            this.prisma.messageReceipt.updateMany({where:{userId,messageId:{in:messageIds},deliveredAt:null},data:{deliveredAt:now}}),
            this.prisma.messageReceipt.updateMany({
              where: {
                userId,
                messageId: { in: messageIds },
              },
              data: {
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

    // Relayed to the peer (read receipts, if enabled) and to the reader's other
    // devices by the realtime gateway, for both the REST and the socket path.
    publishConversationRead({ conversationId, readerId: userId, messageIds, readAt: now });

    return {
      conversationId,
      readMessageIds: messageIds,
      readAt: now,
    };
  }

  /** A single conversation (with the peer's public key) for one of its participants. */
  async getForUser(conversationId: string, userId: string) {
    const membership = await this.assertParticipant(conversationId, userId);
    const conversation = await this.prisma.conversation.findUniqueOrThrow({
      where: { id: conversationId },
      include: {
        participants: {
          include: { user: { select: { id: true, profile: true, privacySettings: true } } },
        },
      },
    });
    const base = this.formatConversation(conversation, userId);
    if (base.peer) {
      const blocked = await this.prisma.blockedUser.findFirst({
        where: {
          OR: [
            { blockerId: userId, blockedId: base.peer.userId },
            { blockerId: base.peer.userId, blockedId: userId },
          ],
        },
        select: { blockerId: true },
      });
      if (blocked) {
        base.peer.isOnline = false;
        base.peer.lastSeenAt = null;
      }
      return { ...base, unreadCount: membership.unreadCount, blockedByMe: blocked?.blockerId === userId, blocked: !!blocked };
    }
    return { ...base, unreadCount: membership.unreadCount, blockedByMe: false, blocked: false };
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
