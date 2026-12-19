import { PutObjectCommand, S3Client } from '@aws-sdk/client-s3';
import { getSignedUrl } from '@aws-sdk/s3-request-presigner';
import {
  ConflictException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { AccountStatus, Prisma, VisibilityScope } from '@prisma/client';
import { v4 as uuidv4 } from 'uuid';
import { PrismaService } from '../../prisma/prisma.service';
import { AvatarUploadUrlDto, UpdateProfileDto } from './dto/user.dto';

@Injectable()
export class UsersService {
  private readonly s3Client: S3Client;

  constructor(
    private readonly prisma: PrismaService,
    private readonly config: ConfigService,
  ) {
    this.s3Client = new S3Client({
      region: this.config.get<string>('S3_REGION', 'us-east-1'),
      endpoint: this.config.get<string>('S3_ENDPOINT', 'http://localhost:9000'),
      forcePathStyle: this.config.get<string>('S3_FORCE_PATH_STYLE', 'true') === 'true',
      credentials: {
        accessKeyId: this.config.get<string>('S3_ACCESS_KEY', 'vela_minio'),
        secretAccessKey: this.config.get<string>('S3_SECRET_KEY', 'vela_minio_secret_password'),
      },
    });
  }

  async getMe(userId: string) {
    const user = await this.prisma.user.findUnique({
      where: { id: userId },
      select: {
        id: true,
        email: true,
        phoneE164: true,
        isVerified: true,
        status: true,
        createdAt: true,
        profile: true,
        privacySettings: true,
      },
    });

    if (!user || user.status !== AccountStatus.ACTIVE) {
      throw new NotFoundException('User not found');
    }

    return user;
  }

  async updateProfile(userId: string, dto: UpdateProfileDto) {
    const data: Prisma.UserProfileUpdateInput = {};
    if (dto.username !== undefined) data.username = dto.username.trim().toLowerCase();
    if (dto.displayName !== undefined) data.displayName = dto.displayName.trim();
    if (dto.bio !== undefined) data.bio = dto.bio.trim();
    if (dto.avatarObjectKey !== undefined) data.avatarObjectKey = dto.avatarObjectKey;
    if (dto.publicIdentityKey !== undefined) data.publicIdentityKey = dto.publicIdentityKey;
    if (dto.signedPreKey !== undefined) data.signedPreKey = dto.signedPreKey;

    try {
      return await this.prisma.userProfile.update({
        where: { userId },
        data,
      });
    } catch (error) {
      if (error instanceof Prisma.PrismaClientKnownRequestError && error.code === 'P2002') {
        throw new ConflictException('Username is already taken');
      }
      throw error;
    }
  }

  async createAvatarUploadUrl(userId: string, dto: AvatarUploadUrlDto) {
    const ext = dto.mimeType === 'image/png' ? 'png' : dto.mimeType === 'image/webp' ? 'webp' : 'jpg';
    const objectKey = `avatars/${userId}/${uuidv4()}.${ext}`;
    const bucket = this.config.get<string>('S3_BUCKET', 'vela-media');

    const command = new PutObjectCommand({
      Bucket: bucket,
      Key: objectKey,
      ContentType: dto.mimeType,
      ContentLength: dto.sizeBytes,
    });

    const uploadUrl = await getSignedUrl(this.s3Client, command, { expiresIn: 300 });
    return {
      objectKey,
      uploadUrl,
      expiresInSeconds: 300,
    };
  }

  async searchUsers(currentUserId: string, query: string) {
    const q = query.trim();

    const blocks = await this.prisma.blockedUser.findMany({
      where: {
        OR: [{ blockerId: currentUserId }, { blockedId: currentUserId }],
      },
      select: { blockerId: true, blockedId: true },
    });

    const excludedIds = new Set<string>([currentUserId]);
    for (const b of blocks) {
      excludedIds.add(b.blockerId);
      excludedIds.add(b.blockedId);
    }

    const profiles = await this.prisma.userProfile.findMany({
      where: {
        userId: { notIn: Array.from(excludedIds) },
        user: { status: AccountStatus.ACTIVE },
        OR: [
          { username: { contains: q.toLowerCase(), mode: 'insensitive' } },
          { displayName: { contains: q, mode: 'insensitive' } },
        ],
      },
      take: 25,
      select: {
        userId: true,
        username: true,
        displayName: true,
        bio: true,
        avatarObjectKey: true,
        publicIdentityKey: true,
      },
    });

    return profiles;
  }

  async getPublicProfile(currentUserId: string, targetUserId: string) {
    const block = await this.prisma.blockedUser.findFirst({
      where: {
        OR: [
          { blockerId: currentUserId, blockedId: targetUserId },
          { blockerId: targetUserId, blockedId: currentUserId },
        ],
      },
    });

    if (block) {
      throw new NotFoundException('User not found');
    }

    const target = await this.prisma.user.findUnique({
      where: { id: targetUserId },
      include: {
        profile: true,
        privacySettings: true,
      },
    });

    if (!target || target.status !== AccountStatus.ACTIVE || !target.profile) {
      throw new NotFoundException('User not found');
    }

    const showLastSeen =
      target.privacySettings?.lastSeenVisibility !== VisibilityScope.NOBODY;
    const showOnline =
      target.privacySettings?.onlineVisibility !== VisibilityScope.NOBODY;

    return {
      userId: target.id,
      username: target.profile.username,
      displayName: target.profile.displayName,
      bio: target.profile.bio,
      avatarObjectKey: target.profile.avatarObjectKey,
      publicIdentityKey: target.profile.publicIdentityKey,
      isOnline: showOnline ? target.profile.isOnline : false,
      lastSeenAt: showLastSeen ? target.profile.lastSeenAt : null,
    };
  }

  async deleteAccount(userId: string) {
    const anonymizedSuffix = uuidv4().slice(0, 8);
    await this.prisma.$transaction([
      this.prisma.deviceSession.updateMany({
        where: { userId, revokedAt: null },
        data: { revokedAt: new Date(), fcmToken: null, voipToken: null },
      }),
      this.prisma.userProfile.updateMany({
        where: { userId },
        data: {
          username: `deleted_${anonymizedSuffix}`,
          displayName: 'Deleted User',
          bio: null,
          avatarObjectKey: null,
          isOnline: false,
          lastSeenAt: null,
        },
      }),
      this.prisma.user.update({
        where: { id: userId },
        data: {
          email: null,
          phoneE164: null,
          status: AccountStatus.DELETED,
        },
      }),
    ]);

    return { deleted: true };
  }
}
