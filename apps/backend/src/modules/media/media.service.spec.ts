import { ForbiddenException } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { MediaStatus } from '@prisma/client';
import { ConversationsService } from '../conversations/conversations.service';
import { MediaService } from './media.service';

describe('MediaService', () => {
  let service: MediaService;
  let prisma: any;
  let conversationsService: jest.Mocked<ConversationsService>;

  beforeEach(() => {
    prisma = {
      mediaAttachment: {
        create: jest.fn(),
        findUnique: jest.fn(),
        update: jest.fn(),
      },
    };
    conversationsService = {
      assertParticipant: jest.fn().mockResolvedValue({}),
    } as unknown as jest.Mocked<ConversationsService>;

    const config = new ConfigService({
      S3_REGION: 'us-east-1',
      S3_ENDPOINT: 'http://localhost:9000',
      S3_BUCKET: 'vela-media',
      S3_ACCESS_KEY: 'test',
      S3_SECRET_KEY: 'test',
    });

    service = new MediaService(prisma, config, conversationsService);
  });

  it('creates pre-signed upload URL for conversation participant', async () => {
    prisma.mediaAttachment.create.mockImplementation(async ({ data }: any) => ({
      ...data,
    }));

    const res = await service.presignUpload('u1', {
      conversationId: 'conv-1',
      mimeType: 'image/jpeg',
      sizeBytes: 102400,
      hasThumbnail: true,
    });

    expect(res.uploadUrl).toContain('vela-media');
    expect(res.thumbUploadUrl).toContain('vela-media');
    expect(conversationsService.assertParticipant).toHaveBeenCalledWith('conv-1', 'u1');
  });

  it('rejects download when user is neither uploader nor conversation participant', async () => {
    prisma.mediaAttachment.findUnique.mockResolvedValue({
      id: 'm1',
      uploaderId: 'u1',
      status: MediaStatus.READY,
      message: null,
    });

    await expect(service.presignDownload('u2', 'm1')).rejects.toThrow(
      ForbiddenException,
    );
  });

  it('authorizes download for conversation participant', async () => {
    prisma.mediaAttachment.findUnique.mockResolvedValue({
      id: 'm1',
      uploaderId: 'u1',
      objectKey: 'chat-media/conv-1/m1.bin',
      thumbObjectKey: null,
      mimeType: 'video/mp4',
      sizeBytes: BigInt(204800),
      mediaKeyEncrypted: 'enc-key',
      status: MediaStatus.READY,
      message: { conversationId: 'conv-1' },
    });

    const res = await service.presignDownload('u2', 'm1');
    expect(res.downloadUrl).toContain('chat-media/conv-1/m1.bin');
    expect(conversationsService.assertParticipant).toHaveBeenCalledWith('conv-1', 'u2');
  });
});
