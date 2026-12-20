import { createHmac } from 'node:crypto';
import { ConflictException, ForbiddenException, Injectable, NotFoundException } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { AccountStatus, CallStatus, NotificationType, VisibilityScope } from '@prisma/client';
import { PrismaService } from '../../prisma/prisma.service';
import { ConversationsService } from '../conversations/conversations.service';

@Injectable()
export class CallsService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly config: ConfigService,
    private readonly conversationsService: ConversationsService,
  ) {}

  /**
   * ICE servers for WebRTC. Calls on the same Wi-Fi need none. A public STUN
   * server (free, no account) helps across most home routers; a TURN relay
   * (for example a self-hosted coturn) is only used when TURN_URL and
   * TURN_SHARED_SECRET are both configured.
   */
  getIceServers(userId: string) {
    const stunUrl = this.config.get<string>('STUN_URL', 'stun:stun.l.google.com:19302');
    const turnUrl = this.config.get<string>('TURN_URL', '');
    const turnSecret = this.config.get<string>('TURN_SHARED_SECRET', '');
    if (!turnUrl || !turnSecret) return {ttlSeconds:0,iceServers:stunUrl?[{urls:[stunUrl]}]:[]};
    const ttlSeconds = Number(this.config.get('TURN_CREDENTIAL_TTL_SECONDS', 3600));
    const expiryTimestamp = Math.floor(Date.now() / 1000) + ttlSeconds;
    const username = `${expiryTimestamp}:${userId}`;
    const credential = createHmac('sha1', turnSecret).update(username).digest('base64');

    return {
      ttlSeconds,
      iceServers: [
        ...(stunUrl ? [{ urls: [stunUrl] }] : []),
        {
          urls: [turnUrl],
          username,
          credential,
        },
      ],
    };
  }

  /** A user is busy while they have a ringing or connected call that is not stale. */
  private async isBusy(userId: string) {
    const now = Date.now();
    const active = await this.prisma.callHistory.findFirst({
      where: {
        OR: [{ callerId: userId }, { calleeId: userId }],
        AND: [
          {
            OR: [
              { status: CallStatus.RINGING, startedAt: { gt: new Date(now - 60_000) } },
              { status: CallStatus.CONNECTED, startedAt: { gt: new Date(now - 12 * 3_600_000) } },
            ],
          },
        ],
      },
      select: { id: true },
    });
    return !!active;
  }

  async initiateCall(callerId: string, conversationId: string) {
    await this.conversationsService.assertParticipant(conversationId, callerId);

    const participants = await this.prisma.conversationParticipant.findMany({
      where: { conversationId },
      include: {
        user: {
          select: {
            id: true,
            status: true,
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
    if (!callee || (callee.status && callee.status !== AccountStatus.ACTIVE)) {
      throw new NotFoundException('Call recipient not found');
    }

    await this.conversationsService.ensureNotBlocked(callerId, callee.id);

    if (callee.privacySettings?.allowCallsFrom === VisibilityScope.NOBODY) {
      throw new ForbiddenException('Recipient does not accept calls');
    }

    if (await this.isBusy(callerId)) throw new ConflictException('You are already in a call');
    if (await this.isBusy(callee.id)) throw new ConflictException('User is busy on another call');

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
    if(call.status!==CallStatus.RINGING)throw new ForbiddenException('Call no longer ringing');

    return this.prisma.callHistory.update({
      where: { id:callId,status:CallStatus.RINGING },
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
    if(call.status!==CallStatus.RINGING)throw new ForbiddenException('Call no longer ringing');

    return this.prisma.callHistory.update({
      where: { id:callId,status:CallStatus.RINGING },
      data: {
        status: CallStatus.REJECTED,
        endedAt: new Date(),
      },
    });
  }

  async missIfRinging(id:string){
    const changed=await this.prisma.callHistory.updateMany({where:{id,status:'RINGING'},data:{status:'MISSED',endedAt:new Date()}});
    if(!changed.count)return false;
    const call=await this.prisma.callHistory.findUniqueOrThrow({where:{id}});
    await this.saveMissed(call);return true;
  }
  private async saveMissed(call:{id:string;calleeId:string;callerId:string;conversationId:string}){
    if((await this.prisma.userPrivacySettings.findUnique({where:{userId:call.calleeId}}))?.notifyCalls===false)return;
    await this.prisma.notification.create({data:{userId:call.calleeId,type:NotificationType.MISSED_CALL,title:'Missed video call',bodyPreview:'You missed a video call',payloadJson:{callId:call.id,conversationId:call.conversationId,callerId:call.callerId}}});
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

    if(isMissed)await this.saveMissed(call);
    return { call: updated, missed: isMissed };
  }

  async getPeerForCall(userId: string, callId: string): Promise<string> {
    const call = await this.prisma.callHistory.findUnique({ where: { id: callId } });
    if (!call) throw new NotFoundException('Call not found');
    if(call.status!=='CONNECTED')throw new ForbiddenException('Call is not connected');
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
