import { createHmac } from 'node:crypto';
import { ForbiddenException, Injectable, NotFoundException } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { CallStatus, NotificationType, VisibilityScope } from '@prisma/client';
import { PrismaService } from '../../prisma/prisma.service';
import { ConversationsService } from '../conversations/conversations.service';

@Injectable()
export class CallsService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly config: ConfigService,
    private readonly conversationsService: ConversationsService,
  ) {}

  getIceServers(userId: string) {
    const stunUrl = this.config.get<string>('STUN_URL', 'stun:stun.l.google.com:19302');
    const turnUrl = this.config.get<string>('TURN_URL', 'turn:localhost:3478');
    const turnSecret = this.config.get<string>(
      'TURN_SHARED_SECRET',
      'REPLACE_WITH_STRONG_TURN_SHARED_SECRET',
    );
    const ttlSeconds = Number(this.config.get('TURN_CREDENTIAL_TTL_SECONDS', 3600));
    const expiryTimestamp = Math.floor(Date.now() / 1000) + ttlSeconds;
    const username = `${expiryTimestamp}:${userId}`;
    const credential = createHmac('sha1', turnSecret).update(username).digest('base64');

    return {
      ttlSeconds,
      iceServers: [
        { urls: [stunUrl] },
        {
          urls: [turnUrl],
          username,
          credential,
        },
      ],
    };
  }

  async initiateCall(callerId: string, conversationId: string) {
    await this.conversationsService.assertParticipant(conversationId, callerId);

    const participants = await this.prisma.conversationParticipant.findMany({
      where: { conversationId },
      include: {
        user: {
          select: {
            id: true,
            profile: {
              select: {
                username: true,
                displayName: true,
                avatarObjectKey: true,
              },
            },
            privacySettings: true,
          },
        },
      },
    });

    const caller = participants.find((p) => p.userId === callerId)?.user;
    const callee = participants.find((p) => p.userId !== callerId)?.user;
    if (!callee) {
      throw new NotFoundException('Call recipient not found');
    }

    await this.conversationsService.ensureNotBlocked(callerId, callee.id);

    if (callee.privacySettings?.allowCallsFrom === VisibilityScope.NOBODY) {
      throw new ForbiddenException('Recipient does not accept calls');
    }

    const call = await this.prisma.callHistory.create({
      data: {
        conversationId,
        callerId,
        calleeId: callee.id,
        status: CallStatus.RINGING,
      },
    });

    return {
      call,
      callerProfile: caller?.profile ?? null,
      calleeId: callee.id,
    };
  }

  async acceptCall(userId: string, callId: string) {
    const call = await this.prisma.callHistory.findUnique({ where: { id: callId } });
    if (!call) throw new NotFoundException('Call not found');
    if (call.calleeId !== userId) {
      throw new ForbiddenException('Only recipient can accept the call');
    }
    if (call.status !== CallStatus.RINGING) {
      return call;
    }

    return this.prisma.callHistory.update({
      where: { id: callId },
      data: {
        status: CallStatus.CONNECTED,
        connectedAt: new Date(),
      },
    });
  }

  async rejectCall(userId: string, callId: string) {
    const call = await this.prisma.callHistory.findUnique({ where: { id: callId } });
    if (!call) throw new NotFoundException('Call not found');
    if (call.calleeId !== userId && call.callerId !== userId) {
      throw new ForbiddenException('Not part of this call');
    }
    if (call.status !== CallStatus.RINGING) {
      return call;
    }

    return this.prisma.callHistory.update({
      where: { id: callId },
      data: {
        status: CallStatus.REJECTED,
        endedAt: new Date(),
      },
    });
  }

  async endCall(userId: string, callId: string) {
    const call = await this.prisma.callHistory.findUnique({ where: { id: callId } });
    if (!call) throw new NotFoundException('Call not found');
    if (call.callerId !== userId && call.calleeId !== userId) {
      throw new ForbiddenException('Not part of this call');
    }

    if (
      call.status === CallStatus.ENDED ||
      call.status === CallStatus.MISSED ||
      call.status === CallStatus.REJECTED
    ) {
      return { call, missed: false };
    }

    const endedAt = new Date();
    const isMissed = call.status === CallStatus.RINGING && userId === call.callerId;
    const status = isMissed ? CallStatus.MISSED : CallStatus.ENDED;
    const durationSeconds = call.connectedAt
      ? Math.max(0, Math.round((endedAt.getTime() - call.connectedAt.getTime()) / 1000))
      : 0;

    const updated = await this.prisma.callHistory.update({
      where: { id: callId },
      data: {
        status,
        endedAt,
        durationSeconds,
      },
    });

    if (isMissed) {
      await this.prisma.notification.create({
        data: {
          userId: call.calleeId,
          type: NotificationType.MISSED_CALL,
          title: 'Missed Video Call',
          bodyPreview: 'You missed a video call',
          payloadJson: {
            callId: call.id,
            conversationId: call.conversationId,
            callerId: call.callerId,
          },
        },
      });
    }

    return { call: updated, missed: isMissed };
  }

  async getPeerForCall(userId: string, callId: string): Promise<string> {
    const call = await this.prisma.callHistory.findUnique({ where: { id: callId } });
    if (!call) throw new NotFoundException('Call not found');
    if (call.callerId === userId) return call.calleeId;
    if (call.calleeId === userId) return call.callerId;
    throw new ForbiddenException('Not part of this call');
  }

  async getHistory(userId: string) {
    const items = await this.prisma.callHistory.findMany({
      where: {
        OR: [{ callerId: userId }, { calleeId: userId }],
      },
      orderBy: { startedAt: 'desc' },
      take: 50,
      include: {
        caller: {
          select: {
            id: true,
            profile: {
              select: { username: true, displayName: true, avatarObjectKey: true },
            },
          },
        },
        callee: {
          select: {
            id: true,
            profile: {
              select: { username: true, displayName: true, avatarObjectKey: true },
            },
          },
        },
      },
    });

    return items.map((c) => {
      const isOutgoing = c.callerId === userId;
      const peer = isOutgoing ? c.callee : c.caller;
      return {
        id: c.id,
        conversationId: c.conversationId,
        direction: isOutgoing ? 'OUTGOING' : 'INCOMING',
        status: c.status,
        startedAt: c.startedAt,
        connectedAt: c.connectedAt,
        endedAt: c.endedAt,
        durationSeconds: c.durationSeconds,
        peer: peer.profile
          ? {
              userId: peer.id,
              username: peer.profile.username,
              displayName: peer.profile.displayName,
              avatarObjectKey: peer.profile.avatarObjectKey,
            }
          : null,
      };
    });
  }
}
