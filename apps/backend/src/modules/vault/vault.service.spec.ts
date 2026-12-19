import { ForbiddenException } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { VaultMediaType } from '@prisma/client';
import { VaultService } from './vault.service';

describe('VaultService', () => {
  let service: VaultService;
  let prisma: any;

  beforeEach(() => {
    prisma = {
      vaultAlbum: {
        findMany: jest.fn(),
        findUnique: jest.fn(),
        create: jest.fn(),
        update: jest.fn(),
      },
      vaultItem: {
        findMany: jest.fn(),
        findUnique: jest.fn(),
        create: jest.fn(),
        update: jest.fn(),
      },
    };
    const config = new ConfigService({
      S3_REGION: 'us-east-1',
      S3_ENDPOINT: 'http://localhost:9000',
      S3_BUCKET: 'vela-media',
      S3_ACCESS_KEY: 'test',
      S3_SECRET_KEY: 'test',
    });
    service = new VaultService(prisma, config);
  });

  it('prevents cross-user access to vault album updates', async () => {
    prisma.vaultAlbum.findUnique.mockResolvedValue({
      id: 'alb-1',
      userId: 'u1',
      deletedAt: null,
    });

    await expect(
      service.updateAlbum('u2', 'alb-1', { encryptedNameBlob: 'abc', nonce: 'n1' }),
    ).rejects.toThrow(ForbiddenException);
  });

  it('rejects vault item referencing another user blob key prefix', async () => {
    await expect(
      service.createItem('u2', {
        mediaType: VaultMediaType.IMAGE,
        blobObjectKey: 'vault-blobs/u1/item-1.enc',
        encryptedMetaBlob: 'enc-meta',
        metaNonce: 'nonce',
        blobSizeBytes: 5120,
      }),
    ).rejects.toThrow(ForbiddenException);
  });

  it('prevents cross-user presigned download of vault media', async () => {
    prisma.vaultItem.findUnique.mockResolvedValue({
      id: 'item-1',
      userId: 'u1',
      blobObjectKey: 'vault-blobs/u1/item-1.enc',
      deletedAt: null,
    });

    await expect(service.presignBlobDownload('u2', 'item-1')).rejects.toThrow(
      ForbiddenException,
    );
  });
});
