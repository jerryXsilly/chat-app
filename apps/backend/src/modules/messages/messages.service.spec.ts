import { BadRequestException, ForbiddenException } from '@nestjs/common';
import { MessageType } from '@prisma/client';
import { ConversationsService } from '../conversations/conversations.service';
import { MediaService } from '../media/media.service';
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
      user: {
        count: jest.fn().mockResolvedValue(0),
      },
      mediaAttachment: {
        updateMany: jest.fn(),
      },
      messageReceipt: {
        upsert: jest.fn(),
        findMany: jest.fn().mockResolvedValue([]),
        updateMany: jest.fn(),
      },
      $transaction: jest.fn(async (arg: any) => (typeof arg === 'function' ? arg(prisma) : Promise.all(arg))),
    };

    conversationsService = {
      assertParticipant: jest.fn().mockResolvedValue({}),
      ensureNotBlocked: jest.fn().mockResolvedValue(undefined),
    } as unknown as jest.Mocked<ConversationsService>;
    media = { purgeMessageAttachments: jest.fn().mockResolvedValue(undefined) };

    service = new MessagesService(prisma, conversationsService, media as unknown as MediaService);
  });

  let media: { purgeMessageAttachments: jest.Mock };

  it('rejects client-sent SYSTEM messages', async () => {
    prisma.message.findUnique.mockResolvedValue(null);
    prisma.conversationParticipant.findMany.mockResolvedValue([{ userId: 'u1' }, { userId: 'u2' }]);
    await expect(
      service.sendMessage('u1', { conversationId: 'conv-1', clientMsgId: 'client-uuid-0000', type: MessageType.SYSTEM, ciphertext: 'x' }),
    ).rejects.toThrow(BadRequestException);
  });

  it('deletes for everyone: clears content, fixes unread counts and purges blobs', async () => {
    prisma.message.findUnique.mockResolvedValue({
      id: 'msg-3',
      senderId: 'u1',
      conversationId: 'conv-1',
      deletedForEveryoneAt: null,
      conversation: { participants: [{ userId: 'u1' }, { userId: 'u2' }] },
    });
    prisma.messageReceipt.findMany.mockResolvedValue([{ userId: 'u2' }]);
    const res = await service.deleteMessage('u1', 'msg-3', 'everyone');
    expect(res.scope).toBe('everyone');
    expect(prisma.message.update).toHaveBeenCalledWith(
      expect.objectContaining({ data: expect.objectContaining({ ciphertext: '', nonce: null }) }),
    );
    expect(prisma.conversationParticipant.updateMany).toHaveBeenCalledWith({
      where: { conversationId: 'conv-1', userId: { in: ['u2'] }, unreadCount: { gt: 0 } },
      data: { unreadCount: { decrement: 1 } },
    });
    expect(media.purgeMessageAttachments).toHaveBeenCalledWith('msg-3');
  });

  it('marks everything delivered after reconnecting', async () => {
    prisma.messageReceipt.findMany.mockResolvedValue([
      { messageId: 'm1', message: { conversationId: 'c1', senderId: 'u2' } },
      { messageId: 'm2', message: { conversationId: 'c1', senderId: 'u2' } },
    ]);
    await expect(service.markAllDelivered('u1')).resolves.toBe(2);
    expect(prisma.messageReceipt.updateMany).toHaveBeenCalledWith({
      where: { userId: 'u1', deliveredAt: null, messageId: { in: ['m1', 'm2'] } },
      data: { deliveredAt: expect.any(Date) },
    });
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
