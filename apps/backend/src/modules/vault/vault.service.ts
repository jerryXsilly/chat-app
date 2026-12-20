import { GetObjectCommand, PutObjectCommand, S3Client } from '@aws-sdk/client-s3';
import { getSignedUrl, checkStored, removeStored } from '../../storage';
import { ConflictException, ForbiddenException, Injectable, NotFoundException } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { Prisma } from '@prisma/client';
import { v4 as uuidv4 } from 'uuid';
import { PrismaService } from '../../prisma/prisma.service';
import {
  CreateVaultAlbumDto,
  CreateVaultItemDto,
  PresignVaultUploadDto,
  UpdateVaultAlbumDto,
} from './dto/vault.dto';

@Injectable()
export class VaultService {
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

  private getBucket(): string {
    return this.config.get<string>('S3_BUCKET', 'vela-media');
  }

  async sync(userId: string) {
    const [albums, items] = await Promise.all([
      this.prisma.vaultAlbum.findMany({
        where: { userId, deletedAt: null },
        orderBy: [{ sortOrder: 'asc' }, { createdAt: 'asc' }],
      }),
      this.prisma.vaultItem.findMany({
        where: { userId, deletedAt: null },
        orderBy: { createdAt: 'desc' },
      }),
    ]);

    const user = await this.prisma.user.findUniqueOrThrow({where:{id:userId},select:{vaultRecovery:true}});
    return {
      recoveryEnvelope:user.vaultRecovery,
      albums,
      items: items.map((item) => ({
        ...item,
        blobSizeBytes: Number(item.blobSizeBytes),
      })),
    };
  }

  async putRecovery(userId:string, recoveryEnvelope:string) {
    await this.prisma.user.update({where:{id:userId},data:{vaultRecovery:recoveryEnvelope}});
    return {saved:true};
  }

  async createAlbum(userId: string, dto: CreateVaultAlbumDto) {
    return this.prisma.vaultAlbum.create({
      data: {
        id: dto.id ?? uuidv4(),
        userId,
        encryptedNameBlob: dto.encryptedNameBlob,
        nonce: dto.nonce,
        sortOrder: dto.sortOrder ?? 0,
      },
    });
  }

  async updateAlbum(userId: string, albumId: string, dto: UpdateVaultAlbumDto) {
    const album = await this.prisma.vaultAlbum.findUnique({ where: { id: albumId } });
    if (!album || album.deletedAt) {
      throw new NotFoundException('Vault album not found');
    }
    if (album.userId !== userId) {
      throw new ForbiddenException('Unauthorized vault album access');
    }

    return this.prisma.vaultAlbum.update({
      where: { id: albumId },
      data: {
        ...(dto.encryptedNameBlob !== undefined
          ? { encryptedNameBlob: dto.encryptedNameBlob }
          : {}),
        ...(dto.nonce !== undefined ? { nonce: dto.nonce } : {}),
        ...(dto.sortOrder !== undefined ? { sortOrder: dto.sortOrder } : {}),
      },
    });
  }

  async deleteAlbum(userId: string, albumId: string) {
    const album = await this.prisma.vaultAlbum.findUnique({ where: { id: albumId } });
    if (!album || album.deletedAt) {
      throw new NotFoundException('Vault album not found');
    }
    if (album.userId !== userId) {
      throw new ForbiddenException('Unauthorized vault album access');
    }

    await this.prisma.vaultAlbum.update({
      where: { id: albumId },
      data: { deletedAt: new Date() },
    });
    return { deleted: true };
  }

  async presignBlobUpload(userId: string, dto: PresignVaultUploadDto) {
    const itemId = uuidv4();
    const blobObjectKey = `vault-blobs/${userId}/${itemId}.enc`;
    const uploadUrl = await getSignedUrl(
      this.s3Client,
      new PutObjectCommand({
        Bucket: this.getBucket(),
        Key: blobObjectKey,
        ContentType: 'application/octet-stream',
        ContentLength: dto.sizeBytes,
      }),
      { expiresIn: 900 },
    );

    return {
      itemId,
      blobObjectKey,
      uploadUrl,
      expiresInSeconds: 900,
    };
  }

  async createItem(userId: string, dto: CreateVaultItemDto) {
    if (!dto.blobObjectKey.startsWith(`vault-blobs/${userId}/`)) {
      throw new ForbiddenException('Invalid vault object key prefix');
    }

    if (dto.albumId) {
      const album = await this.prisma.vaultAlbum.findUnique({
        where: { id: dto.albumId },
      });
      if (!album || album.userId !== userId || album.deletedAt) {
        throw new ForbiddenException('Invalid vault album');
      }
    }

    await checkStored(this.s3Client, this.getBucket(), dto.blobObjectKey, dto.blobSizeBytes);
    const item = await this.prisma.vaultItem
      .create({
        data: {
          id: dto.id ?? uuidv4(),
          userId,
          albumId: dto.albumId ?? null,
          mediaType: dto.mediaType,
          blobObjectKey: dto.blobObjectKey,
          encryptedMetaBlob: dto.encryptedMetaBlob,
          metaNonce: dto.metaNonce,
          blobSizeBytes: BigInt(dto.blobSizeBytes),
        },
      })
      .catch((error: unknown) => {
        if (error instanceof Prisma.PrismaClientKnownRequestError && error.code === 'P2002') {
          throw new ConflictException('This item is already backed up');
        }
        throw error;
      });

    return {
      ...item,
      blobSizeBytes: Number(item.blobSizeBytes),
    };
  }

  async presignBlobDownload(userId: string, itemId: string) {
    const item = await this.prisma.vaultItem.findUnique({ where: { id: itemId } });
    if (!item || item.deletedAt) {
      throw new NotFoundException('Vault item not found');
    }
    if (item.userId !== userId) {
      throw new ForbiddenException('Unauthorized vault item access');
    }

    const downloadUrl = await getSignedUrl(
      this.s3Client,
      new GetObjectCommand({
        Bucket: this.getBucket(),
        Key: item.blobObjectKey,
      }),
      { expiresIn: 300 },
    );

    return {
      id: item.id,
      downloadUrl,
      expiresInSeconds: 300,
    };
  }

  async deleteItem(userId: string, itemId: string) {
    const item = await this.prisma.vaultItem.findUnique({ where: { id: itemId } });
    if (!item || item.deletedAt) {
      throw new NotFoundException('Vault item not found');
    }
    if (item.userId !== userId) {
      throw new ForbiddenException('Unauthorized vault item access');
    }

    await removeStored(this.s3Client, this.getBucket(),item.blobObjectKey);
    await this.prisma.vaultItem.update({
      where: { id: itemId },
      data: { deletedAt: new Date() },
    });
    return { deleted: true };
  }
}
