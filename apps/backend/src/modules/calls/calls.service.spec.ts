import { ConflictException, ForbiddenException } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { CallStatus, VisibilityScope } from '@prisma/client';
import { ConversationsService } from '../conversations/conversations.service';
import { CallsService } from './calls.service';

describe('CallsService', () => {
  let service: CallsService;
  let prisma: any;
  let conversationsService: jest.Mocked<ConversationsService>;

  beforeEach(() => {
    prisma = {
      conversationParticipant: { findMany: jest.fn() },
      callHistory: {
        create: jest.fn(),
        findUnique: jest.fn(),
        findFirst: jest.fn().mockResolvedValue(null),
        update: jest.fn(),
      },
      userPrivacySettings:{findUnique:jest.fn()},
      notification: { create: jest.fn() },
    };
    conversationsService = {
      assertParticipant: jest.fn().mockResolvedValue({}),
      ensureNotBlocked: jest.fn().mockResolvedValue(undefined),
    } as unknown as jest.Mocked<ConversationsService>;

    const config = new ConfigService({
      STUN_URL: 'stun:stun.l.google.com:19302',
      TURN_URL: 'turn:turn.example.com:3478',
      TURN_SHARED_SECRET: 'super-secret-turn-key',
      TURN_CREDENTIAL_TTL_SECONDS: 3600,
    });

    service = new CallsService(prisma, config, conversationsService);
  });

  it('generates ephemeral HMAC TURN credentials', () => {
    const res = service.getIceServers('u1');
    expect(res.iceServers).toHaveLength(2);
    expect(res.iceServers[1].username).toMatch(/^\d+:u1$/);
    expect(res.iceServers[1].credential).toBeTruthy();
  });

  it('offers only STUN when no TURN relay is configured', () => {
    const local = new CallsService(prisma, new ConfigService({ STUN_URL: 'stun:stun.example.org:3478' }), conversationsService);
    const res = local.getIceServers('u1');
    expect(res.iceServers).toEqual([{ urls: ['stun:stun.example.org:3478'] }]);
  });

  it('reports a busy recipient instead of ringing', async () => {
    prisma.conversationParticipant.findMany.mockResolvedValue([
      { userId: 'u1', user: { id: 'u1', profile: { username: 'a', displayName: 'A' } } },
      { userId: 'u2', user: { id: 'u2', profile: { username: 'b', displayName: 'B' }, privacySettings: {} } },
    ]);
    prisma.callHistory.findFirst.mockResolvedValueOnce(null).mockResolvedValueOnce({ id: 'other-call' });
    await expect(service.initiateCall('u1', 'conv-1')).rejects.toThrow(ConflictException);
    expect(prisma.callHistory.create).not.toHaveBeenCalled();
  });

  it('rejects call initiation if recipient disallows calls', async () => {
    prisma.conversationParticipant.findMany.mockResolvedValue([
      { userId: 'u1', user: { id: 'u1', profile: { username: 'a', displayName: 'A' } } },
      {
        userId: 'u2',
        user: {
          id: 'u2',
          profile: { username: 'b', displayName: 'B' },
          privacySettings: { allowCallsFrom: VisibilityScope.NOBODY },
        },
      },
    ]);

    await expect(service.initiateCall('u1', 'conv-1')).rejects.toThrow(
      ForbiddenException,
    );
  });

  it('creates missed call notification when caller hangs up before answer', async () => {
    prisma.callHistory.findUnique.mockResolvedValue({
      id: 'call-1',
      conversationId: 'conv-1',
      callerId: 'u1',
      calleeId: 'u2',
      status: CallStatus.RINGING,
      connectedAt: null,
    });
    prisma.callHistory.update.mockResolvedValue({
      id: 'call-1',
      status: CallStatus.MISSED,
      durationSeconds: 0,
    });

    const res = await service.endCall('u1', 'call-1');
    expect(res.missed).toBe(true);
    expect(prisma.notification.create).toHaveBeenCalledTimes(1);
  });
});
