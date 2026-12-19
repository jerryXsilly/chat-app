import { forwardRef, Inject, Logger } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { JwtService } from '@nestjs/jwt';
import {
  ConnectedSocket,
  MessageBody,
  OnGatewayConnection,
  OnGatewayDisconnect,
  SubscribeMessage,
  WebSocketGateway,
  WebSocketServer,
} from '@nestjs/websockets';
import { AccountStatus, VisibilityScope } from '@prisma/client';
import { Server, Socket } from 'socket.io';
import { PrismaService } from '../../prisma/prisma.service';
import { AccessJwtPayload } from '../auth/strategies/jwt.strategy';
import { CallsService } from '../calls/calls.service';
import { ConversationsService } from '../conversations/conversations.service';
import { SendMessageDto } from '../messages/dto/message.dto';
import { MessagesService } from '../messages/messages.service';

interface SocketUser {
  userId: string;
  sessionId: string;
}

@WebSocketGateway({
  namespace: '/realtime',
  cors: { origin: '*' },
})
export class RealtimeGateway implements OnGatewayConnection, OnGatewayDisconnect {
  @WebSocketServer()
  server!: Server;

  private readonly logger = new Logger(RealtimeGateway.name);
  private readonly userSockets = new Map<string, Set<string>>();

  constructor(
    private readonly jwtService: JwtService,
    private readonly config: ConfigService,
    private readonly prisma: PrismaService,
    private readonly callsService: CallsService,
    private readonly conversationsService: ConversationsService,
    @Inject(forwardRef(() => MessagesService))
    private readonly messagesService: MessagesService,
  ) {}

  async handleConnection(client: Socket): Promise<void> {
    try {
      const token =
        (client.handshake.auth?.token as string | undefined) ??
        client.handshake.headers.authorization?.replace(/^Bearer\s+/i, '');

      if (!token) {
        client.disconnect(true);
        return;
      }

      const secret = this.config.get<string>(
        'JWT_ACCESS_SECRET',
        'vela-dev-access-secret-minimum-32-characters-long',
      );
      const payload = await this.jwtService.verifyAsync<AccessJwtPayload>(token, { secret });
      if (payload.type !== 'access' || !payload.sub || !payload.sid) {
        client.disconnect(true);
        return;
      }

      const session = await this.prisma.deviceSession.findUnique({
        where: { id: payload.sid },
        include: {
          user: {
            select: {
              status: true,
              privacySettings: true,
            },
          },
        },
      });

      if (
        !session ||
        session.userId !== payload.sub ||
        session.revokedAt !== null ||
        session.user.status !== AccountStatus.ACTIVE
      ) {
        client.disconnect(true);
        return;
      }

      const socketUser: SocketUser = { userId: payload.sub, sessionId: payload.sid };
      client.data.user = socketUser;

      await client.join(this.userRoom(payload.sub));

      const sockets = this.userSockets.get(payload.sub) ?? new Set<string>();
      const wasOffline = sockets.size === 0;
      sockets.add(client.id);
      this.userSockets.set(payload.sub, sockets);

      if (wasOffline) {
        const now = new Date();
        await this.prisma.userProfile.updateMany({
          where: { userId: payload.sub },
          data: { isOnline: true, lastSeenAt: now },
        });
        if (session.user.privacySettings?.onlineVisibility !== VisibilityScope.NOBODY) {
          this.server.emit('presence:update', {
            userId: payload.sub,
            isOnline: true,
            lastSeenAt: now.toISOString(),
          });
        }
      }
    } catch (err) {
      this.logger.warn(`Socket auth failed: ${(err as Error).message}`);
      client.disconnect(true);
    }
  }

  async handleDisconnect(client: Socket): Promise<void> {
    const user = client.data.user as SocketUser | undefined;
    if (!user) return;

    const sockets = this.userSockets.get(user.userId);
    if (!sockets) return;
    sockets.delete(client.id);

    if (sockets.size === 0) {
      this.userSockets.delete(user.userId);
      const now = new Date();
      await this.prisma.userProfile.updateMany({
        where: { userId: user.userId },
        data: { isOnline: false, lastSeenAt: now },
      });

      const privacy = await this.prisma.userPrivacySettings.findUnique({
        where: { userId: user.userId },
      });

      if (privacy?.onlineVisibility !== VisibilityScope.NOBODY) {
        this.server.emit('presence:update', {
          userId: user.userId,
          isOnline: false,
          lastSeenAt:
            privacy?.lastSeenVisibility === VisibilityScope.NOBODY
              ? null
              : now.toISOString(),
        });
      }
    }
  }

  @SubscribeMessage('message:send')
  async onMessageSend(
    @ConnectedSocket() client: Socket,
    @MessageBody() payload: SendMessageDto,
  ) {
    const user = client.data.user as SocketUser | undefined;
    if (!user) return { ok: false, error: 'Unauthorized' };

    try {
      const result = await this.messagesService.sendMessage(user.userId, payload);
      if (!result.deduplicated) {
        this.emitNewMessage(
          result.participantIds.filter((id) => id !== user.userId),
          result.message,
        );
      }
      return { ok: true, message: result.message };
    } catch (err) {
      return { ok: false, error: (err as Error).message };
    }
  }

  @SubscribeMessage('message:delivered')
  async onMessageDelivered(
    @ConnectedSocket() client: Socket,
    @MessageBody() payload: { messageId: string },
  ) {
    const user = client.data.user as SocketUser | undefined;
    if (!user || !payload?.messageId) return { ok: false };

    const receipt = await this.messagesService.markDelivered(user.userId, payload.messageId);
    if (receipt) {
      this.server.to(this.userRoom(receipt.senderId)).emit('message:delivered', {
        messageId: receipt.messageId,
        conversationId: receipt.conversationId,
        userId: user.userId,
        deliveredAt: receipt.deliveredAt.toISOString(),
      });
    }
    return { ok: true };
  }

  @SubscribeMessage('message:read')
  async onConversationRead(
    @ConnectedSocket() client: Socket,
    @MessageBody() payload: { conversationId: string },
  ) {
    const user = client.data.user as SocketUser | undefined;
    if (!user || !payload?.conversationId) return { ok: false };

    const privacy = await this.prisma.userPrivacySettings.findUnique({
      where: { userId: user.userId },
    });

    const result = await this.conversationsService.markConversationRead(
      payload.conversationId,
      user.userId,
    );

    if (privacy?.readReceiptsEnabled !== false && result.readMessageIds.length > 0) {
      const participants = await this.prisma.conversationParticipant.findMany({
        where: { conversationId: payload.conversationId },
        select: { userId: true },
      });
      for (const p of participants) {
        if (p.userId !== user.userId) {
          this.server.to(this.userRoom(p.userId)).emit('message:read', {
            conversationId: payload.conversationId,
            readerId: user.userId,
            messageIds: result.readMessageIds,
            readAt: result.readAt.toISOString(),
          });
        }
      }
    }

    return { ok: true, readCount: result.readMessageIds.length };
  }

  @SubscribeMessage('typing:start')
  async onTypingStart(
    @ConnectedSocket() client: Socket,
    @MessageBody() payload: { conversationId: string },
  ) {
    await this.relayTyping(client, payload?.conversationId, true);
  }

  @SubscribeMessage('typing:stop')
  async onTypingStop(
    @ConnectedSocket() client: Socket,
    @MessageBody() payload: { conversationId: string },
  ) {
    await this.relayTyping(client, payload?.conversationId, false);
  }

  @SubscribeMessage('call:initiate')
  async onCallInitiate(
    @ConnectedSocket() client: Socket,
    @MessageBody() payload: { conversationId: string },
  ) {
    const user = client.data.user as SocketUser | undefined;
    if (!user || !payload?.conversationId) return { ok: false };

    try {
      const { call, callerProfile, calleeId } = await this.callsService.initiateCall(
        user.userId,
        payload.conversationId,
      );
      const callerIce = this.callsService.getIceServers(user.userId);
      const calleeIce = this.callsService.getIceServers(calleeId);

      this.emitToUser(calleeId, 'call:incoming', {
        callId: call.id,
        conversationId: call.conversationId,
        callerId: user.userId,
        callerProfile,
        iceServers: calleeIce.iceServers,
      });

      return {
        ok: true,
        callId: call.id,
        calleeId,
        iceServers: callerIce.iceServers,
      };
    } catch (err) {
      return { ok: false, error: (err as Error).message };
    }
  }

  @SubscribeMessage('call:accept')
  async onCallAccept(
    @ConnectedSocket() client: Socket,
    @MessageBody() payload: { callId: string },
  ) {
    const user = client.data.user as SocketUser | undefined;
    if (!user || !payload?.callId) return { ok: false };

    try {
      const call = await this.callsService.acceptCall(user.userId, payload.callId);
      this.emitToUser(call.callerId, 'call:accepted', {
        callId: call.id,
        acceptedBy: user.userId,
      });
      return { ok: true };
    } catch (err) {
      return { ok: false, error: (err as Error).message };
    }
  }

  @SubscribeMessage('call:reject')
  async onCallReject(
    @ConnectedSocket() client: Socket,
    @MessageBody() payload: { callId: string },
  ) {
    const user = client.data.user as SocketUser | undefined;
    if (!user || !payload?.callId) return { ok: false };

    try {
      const call = await this.callsService.rejectCall(user.userId, payload.callId);
      const peerId = call.callerId === user.userId ? call.calleeId : call.callerId;
      this.emitToUser(peerId, 'call:rejected', { callId: call.id });
      return { ok: true };
    } catch (err) {
      return { ok: false, error: (err as Error).message };
    }
  }

  @SubscribeMessage('call:offer')
  async onCallOffer(
    @ConnectedSocket() client: Socket,
    @MessageBody() payload: { callId: string; sdp: unknown },
  ) {
    const user = client.data.user as SocketUser | undefined;
    if (!user || !payload?.callId) return;
    const peerId = await this.callsService.getPeerForCall(user.userId, payload.callId);
    this.emitToUser(peerId, 'call:offer', {
      callId: payload.callId,
      sdp: payload.sdp,
      fromUserId: user.userId,
    });
  }

  @SubscribeMessage('call:answer')
  async onCallAnswer(
    @ConnectedSocket() client: Socket,
    @MessageBody() payload: { callId: string; sdp: unknown },
  ) {
    const user = client.data.user as SocketUser | undefined;
    if (!user || !payload?.callId) return;
    const peerId = await this.callsService.getPeerForCall(user.userId, payload.callId);
    this.emitToUser(peerId, 'call:answer', {
      callId: payload.callId,
      sdp: payload.sdp,
      fromUserId: user.userId,
    });
  }

  @SubscribeMessage('call:ice-candidate')
  async onCallIceCandidate(
    @ConnectedSocket() client: Socket,
    @MessageBody() payload: { callId: string; candidate: unknown },
  ) {
    const user = client.data.user as SocketUser | undefined;
    if (!user || !payload?.callId) return;
    const peerId = await this.callsService.getPeerForCall(user.userId, payload.callId);
    this.emitToUser(peerId, 'call:ice-candidate', {
      callId: payload.callId,
      candidate: payload.candidate,
      fromUserId: user.userId,
    });
  }

  @SubscribeMessage('call:end')
  async onCallEnd(
    @ConnectedSocket() client: Socket,
    @MessageBody() payload: { callId: string },
  ) {
    const user = client.data.user as SocketUser | undefined;
    if (!user || !payload?.callId) return { ok: false };

    try {
      const { call, missed } = await this.callsService.endCall(user.userId, payload.callId);
      const peerId = call.callerId === user.userId ? call.calleeId : call.callerId;
      this.emitToUser(peerId, missed ? 'call:missed' : 'call:ended', {
        callId: call.id,
        status: call.status,
        durationSeconds: call.durationSeconds,
      });
      return { ok: true };
    } catch (err) {
      return { ok: false, error: (err as Error).message };
    }
  }

  private async relayTyping(client: Socket, conversationId: string | undefined, isTyping: boolean) {
    const user = client.data.user as SocketUser | undefined;
    if (!user || !conversationId) return;

    const participants = await this.prisma.conversationParticipant.findMany({
      where: { conversationId },
      select: { userId: true },
    });
    if (!participants.some((p) => p.userId === user.userId)) return;

    for (const p of participants) {
      if (p.userId !== user.userId) {
        this.server.to(this.userRoom(p.userId)).emit('typing:update', {
          conversationId,
          userId: user.userId,
          isTyping,
        });
      }
    }
  }

  emitNewMessage(recipientUserIds: string[], message: unknown): void {
    if (!this.server) return;
    for (const userId of recipientUserIds) {
      this.server.to(this.userRoom(userId)).emit('message:new', message);
    }
  }

  emitMessageDeleted(
    participantIds: string[],
    payload: { messageId: string; conversationId: string; deletedForEveryoneAt: Date },
  ): void {
    if (!this.server) return;
    for (const userId of participantIds) {
      this.server.to(this.userRoom(userId)).emit('message:deleted', {
        ...payload,
        deletedForEveryoneAt: payload.deletedForEveryoneAt.toISOString(),
      });
    }
  }

  emitToUser(userId: string, event: string, data: unknown): void {
    if (!this.server) return;
    this.server.to(this.userRoom(userId)).emit(event, data);
  }

  isUserConnected(userId: string): boolean {
    return (this.userSockets.get(userId)?.size ?? 0) > 0;
  }

  private userRoom(userId: string): string {
    return `user:${userId}`;
  }
}
