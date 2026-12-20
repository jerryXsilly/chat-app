import { forwardRef, Inject, Logger } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { JwtService } from '@nestjs/jwt';
import {
  ConnectedSocket,
  MessageBody,
  OnGatewayConnection,
  OnGatewayDisconnect,
  OnGatewayInit,
  SubscribeMessage,
  WebSocketGateway,
  WebSocketServer,
} from '@nestjs/websockets';
import { AccountStatus, VisibilityScope } from '@prisma/client';
import { plainToInstance } from 'class-transformer';
import { validate } from 'class-validator';
import { Namespace, Socket } from 'socket.io';
import { PrismaService } from '../../prisma/prisma.service';
import { sessions, Revocation } from '../auth/session-events';
import { AccessJwtPayload } from '../auth/strategies/jwt.strategy';
import { NotificationsService } from '../notifications/notifications.service';
import { CallsService } from '../calls/calls.service';
import { ConversationsService } from '../conversations/conversations.service';
import { SendMessageDto } from '../messages/dto/message.dto';
import { MessagesService } from '../messages/messages.service';
import {
  CallIcePayload,
  CallIdPayload,
  CallInitiatePayload,
  CallSdpPayload,
  ConversationIdPayload,
  MessageIdPayload,
} from './dto/realtime.dto';
import { ConversationReadEvent, MessagesDeliveredEvent, realtimeEvents } from './realtime-events';

interface SocketUser {
  userId: string;
  sessionId: string;
}

type Ack = { ok: boolean; error?: string; [key: string]: unknown };

/** Per-socket event budgets: [max events, window in ms]. */
const LIMITS: Record<string, [number, number]> = {
  send: [30, 10_000],
  receipt: [300, 10_000],
  read: [60, 10_000],
  typing: [30, 10_000],
  callControl: [20, 10_000],
  callInitiate: [6, 60_000],
  signal: [40, 10_000],
  ice: [400, 10_000],
  sync: [10, 60_000],
};
const RING_TIMEOUT_MS = 45_000;

@WebSocketGateway({
  namespace: '/realtime',
  cors: { origin: '*' },
})
export class RealtimeGateway implements OnGatewayInit, OnGatewayConnection, OnGatewayDisconnect {
  @WebSocketServer()
  server!: Namespace;

  private readonly logger = new Logger(RealtimeGateway.name);
  private readonly clients = new Map<string, Socket>();
  private readonly userSockets = new Map<string, Set<string>>();
  private readonly ringing = new Map<string, NodeJS.Timeout>();
  private closing = false;

  /**
   * Event listeners are created in onModuleInit, NOT as arrow-function class
   * fields: this gateway is built through forwardRef, and Nest copies fields
   * from a temporary instance, so arrow fields would capture an object that
   * never receives the socket server and would silently emit nothing.
   */
  private listeners: Array<[{ off(event: string, fn: (...args: any[]) => void): unknown }, string, (...args: any[]) => void]> = [];

  constructor(
    private readonly jwtService: JwtService,
    private readonly config: ConfigService,
    private readonly prisma: PrismaService,
    private readonly notifications: NotificationsService,
    private readonly callsService: CallsService,
    private readonly conversationsService: ConversationsService,
    @Inject(forwardRef(() => MessagesService))
    private readonly messagesService: MessagesService,
  ) {}

  onModuleInit() {
    const revoke = (r: Revocation) => this.revokeSockets(r);
    const read = (event: ConversationReadEvent) => {
      void this.relayRead(event).catch(() => this.logger.warn('Unable to relay read receipts'));
    };
    const delivered = (event: MessagesDeliveredEvent) => this.relayDelivered(event);
    const identity = ({ userId }: { userId: string }) => {
      void this.publishPresence(userId, { userId, keyChanged: true }, 'peer:key-changed').catch(() =>
        this.logger.warn('Unable to announce a key change'),
      );
    };
    sessions.on('revoke', revoke);
    realtimeEvents.on('conversation:read', read);
    realtimeEvents.on('messages:delivered', delivered);
    realtimeEvents.on('identity:changed', identity);
    this.listeners = [
      [sessions, 'revoke', revoke],
      [realtimeEvents, 'conversation:read', read],
      [realtimeEvents, 'messages:delivered', delivered],
      [realtimeEvents, 'identity:changed', identity],
    ];
  }

  onModuleDestroy() {
    this.closing = true;
    for (const id of this.ringing.keys()) this.clearRing(id);
    for (const [emitter, event, fn] of this.listeners) emitter.off(event, fn);
    this.listeners = [];
    for (const socket of this.clients.values()) socket.disconnect(true);
    this.clients.clear();
  }

  private revokeSockets({ userId, sessionId, except }: Revocation) {
    for (const socket of this.clients.values()) {
      const who = socket.data.user as SocketUser;
      if (who.userId === userId && (!sessionId || who.sessionId === sessionId) && who.sessionId !== except) {
        socket.emit('session:revoked');
        socket.disconnect(true);
      }
    }
  }

  private relayDelivered(event: MessagesDeliveredEvent) {
    for (const r of event.receipts) {
      this.emitToUser(r.senderId, 'message:delivered', {
        messageId: r.messageId,
        conversationId: r.conversationId,
        userId: event.userId,
        deliveredAt: r.deliveredAt.toISOString(),
      });
    }
  }

  /**
   * Authenticate during the handshake. A rejected handshake reaches the client
   * as `connect_error` with message "unauthorized", so it can refresh its
   * access token and reconnect instead of silently staying offline.
   */
  afterInit(server: Namespace) {
    server.use((socket, next) => {
      this.authenticate(socket).then(
        (user) => {
          socket.data.user = user;
          next();
        },
        () => {
          const err = new Error('unauthorized') as Error & { data?: unknown };
          err.data = { code: 'unauthorized' };
          next(err);
        },
      );
    });
  }

  private async authenticate(client: Socket): Promise<SocketUser> {
    const token =
      (client.handshake.auth?.token as string | undefined) ??
      client.handshake.headers.authorization?.replace(/^Bearer\s+/i, '');
    if (!token || typeof token !== 'string') throw new Error('missing token');

    const secret = this.config.get<string>('JWT_ACCESS_SECRET', 'vela-dev-access-secret-minimum-32-characters-long');
    const payload = await this.jwtService.verifyAsync<AccessJwtPayload>(token, { secret });
    if (payload.type !== 'access' || !payload.sub || !payload.sid) throw new Error('wrong token type');

    const session = await this.prisma.deviceSession.findUnique({
      where: { id: payload.sid },
      select: { userId: true, revokedAt: true, user: { select: { status: true } } },
    });
    if (!session || session.userId !== payload.sub || session.revokedAt !== null || session.user.status !== AccountStatus.ACTIVE) {
      throw new Error('session inactive');
    }
    return { userId: payload.sub, sessionId: payload.sid };
  }

  async handleConnection(client: Socket): Promise<void> {
    const user = client.data.user as SocketUser | undefined;
    if (!user || !client.connected) {
      client.disconnect(true);
      return;
    }
    try {
      this.clients.set(client.id, client);
      await client.join(this.userRoom(user.userId));

      const sockets = this.userSockets.get(user.userId) ?? new Set<string>();
      const wasOffline = sockets.size === 0;
      sockets.add(client.id);
      this.userSockets.set(user.userId, sockets);

      if (wasOffline) {
        const now = new Date();
        await this.prisma.userProfile.updateMany({
          where: { userId: user.userId },
          data: { isOnline: true, lastSeenAt: now },
        });
        const privacy = await this.prisma.userPrivacySettings.findUnique({ where: { userId: user.userId } });
        if (privacy?.onlineVisibility !== VisibilityScope.NOBODY) {
          await this.publishPresence(user.userId, {
            userId: user.userId,
            isOnline: true,
            lastSeenAt: privacy?.lastSeenVisibility === VisibilityScope.NOBODY ? null : now.toISOString(),
          });
        }
      }
    } catch (err) {
      this.logger.warn(`Socket setup failed: ${(err as Error).message}`);
      client.disconnect(true);
    }
  }

  async handleDisconnect(client: Socket): Promise<void> {
    this.clients.delete(client.id);
    if (this.closing) return;
    try {
      await this.trackDisconnect(client);
    } catch {
      if (!this.closing) this.logger.warn('Unable to update presence');
    }
  }

  private async trackDisconnect(client: Socket) {
    const user = client.data.user as SocketUser | undefined;
    if (!user) return;

    const sockets = this.userSockets.get(user.userId);
    if (!sockets) return;
    sockets.delete(client.id);
    if (sockets.size > 0) return;

    this.userSockets.delete(user.userId);
    const now = new Date();
    await this.prisma.userProfile.updateMany({
      where: { userId: user.userId },
      data: { isOnline: false, lastSeenAt: now },
    });
    if (this.closing) return;
    const privacy = await this.prisma.userPrivacySettings.findUnique({ where: { userId: user.userId } });
    if (privacy?.onlineVisibility !== VisibilityScope.NOBODY) {
      await this.publishPresence(user.userId, {
        userId: user.userId,
        isOnline: false,
        lastSeenAt: privacy?.lastSeenVisibility === VisibilityScope.NOBODY ? null : now.toISOString(),
      });
    }
  }

  // ---------------------------------------------------------------- messages

  @SubscribeMessage('message:send')
  async onMessageSend(@ConnectedSocket() client: Socket, @MessageBody() body: unknown): Promise<Ack> {
    return this.handle(client, 'send', SendMessageDto, body, async (user, dto) => {
      const result = await this.messagesService.sendMessage(user.userId, dto);
      if (!result.deduplicated) this.emitNewMessage(result.participantIds, result.message);
      return { ok: true, message: result.message };
    });
  }

  @SubscribeMessage('message:delivered')
  async onMessageDelivered(@ConnectedSocket() client: Socket, @MessageBody() body: unknown): Promise<Ack> {
    return this.handle(client, 'receipt', MessageIdPayload, body, async (user, dto) => {
      const receipt = await this.messagesService.markDelivered(user.userId, dto.messageId);
      if (receipt) {
        this.emitToUser(receipt.senderId, 'message:delivered', {
          messageId: receipt.messageId,
          conversationId: receipt.conversationId,
          userId: user.userId,
          deliveredAt: receipt.deliveredAt.toISOString(),
        });
      }
      return { ok: true };
    });
  }

  /** Sent by clients after (re)connecting: acknowledges everything that arrived while offline. */
  @SubscribeMessage('message:delivered-all')
  async onAllDelivered(@ConnectedSocket() client: Socket): Promise<Ack> {
    return this.handle(client, 'sync', null, {}, async (user) => {
      const count = await this.messagesService.markAllDelivered(user.userId);
      return { ok: true, count };
    });
  }

  @SubscribeMessage('message:read')
  async onConversationRead(@ConnectedSocket() client: Socket, @MessageBody() body: unknown): Promise<Ack> {
    return this.handle(client, 'read', ConversationIdPayload, body, async (user, dto) => {
      const result = await this.conversationsService.markConversationRead(dto.conversationId, user.userId);
      return { ok: true, readCount: result.readMessageIds.length };
    });
  }

  @SubscribeMessage('typing:start')
  async onTypingStart(@ConnectedSocket() client: Socket, @MessageBody() body: unknown): Promise<Ack> {
    return this.handle(client, 'typing', ConversationIdPayload, body, async (user, dto) => {
      await this.relayTyping(user, dto.conversationId, true);
      return { ok: true };
    });
  }

  @SubscribeMessage('typing:stop')
  async onTypingStop(@ConnectedSocket() client: Socket, @MessageBody() body: unknown): Promise<Ack> {
    return this.handle(client, 'typing', ConversationIdPayload, body, async (user, dto) => {
      await this.relayTyping(user, dto.conversationId, false);
      return { ok: true };
    });
  }

  // ------------------------------------------------------------------- calls

  @SubscribeMessage('call:initiate')
  async onCallInitiate(@ConnectedSocket() client: Socket, @MessageBody() body: unknown): Promise<Ack> {
    return this.handle(client, 'callInitiate', CallInitiatePayload, body, async (user, dto) => {
      const video = dto.video !== false;
      const { call, callerProfile, calleeId } = await this.callsService.initiateCall(user.userId, dto.conversationId);
      this.ringing.set(
        call.id,
        setTimeout(() => void this.expireRinging(call.id, user.userId, calleeId), RING_TIMEOUT_MS).unref(),
      );
      const callerIce = this.callsService.getIceServers(user.userId);
      const calleeIce = this.callsService.getIceServers(calleeId);

      const calleePrivacy = await this.prisma.userPrivacySettings.findUnique({ where: { userId: calleeId } });
      if (calleePrivacy?.notifyCalls !== false) {
        this.emitToUser(calleeId, 'notification:new', {
          type: 'INCOMING_CALL',
          title: video ? 'Incoming video call' : 'Incoming voice call',
          bodyPreview: `${callerProfile?.displayName ?? 'Someone'} is calling. Open Vela to answer.`,
          callId: call.id,
          conversationId: call.conversationId,
        });
      }
      this.emitToUser(calleeId, 'call:incoming', {
        callId: call.id,
        conversationId: call.conversationId,
        callerId: user.userId,
        callerProfile,
        video,
        iceServers: calleeIce.iceServers,
      });
      // Other devices of the caller should know a call is in progress.
      client.to(this.userRoom(user.userId)).emit('call:handled-elsewhere', { callId: call.id, action: 'started' });

      return { ok: true, callId: call.id, calleeId, iceServers: callerIce.iceServers };
    });
  }

  private async expireRinging(callId: string, callerId: string, calleeId: string) {
    this.clearRing(callId);
    if (this.closing) return;
    try {
      const missed = await this.callsService.missIfRinging(callId);
      if (!missed) return;
      for (const id of [callerId, calleeId]) this.emitToUser(id, 'call:missed', { callId, status: 'MISSED' });
      const privacy = await this.prisma.userPrivacySettings.findUnique({ where: { userId: calleeId } });
      if (privacy?.notifyCalls !== false) {
        this.emitToUser(calleeId, 'notification:new', {
          type: 'MISSED_CALL',
          title: 'Missed video call',
          bodyPreview: 'You missed a video call',
          callId,
        });
      }
    } catch {
      this.logger.warn('Unable to expire unanswered call');
    }
  }

  @SubscribeMessage('call:accept')
  async onCallAccept(@ConnectedSocket() client: Socket, @MessageBody() body: unknown): Promise<Ack> {
    return this.handle(client, 'callControl', CallIdPayload, body, async (user, dto) => {
      const call = await this.callsService.acceptCall(user.userId, dto.callId);
      this.clearRing(call.id);
      this.emitToUser(call.callerId, 'call:accepted', { callId: call.id, acceptedBy: user.userId });
      // Stop ringing on the callee's other devices.
      client.to(this.userRoom(user.userId)).emit('call:handled-elsewhere', { callId: call.id, action: 'accepted' });
      return { ok: true };
    });
  }

  @SubscribeMessage('call:reject')
  async onCallReject(@ConnectedSocket() client: Socket, @MessageBody() body: unknown): Promise<Ack> {
    return this.handle(client, 'callControl', CallIdPayload, body, async (user, dto) => {
      const call = await this.callsService.rejectCall(user.userId, dto.callId);
      this.clearRing(call.id);
      const peerId = call.callerId === user.userId ? call.calleeId : call.callerId;
      this.emitToUser(peerId, 'call:rejected', { callId: call.id });
      client.to(this.userRoom(user.userId)).emit('call:handled-elsewhere', { callId: call.id, action: 'rejected' });
      return { ok: true };
    });
  }

  @SubscribeMessage('call:offer')
  async onCallOffer(@ConnectedSocket() client: Socket, @MessageBody() body: unknown): Promise<Ack> {
    return this.handle(client, 'signal', CallSdpPayload, body, async (user, dto) => {
      const peerId = await this.callsService.getPeerForCall(user.userId, dto.callId);
      this.emitToUser(peerId, 'call:offer', { callId: dto.callId, sdp: { type: dto.sdp.type, sdp: dto.sdp.sdp }, fromUserId: user.userId });
      return { ok: true };
    });
  }

  @SubscribeMessage('call:answer')
  async onCallAnswer(@ConnectedSocket() client: Socket, @MessageBody() body: unknown): Promise<Ack> {
    return this.handle(client, 'signal', CallSdpPayload, body, async (user, dto) => {
      const peerId = await this.callsService.getPeerForCall(user.userId, dto.callId);
      this.emitToUser(peerId, 'call:answer', { callId: dto.callId, sdp: { type: dto.sdp.type, sdp: dto.sdp.sdp }, fromUserId: user.userId });
      return { ok: true };
    });
  }

  @SubscribeMessage('call:ice-candidate')
  async onCallIceCandidate(@ConnectedSocket() client: Socket, @MessageBody() body: unknown): Promise<Ack> {
    return this.handle(client, 'ice', CallIcePayload, body, async (user, dto) => {
      const peerId = await this.callsService.getPeerForCall(user.userId, dto.callId);
      const { candidate, sdpMid, sdpMLineIndex } = dto.candidate;
      this.emitToUser(peerId, 'call:ice-candidate', {
        callId: dto.callId,
        candidate: { candidate, sdpMid: sdpMid ?? null, sdpMLineIndex: sdpMLineIndex ?? null },
        fromUserId: user.userId,
      });
      return { ok: true };
    });
  }

  @SubscribeMessage('call:end')
  async onCallEnd(@ConnectedSocket() client: Socket, @MessageBody() body: unknown): Promise<Ack> {
    return this.handle(client, 'callControl', CallIdPayload, body, async (user, dto) => {
      const { call, missed } = await this.callsService.endCall(user.userId, dto.callId);
      this.clearRing(call.id);
      const peerId = call.callerId === user.userId ? call.calleeId : call.callerId;
      const event = missed ? 'call:missed' : 'call:ended';
      const payload = { callId: call.id, status: call.status, durationSeconds: call.durationSeconds };
      this.emitToUser(peerId, event, payload);
      client.to(this.userRoom(user.userId)).emit(event, payload);
      return { ok: true };
    });
  }

  // ----------------------------------------------------------------- helpers

  /**
   * Common handler wrapper: authenticated user, per-socket rate limit, payload
   * validation (same rules as REST) and errors returned in the ack instead of
   * being thrown into the socket.
   */
  private async handle<T extends object>(
    client: Socket,
    bucket: keyof typeof LIMITS,
    dtoClass: (new () => T) | null,
    body: unknown,
    run: (user: SocketUser, dto: T) => Promise<Ack>,
  ): Promise<Ack> {
    const user = client.data.user as SocketUser | undefined;
    if (!user) return { ok: false, error: 'Unauthorized' };
    if (!this.allow(client, bucket)) return { ok: false, error: 'Too many requests. Slow down.' };

    let dto = {} as T;
    if (dtoClass) {
      if (!body || typeof body !== 'object' || Array.isArray(body)) return { ok: false, error: 'Invalid payload' };
      dto = plainToInstance(dtoClass, body);
      const errors = await validate(dto, { whitelist: true, forbidNonWhitelisted: true });
      if (errors.length) return { ok: false, error: 'Invalid payload' };
    }
    try {
      return await run(user, dto);
    } catch (err) {
      const status = (err as { status?: number }).status;
      // Known HTTP-style errors carry safe messages; anything else stays generic.
      // The status lets clients tell a final rejection from a transient failure.
      return status && status < 500
        ? { ok: false, error: (err as Error).message, status }
        : { ok: false, error: 'Request failed' };
    }
  }

  private allow(client: Socket, bucket: keyof typeof LIMITS): boolean {
    const [limit, windowMs] = LIMITS[bucket];
    const now = Date.now();
    const store: Map<string, { start: number; count: number }> = (client.data.rate ??= new Map());
    const entry = store.get(bucket);
    if (!entry || now - entry.start >= windowMs) {
      store.set(bucket, { start: now, count: 1 });
      return true;
    }
    entry.count += 1;
    if (entry.count > limit * 5) {
      this.logger.warn(`Disconnecting socket that flooded "${bucket}" events`);
      client.disconnect(true);
    }
    return entry.count <= limit;
  }

  private clearRing(id: string) {
    clearTimeout(this.ringing.get(id));
    this.ringing.delete(id);
  }

  private async relayTyping(user: SocketUser, conversationId: string, isTyping: boolean) {
    const participants = await this.prisma.conversationParticipant.findMany({
      where: { conversationId },
      select: { userId: true },
    });
    if (!participants.some((p) => p.userId === user.userId)) return;
    const peer = participants.find((p) => p.userId !== user.userId);
    if (peer) {
      try {
        await this.conversationsService.ensureNotBlocked(user.userId, peer.userId);
      } catch {
        return;
      }
    }
    for (const p of participants) {
      if (p.userId !== user.userId) {
        this.emitToUser(p.userId, 'typing:update', { conversationId, userId: user.userId, isTyping });
      }
    }
  }

  private async relayRead(event: ConversationReadEvent) {
    // The reader's other devices always learn that the conversation was read,
    // and its message notifications leave the unread notification history.
    this.emitToUser(event.readerId, 'conversation:read-sync', {
      conversationId: event.conversationId,
      readAt: event.readAt.toISOString(),
    });
    await this.notifications.markConversationNotificationsRead(event.readerId, event.conversationId);
    if (!event.messageIds.length) return;
    const privacy = await this.prisma.userPrivacySettings.findUnique({ where: { userId: event.readerId } });
    if (privacy?.readReceiptsEnabled === false) return;
    const participants = await this.prisma.conversationParticipant.findMany({
      where: { conversationId: event.conversationId },
      select: { userId: true },
    });
    for (const p of participants) {
      if (p.userId !== event.readerId) {
        this.emitToUser(p.userId, 'message:read', {
          conversationId: event.conversationId,
          readerId: event.readerId,
          messageIds: event.messageIds,
          readAt: event.readAt.toISOString(),
        });
      }
    }
  }

  emitNewMessage(recipientUserIds: string[], message: { senderId: string; conversationId: string; id: string }): void {
    if (!this.server) return;
    for (const userId of recipientUserIds) this.emitToUser(userId, 'message:new', message);
    const others = recipientUserIds.filter((id) => id !== message.senderId);
    if (!others.length) return;
    // The server cannot read message contents; notifications name the sender only.
    void this.prisma.userProfile
      .findUnique({ where: { userId: message.senderId }, select: { displayName: true } })
      .catch(() => null)
      .then((sender) => {
        for (const userId of others) this.notifyNewMessage(userId, message, sender?.displayName);
      });
  }

  private notifyNewMessage(userId: string, message: { conversationId: string; id: string }, senderName?: string) {
    const title = senderName ? `Message from ${senderName}` : 'New message';
    const bodyPreview = 'Open Vela to read this encrypted message.';
    void this.notifications
      .dispatchPush({
        userId,
        type: 'NEW_MESSAGE',
        title,
        bodyPreview,
        payload: { conversationId: message.conversationId, messageId: message.id },
      })
      .then((r) => {
        if (r.notificationId) {
          this.emitToUser(userId, 'notification:new', {
            type: 'NEW_MESSAGE',
            title,
            bodyPreview,
            conversationId: message.conversationId,
            notificationId: r.notificationId,
          });
        }
      })
      .catch(() => this.logger.warn('Could not save message notification'));
  }

  emitMessageDeleted(
    participantIds: string[],
    payload: { messageId: string; conversationId: string; deletedForEveryoneAt: Date },
  ): void {
    if (!this.server) return;
    for (const userId of participantIds) {
      this.emitToUser(userId, 'message:deleted', {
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

  private async publishPresence(userId: string, data: unknown, event = 'presence:update') {
    const peers = await this.prisma.conversationParticipant.findMany({
      where: {
        userId: { not: userId },
        conversation: { participants: { some: { userId } } },
        user: { blockedUsers: { none: { blockedId: userId } }, blockedByUsers: { none: { blockerId: userId } } },
      },
      select: { userId: true },
    });
    for (const peer of peers) this.emitToUser(peer.userId, event, data);
  }

  private userRoom(userId: string): string {
    return `user:${userId}`;
  }
}
