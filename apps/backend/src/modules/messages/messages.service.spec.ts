import { ForbiddenException } from '@nestjs/common';
import { MessageType } from '@prisma/client';
import { ConversationsService } from '../conversations/conversations.service';
import { MessagesService } from './messages.service';

describe('MessagesService', () => {
  let service: MessagesService;
  let prisma: any;
  let conversationsService: jest.Mocked<ConversationsService>;

  beforeEach(() => {
    prisma = {
      message: {
        findUnique: jest.fn(),
        findFirst: jest.fn(),
        create: jest.fn(),
        update: jest.fn(),
      },
      conversationParticipant: {
        findMany: jest.fn(),
        updateMany: jest.fn(),
      },
      conversation: {
        update: jest.fn(),
      },
      mediaAttachment: {
        updateMany: jest.fn(),
      },
      messageReceipt: {
        upsert: jest.fn(),
      },
      $transaction: jest.fn(async (cb: any) => cb(prisma)),
    };

    conversationsService = {
      assertParticipant: jest.fn().mockResolvedValue({}),
      ensureNotBlocked: jest.fn().mockResolvedValue(undefined),
    } as unknown as jest.Mocked<ConversationsService>;

    service = new MessagesService(prisma, conversationsService);
  });

  it('deduplicates messages with the same senderId and clientMsgId', async () => {
    prisma.message.findUnique.mockResolvedValue({
      id: 'msg-1',
      conversationId: 'conv-1',
      senderId: 'u1',
      clientMsgId: 'client-uuid-1234',
      ciphertext: 'encrypted',
    });
    prisma.conversationParticipant.findMany.mockResolvedValue([
      { userId: 'u1' },
      { userId: 'u2' },
    ]);

    const res = await service.sendMessage('u1', {
      conversationId: 'conv-1',
      clientMsgId: 'client-uuid-1234',
      type: MessageType.TEXT,
      ciphertext: 'encrypted',
    });

    expect(res.deduplicated).toBe(true);
    expect(prisma.message.create).not.toHaveBeenCalled();
  });

  it('creates message, receipts, and increments peer unread count', async () => {
    prisma.message.findUnique.mockResolvedValue(null);
    prisma.conversationParticipant.findMany.mockResolvedValue([
      { userId: 'u1' },
      { userId: 'u2' },
    ]);
    prisma.message.create.mockResolvedValue({
      id: 'msg-2',
      conversationId: 'conv-1',
      senderId: 'u1',
      createdAt: new Date(),
    });

    const res = await service.sendMessage('u1', {
      conversationId: 'conv-1',
      clientMsgId: 'client-uuid-5678',
      type: MessageType.TEXT,
      ciphertext: 'cipher',
      nonce: 'nonce',
    });

    expect(res.deduplicated).toBe(false);
    expect(prisma.conversationParticipant.updateMany).toHaveBeenCalledWith(
      expect.objectContaining({
        data: { unreadCount: { increment: 1 } },
      }),
    );
  });

  it('forbids delete for everyone by non-sender', async () => {
    prisma.message.findUnique.mockResolvedValue({
      id: 'msg-2',
      senderId: 'u1',
      conversationId: 'conv-1',
      conversation: { participants: [{ userId: 'u1' }, { userId: 'u2' }] },
    });

    await expect(service.deleteMessage('u2', 'msg-2', 'everyone')).rejects.toThrow(
      ForbiddenException,
    );
  });
});
