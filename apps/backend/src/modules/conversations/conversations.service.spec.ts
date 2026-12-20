import { ForbiddenException } from '@nestjs/common';
import { ConversationType, VisibilityScope } from '@prisma/client';
import { ConversationsService } from './conversations.service';
import { ConversationReadEvent, realtimeEvents } from '../realtime/realtime-events';

describe('ConversationsService', () => {
  let service: ConversationsService;
  let prisma: any;

  beforeEach(() => {
    prisma = {
      user: { findUnique: jest.fn() },
      blockedUser: { findFirst: jest.fn() },
      conversation: { findUnique: jest.fn(), create: jest.fn() },
      conversationParticipant: { findUnique: jest.fn(), findMany: jest.fn(), update: jest.fn() },
      message: { findMany: jest.fn() },
      messageReceipt: { findMany: jest.fn(), updateMany: jest.fn() },
      $transaction: jest.fn(async (ops: any[]) => Promise.all(ops)),
    };
    service = new ConversationsService(prisma);
  });

  it('builds deterministic directPairKey regardless of user order', () => {
    expect(ConversationsService.buildDirectPairKey('u2', 'u1')).toBe('u1:u2');
    expect(ConversationsService.buildDirectPairKey('u1', 'u2')).toBe('u1:u2');
  });

  it('blocks direct conversation creation when users blocked each other', async () => {
    prisma.user.findUnique.mockResolvedValue({
      id: 'u2',
      status: 'ACTIVE',
      profile: { username: 'bob', displayName: 'Bob' },
    });
    prisma.blockedUser.findFirst.mockResolvedValue({ blockerId: 'u2', blockedId: 'u1' });

    await expect(service.getOrCreateDirect('u1', 'u2')).rejects.toThrow(ForbiddenException);
  });

  it('creates a new direct conversation and masks private peer presence', async () => {
    prisma.user.findUnique.mockResolvedValue({
      id: 'u2',
      status: 'ACTIVE',
      profile: { username: 'bob', displayName: 'Bob' },
    });
    prisma.blockedUser.findFirst.mockResolvedValue(null);
    prisma.conversation.findUnique.mockResolvedValue(null);
    prisma.conversation.create.mockResolvedValue({
      id: 'conv-1',
      type: ConversationType.DIRECT,
      lastMessageId: null,
      lastMessageAt: null,
      createdAt: new Date(),
      participants: [
        { userId: 'u1', unreadCount: 0, user: { id: 'u1', profile: null, privacySettings: null } },
        {
          userId: 'u2',
          unreadCount: 0,
          user: {
            id: 'u2',
            profile: {
              username: 'bob',
              displayName: 'Bob',
              avatarObjectKey: null,
              publicIdentityKey: 'pk-bob',
              isOnline: true,
              lastSeenAt: new Date(),
            },
            privacySettings: {
              onlineVisibility: VisibilityScope.NOBODY,
              lastSeenVisibility: VisibilityScope.NOBODY,
            },
          },
        },
      ],
    });

    const conv = await service.getOrCreateDirect('u1', 'u2');
    expect(conv.id).toBe('conv-1');
    expect(conv.peer?.isOnline).toBe(false);
    expect(conv.peer?.lastSeenAt).toBeNull();
  });

  it('publishes read receipts for both the REST and the socket path', async () => {
    prisma.conversationParticipant.findUnique.mockResolvedValue({ userId: 'u1' });
    prisma.messageReceipt.findMany.mockResolvedValue([{ messageId: 'm1' }, { messageId: 'm2' }]);
    const events: ConversationReadEvent[] = [];
    const listener = (e: ConversationReadEvent) => events.push(e);
    realtimeEvents.on('conversation:read', listener);
    try {
      const res = await service.markConversationRead('conv-1', 'u1');
      expect(res.readMessageIds).toEqual(['m1', 'm2']);
      expect(events).toHaveLength(1);
      expect(events[0]).toMatchObject({ conversationId: 'conv-1', readerId: 'u1', messageIds: ['m1', 'm2'] });
    } finally {
      realtimeEvents.off('conversation:read', listener);
    }
  });

  it('refuses to show a conversation to non-participants', async () => {
    prisma.conversationParticipant.findUnique.mockResolvedValue(null);
    await expect(service.getForUser('conv-1', 'intruder')).rejects.toThrow(ForbiddenException);
  });
});
