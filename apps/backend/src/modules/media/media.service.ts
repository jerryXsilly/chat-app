import { GetObjectCommand, PutObjectCommand, S3Client } from '@aws-sdk/client-s3';
import { getSignedUrl } from '@aws-sdk/s3-request-presigner';
import { ForbiddenException, Injectable, NotFoundException } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { MediaStatus } from '@prisma/client';
import { v4 as uuidv4 } from 'uuid';
import { PrismaService } from '../../prisma/prisma.service';
import { ConversationsService } from '../conversations/conversations.service';
import { CompleteMediaUploadDto, PresignMediaUploadDto } from './dto/media.dto';

@Injectable()
export class MediaService {
  private readonly s3Client: S3Client;

  constructor(
    private readonly prisma: PrismaService,
    private readonly config: ConfigService,
    private readonly conversationsService: ConversationsService,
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

  async presignUpload(userId: string, dto: PresignMediaUploadDto) {
    await this.conversationsService.assertParticipant(dto.conversationId, userId);

    const mediaId = uuidv4();
    const objectKey = `chat-media/${dto.conversationId}/${mediaId}.bin`;
    const thumbObjectKey = dto.hasThumbnail
      ? `chat-media/${dto.conversationId}/${mediaId}.thumb.bin`
      : null;

    const bucket = this.getBucket();
    const uploadUrl = await getSignedUrl(
      this.s3Client,
      new PutObjectCommand({
        Bucket: bucket,
        Key: objectKey,
        ContentType: dto.mimeType,
        ContentLength: dto.sizeBytes,
      }),
      { expiresIn: 900 },
    );

    const thumbUploadUrl = thumbObjectKey
      ? await getSignedUrl(
          this.s3Client,
          new PutObjectCommand({
            Bucket: bucket,
            Key: thumbObjectKey,
            ContentType: 'application/octet-stream',
          }),
          { expiresIn: 900 },
        )
      : null;

    const attachment = await this.prisma.mediaAttachment.create({
      data: {
        id: mediaId,
        uploaderId: userId,
        objectKey,
        thumbObjectKey,
        mimeType: dto.mimeType,
        sizeBytes: BigInt(dto.sizeBytes),
        width: dto.width ?? null,
        height: dto.height ?? null,
        durationMs: dto.durationMs ?? null,
        sha256: dto.sha256 ?? null,
        mediaKeyEncrypted: dto.mediaKeyEncrypted ?? null,
        status: MediaStatus.PENDING,
      },
    });

    return {
      mediaId: attachment.id,
      objectKey: attachment.objectKey,
      thumbObjectKey: attachment.thumbObjectKey,
      uploadUrl,
      thumbUploadUrl,
      expiresInSeconds: 900,
    };
  }

  async completeUpload(userId: string, mediaId: string, dto: CompleteMediaUploadDto) {
    const attachment = await this.prisma.mediaAttachment.findUnique({
      where: { id: mediaId },
    });
    if (!attachment) {
      throw new NotFoundException('Media attachment not found');
    }
    if (attachment.uploaderId !== userId) {
      throw new ForbiddenException('Only uploader can finalize media');
    }

    const updated = await this.prisma.mediaAttachment.update({
      where: { id: mediaId },
      data: {
        status: MediaStatus.READY,
        ...(dto.sha256 ? { sha256: dto.sha256 } : {}),
      },
    });

    return {
      id: updated.id,
      status: updated.status,
      sizeBytes: Number(updated.sizeBytes),
    };
  }

  async presignDownload(userId: string, mediaId: string) {
    const attachment = await this.prisma.mediaAttachment.findUnique({
      where: { id: mediaId },
      include: {
        message: {
          select: {
            conversationId: true,
          },
        },
      },
    });

    if (!attachment || attachment.status === MediaStatus.DELETED) {
      throw new NotFoundException('Media attachment not found');
    }

    if (attachment.message?.conversationId) {
      await this.conversationsService.assertParticipant(
        attachment.message.conversationId,
        userId,
      );
    } else if (attachment.uploaderId !== userId) {
      throw new ForbiddenException('Unauthorized media access');
    }

    const bucket = this.getBucket();
    const downloadUrl = await getSignedUrl(
      this.s3Client,
      new GetObjectCommand({
        Bucket: bucket,
        Key: attachment.objectKey,
      }),
      { expiresIn: 300 },
    );

    const thumbDownloadUrl = attachment.thumbObjectKey
      ? await getSignedUrl(
          this.s3Client,
          new GetObjectCommand({
            Bucket: bucket,
            Key: attachment.thumbObjectKey,
          }),
          { expiresIn: 300 },
        )
      : null;

    return {
      mediaId: attachment.id,
      mimeType: attachment.mimeType,
      sizeBytes: Number(attachment.sizeBytes),
      mediaKeyEncrypted: attachment.mediaKeyEncrypted,
      downloadUrl,
      thumbDownloadUrl,
      expiresInSeconds: 300,
    };
  }
}
