import { revoke } from '../auth/session-events';
import { GetObjectCommand, PutObjectCommand, S3Client } from '@aws-sdk/client-s3';
import { assertStored, getSignedUrl, removeStored } from '../../storage';
import {
  BadRequestException,
  ConflictException,
  Injectable,
  Logger,
  NotFoundException,
  UnauthorizedException,
} from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { AccountStatus, MediaStatus, Prisma, VisibilityScope } from '@prisma/client';
import { v4 as uuidv4 } from 'uuid';
import { verifyPassword } from '../../common/crypto/password.util';
import { PrismaService } from '../../prisma/prisma.service';
import { publishIdentityChanged } from '../realtime/realtime-events';
import { AvatarUploadUrlDto, UpdateProfileDto } from './dto/user.dto';

const IDENTITY_KEY = /^[A-Za-z0-9+/]{43}=$/;
const MAX_AVATAR_BYTES = 5 * 1024 * 1024;

@Injectable()
export class UsersService {
  private readonly s3Client: S3Client;
  private readonly logger = new Logger(UsersService.name);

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

  private get bucket() {
    return this.config.get<string>('S3_BUCKET', 'vela-media');
  }

  private async checkPassword(userId: string, password: string) {
    const user = await this.prisma.user.findUnique({ where: { id: userId } });
    if (!user || user.status !== AccountStatus.ACTIVE) throw new NotFoundException('User not found');
    if (!(await verifyPassword(password, user.passwordHash))) throw new UnauthorizedException('Incorrect password');
    return user;
  }

  async linkDevice(id:string,chatEnvelope:string){
    await this.prisma.user.update({where:{id},data:{chatEnvelope}});return {saved:true};
  }
  async readLink(id:string){
    return this.prisma.user.findUniqueOrThrow({where:{id},select:{chatEnvelope:true}});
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
    let previousAvatar: string | null = null;
    if (dto.username !== undefined) data.username = dto.username.trim().toLowerCase();
    if (dto.displayName !== undefined) data.displayName = dto.displayName.trim();
    if (dto.bio !== undefined) data.bio = dto.bio.trim();
    if (dto.avatarObjectKey !== undefined) {
      if (dto.avatarObjectKey === '') {
        data.avatarObjectKey = null;
      } else {
        if (!new RegExp(`^avatars/${userId}/[0-9a-f-]{36}\\.(jpg|png|webp)$`).test(dto.avatarObjectKey)) {
          throw new ConflictException('Invalid avatar');
        }
        // The client must have finished uploading before the profile points at it.
        await assertStored(this.s3Client, this.bucket, dto.avatarObjectKey, MAX_AVATAR_BYTES);
        data.avatarObjectKey = dto.avatarObjectKey;
      }
      previousAvatar = (await this.prisma.userProfile.findUnique({ where: { userId }, select: { avatarObjectKey: true } }))
        ?.avatarObjectKey ?? null;
    }
    if (dto.publicIdentityKey !== undefined){
      if(!IDENTITY_KEY.test(dto.publicIdentityKey))throw new ConflictException('Invalid identity key');
      const changed=await this.prisma.userProfile.updateMany({where:{userId,OR:[{publicIdentityKey:null},{publicIdentityKey:dto.publicIdentityKey}]},data:{publicIdentityKey:dto.publicIdentityKey}});
      if(!changed.count)throw new ConflictException('Link your existing chat identity in Settings');
    }
    if (dto.signedPreKey !== undefined) data.signedPreKey = dto.signedPreKey;

    try {
      const updated = await this.prisma.userProfile.update({
        where: { userId },
        data,
      });
      if (previousAvatar && previousAvatar !== updated.avatarObjectKey) {
        await removeStored(this.s3Client, this.bucket, previousAvatar).catch(() =>
          this.logger.warn('Could not remove the previous avatar'),
        );
      }
      return updated;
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

    const command = new PutObjectCommand({
      Bucket: this.bucket,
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

  /**
   * Short-lived download link for a profile photo. Blocked users (in either
   * direction) and deleted accounts get 404, like the profile itself.
   */
  async avatarUrl(currentUserId: string, targetUserId: string) {
    if (currentUserId !== targetUserId) {
      const block = await this.prisma.blockedUser.findFirst({
        where: {
          OR: [
            { blockerId: currentUserId, blockedId: targetUserId },
            { blockerId: targetUserId, blockedId: currentUserId },
          ],
        },
      });
      if (block) throw new NotFoundException('No profile photo');
    }
    const profile = await this.prisma.userProfile.findFirst({
      where: { userId: targetUserId, user: { status: AccountStatus.ACTIVE } },
      select: { avatarObjectKey: true },
    });
    if (!profile?.avatarObjectKey) throw new NotFoundException('No profile photo');
    const url = await getSignedUrl(
      this.s3Client,
      new GetObjectCommand({ Bucket: this.bucket, Key: profile.avatarObjectKey }),
      { expiresIn: 300 },
    );
    return { url, objectKey: profile.avatarObjectKey, expiresInSeconds: 300 };
  }

  async searchUsers(currentUserId: string, query: string) {
    const q = query.trim().replace(/^@/, '');
    if (!q) return [];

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
      orderBy: [{ username: 'asc' }],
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

    // Exact username matches first.
    const exact = q.toLowerCase();
    return profiles.sort((a, b) => Number(b.username === exact) - Number(a.username === exact));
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

  /**
   * Starts a new chat identity when the old private key is lost and no linked
   * device can transfer it. Requires the account password. Messages encrypted
   * for the old key can no longer be read on the new key; other signed-in
   * devices (which hold the old key) are signed out.
   */
  async resetIdentityKey(userId: string, currentSessionId: string, password: string, publicIdentityKey: string) {
    await this.checkPassword(userId, password);
    if (!IDENTITY_KEY.test(publicIdentityKey)) throw new BadRequestException('Invalid identity key');
    await this.prisma.$transaction([
      this.prisma.userProfile.update({ where: { userId }, data: { publicIdentityKey } }),
      this.prisma.user.update({ where: { id: userId }, data: { chatEnvelope: null } }),
      this.prisma.deviceSession.updateMany({
        where: { userId, id: { not: currentSessionId }, revokedAt: null },
        data: { revokedAt: new Date() },
      }),
    ]);
    revoke({ userId, except: currentSessionId });
    publishIdentityChanged({ userId });
    return { updated: true };
  }

  async deleteAccount(userId: string, password: string) {
    await this.checkPassword(userId, password);

    // Collect stored objects first; the rows are then cleared in one transaction.
    const [profile, vaultItems, uploads] = await Promise.all([
      this.prisma.userProfile.findUnique({ where: { userId }, select: { avatarObjectKey: true } }),
      this.prisma.vaultItem.findMany({ where: { userId, deletedAt: null }, select: { blobObjectKey: true } }),
      this.prisma.mediaAttachment.findMany({
        where: { uploaderId: userId, status: { not: MediaStatus.DELETED } },
        select: { objectKey: true, thumbObjectKey: true },
      }),
    ]);

    const anonymizedSuffix = uuidv4().slice(0, 8);
    const now = new Date();
    await this.prisma.$transaction([
      this.prisma.deviceSession.updateMany({
        where: { userId, revokedAt: null },
        data: { revokedAt: now, fcmToken: null, voipToken: null },
      }),
      this.prisma.userProfile.updateMany({
        where: { userId },
        data: {
          username: `deleted_${anonymizedSuffix}`,
          displayName: 'Deleted User',
          bio: null,
          avatarObjectKey: null,
          signedPreKey: null,
          isOnline: false,
          lastSeenAt: null,
          // publicIdentityKey is kept so peers can still read their existing history.
        },
      }),
      this.prisma.user.update({
        where: { id: userId },
        data: {
          email: null, recoveryHash:null,chatEnvelope:null,vaultRecovery:null,passwordHash:'deleted',
          phoneE164: null,
          status: AccountStatus.DELETED,
        },
      }),
      this.prisma.vaultItem.updateMany({ where: { userId, deletedAt: null }, data: { deletedAt: now } }),
      this.prisma.vaultAlbum.updateMany({ where: { userId, deletedAt: null }, data: { deletedAt: now } }),
      this.prisma.mediaAttachment.updateMany({
        where: { uploaderId: userId, status: { not: MediaStatus.DELETED } },
        data: { status: MediaStatus.DELETED },
      }),
      this.prisma.notification.deleteMany({ where: { userId } }),
    ]);

    revoke({userId});

    const keys = [
      profile?.avatarObjectKey,
      ...vaultItems.map((v) => v.blobObjectKey),
      ...uploads.flatMap((u) => [u.objectKey, u.thumbObjectKey]),
    ].filter((k): k is string => !!k);
    for (const key of keys) {
      await removeStored(this.s3Client, this.bucket, key).catch(() =>
        this.logger.warn('Could not remove a stored object of a deleted account'),
      );
    }
    return { deleted: true };
  }
}
