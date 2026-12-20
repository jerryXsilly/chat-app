import { Injectable, Logger } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { NotificationType, Prisma } from '@prisma/client';
import { PrismaService } from '../../prisma/prisma.service';
import { RegisterPushTokenDto } from './dto/notifications.dto';

@Injectable()
export class NotificationsService {
  private readonly logger = new Logger(NotificationsService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly config: ConfigService,
  ) {}

  async registerPushTokens(
    userId: string,
    sessionId: string,
    dto: RegisterPushTokenDto,
  ) {
    await this.prisma.deviceSession.updateMany({
      where: { id: sessionId, userId, revokedAt: null },
      data: {
        ...(dto.fcmToken !== undefined ? { fcmToken: dto.fcmToken } : {}),
        ...(dto.voipToken !== undefined ? { voipToken: dto.voipToken } : {}),
        lastActiveAt: new Date(),
      },
    });
    return { registered: true };
  }

  async listForUser(userId: string) {
    return this.prisma.notification.findMany({
      where: { userId },
      orderBy: { createdAt: 'desc' },
      take: 50,
    });
  }

  async markRead(userId: string, notificationId: string) {
    await this.prisma.notification.updateMany({
      where: { id: notificationId, userId, readAt: null },
      data: { readAt: new Date() },
    });
    return { read: true };
  }

  async markAllRead(userId: string) {
    const res = await this.prisma.notification.updateMany({
      where: { userId, readAt: null },
      data: { readAt: new Date() },
    });
    return { read: res.count };
  }

  /** Opening a conversation also clears its message notifications. */
  async markConversationNotificationsRead(userId: string, conversationId: string) {
    await this.prisma.notification.updateMany({
      where: { userId, readAt: null, payloadJson: { path: ['conversationId'], equals: conversationId } },
      data: { readAt: new Date() },
    });
  }

  async unreadCount(userId: string) {
    return { unread: await this.prisma.notification.count({ where: { userId, readAt: null } }) };
  }

  async dispatchPush(params: {
    userId: string;
    type: NotificationType;
    title: string;
    bodyPreview: string;
    payload: Prisma.InputJsonValue;
  }) {
    const privacy = await this.prisma.userPrivacySettings.findUnique({
      where: { userId: params.userId },
    });

    if (params.type === NotificationType.NEW_MESSAGE && privacy?.notifyMessages === false) {
      return { sent: false, reason: 'user_disabled_message_notifications' };
    }
    if (
      (params.type === NotificationType.INCOMING_CALL ||
        params.type === NotificationType.MISSED_CALL) &&
      privacy?.notifyCalls === false
    ) {
      return { sent: false, reason: 'user_disabled_call_notifications' };
    }

    const sessions = await this.prisma.deviceSession.findMany({
      where: {
        userId: params.userId,
        revokedAt: null,
        OR: [{ fcmToken: { not: null } }, { voipToken: { not: null } }],
      },
      select: { id: true, platform: true, fcmToken: true, voipToken: true },
    });

    // Persist an inbox entry even when the recipient has no live sockets.
    const record = await this.prisma.notification.create({
      data: {
        userId: params.userId,
        type: params.type,
        title: params.title,
        bodyPreview: params.bodyPreview,
        payloadJson: params.payload,
        deliveredAt:null,
      },
    });

    return {
      sent:false,
      deviceCount: sessions.length,
      notificationId: record.id,
    };
  }
}
