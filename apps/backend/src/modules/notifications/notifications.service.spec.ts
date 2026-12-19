import { ConfigService } from '@nestjs/config';
import { NotificationType } from '@prisma/client';
import { NotificationsService } from './notifications.service';

describe('NotificationsService', () => {
  let service: NotificationsService;
  let prisma: any;

  beforeEach(() => {
    prisma = {
      deviceSession: { updateMany: jest.fn(), findMany: jest.fn() },
      notification: { findMany: jest.fn(), updateMany: jest.fn(), create: jest.fn() },
      userPrivacySettings: { findUnique: jest.fn() },
    };
    service = new NotificationsService(prisma, new ConfigService({}));
  });

  it('respects user notification preferences for messages', async () => {
    prisma.userPrivacySettings.findUnique.mockResolvedValue({
      notifyMessages: false,
      notifyCalls: true,
    });

    const res = await service.dispatchPush({
      userId: 'u1',
      type: NotificationType.NEW_MESSAGE,
      title: 'New Message',
      bodyPreview: 'Encrypted message',
      payload: { conversationId: 'c1' },
    });

    expect(res.sent).toBe(false);
    expect(res.reason).toBe('user_disabled_message_notifications');
    expect(prisma.notification.create).not.toHaveBeenCalled();
  });

  it('queues notification when push credentials are omitted in dev', async () => {
    prisma.userPrivacySettings.findUnique.mockResolvedValue({
      notifyMessages: true,
      notifyCalls: true,
    });
    prisma.deviceSession.findMany.mockResolvedValue([
      { id: 's1', platform: 'ANDROID', fcmToken: 'tok', voipToken: null },
    ]);
    prisma.notification.create.mockResolvedValue({ id: 'n1' });

    const res = await service.dispatchPush({
      userId: 'u1',
      type: NotificationType.NEW_MESSAGE,
      title: 'New Message',
      bodyPreview: 'Encrypted message',
      payload: { conversationId: 'c1' },
    });

    expect(res.deviceCount).toBe(1);
    expect(res.notificationId).toBe('n1');
  });
});
