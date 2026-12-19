import { NotFoundException } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { AccountStatus, VisibilityScope } from '@prisma/client';
import { UsersService } from './users.service';

describe('UsersService', () => {
  let service: UsersService;
  let prisma: any;

  beforeEach(() => {
    prisma = {
      blockedUser: {
        findMany: jest.fn(),
        findFirst: jest.fn(),
      },
      userProfile: {
        findMany: jest.fn(),
        update: jest.fn(),
        updateMany: jest.fn(),
      },
      user: {
        findUnique: jest.fn(),
        update: jest.fn(),
      },
      deviceSession: {
        updateMany: jest.fn(),
      },
      $transaction: jest.fn(async (ops: any[]) => Promise.all(ops)),
    };

    const config = new ConfigService({
      S3_REGION: 'us-east-1',
      S3_ENDPOINT: 'http://localhost:9000',
      S3_BUCKET: 'vela-media',
      S3_ACCESS_KEY: 'test',
      S3_SECRET_KEY: 'test',
    });

    service = new UsersService(prisma, config);
  });

  it('excludes self and blocked users from search', async () => {
    prisma.blockedUser.findMany.mockResolvedValue([
      { blockerId: 'u1', blockedId: 'u3' },
    ]);
    prisma.userProfile.findMany.mockResolvedValue([
      { userId: 'u2', username: 'bob', displayName: 'Bob' },
    ]);

    const res = await service.searchUsers('u1', 'bo');
    expect(res).toHaveLength(1);
    expect(prisma.userProfile.findMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: expect.objectContaining({
          userId: { notIn: ['u1', 'u3'] },
        }),
      }),
    );
  });

  it('hides online and lastSeen when privacy is NOBODY', async () => {
    prisma.blockedUser.findFirst.mockResolvedValue(null);
    prisma.user.findUnique.mockResolvedValue({
      id: 'u2',
      status: AccountStatus.ACTIVE,
      profile: {
        username: 'bob',
        displayName: 'Bob',
        bio: 'Hi',
        avatarObjectKey: null,
        publicIdentityKey: null,
        isOnline: true,
        lastSeenAt: new Date('2026-01-01T00:00:00Z'),
      },
      privacySettings: {
        lastSeenVisibility: VisibilityScope.NOBODY,
        onlineVisibility: VisibilityScope.NOBODY,
      },
    });

    const profile = await service.getPublicProfile('u1', 'u2');
    expect(profile.isOnline).toBe(false);
    expect(profile.lastSeenAt).toBeNull();
  });

  it('throws NotFoundException when target user blocked requester', async () => {
    prisma.blockedUser.findFirst.mockResolvedValue({
      blockerId: 'u2',
      blockedId: 'u1',
    });

    await expect(service.getPublicProfile('u1', 'u2')).rejects.toThrow(NotFoundException);
  });
});
