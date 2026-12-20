import { Type } from 'class-transformer';
import {
  IsEnum,
  IsInt,
  IsOptional,
  IsString,
  IsUUID,
  Max,
  MaxLength,
  Min,
} from 'class-validator';
import { VaultMediaType } from '@prisma/client';

export class RecoveryEnvelopeDto {
 @IsString() @MaxLength(85000) recoveryEnvelope!:string;
}

export class CreateVaultAlbumDto {
  @IsOptional()
  @IsUUID()
  id?: string;

  @IsString()
  @MaxLength(4096)
  encryptedNameBlob!: string;

  @IsString()
  @MaxLength(64)
  nonce!: string;

  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(0)
  sortOrder?: number;
}

export class UpdateVaultAlbumDto {
  @IsOptional()
  @IsString()
  @MaxLength(4096)
  encryptedNameBlob?: string;

  @IsOptional()
  @IsString()
  @MaxLength(64)
  nonce?: string;

  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(0)
  sortOrder?: number;
}

export class PresignVaultUploadDto {
  @IsEnum(VaultMediaType)
  mediaType!: VaultMediaType;

  @Type(() => Number)
  @IsInt()
  @Min(1)
  @Max(250 * 1024 * 1024)
  sizeBytes!: number;
}

export class CreateVaultItemDto {
  @IsOptional()
  @IsUUID()
  id?: string;

  @IsOptional()
  @IsUUID()
  albumId?: string;

  @IsEnum(VaultMediaType)
  mediaType!: VaultMediaType;

  @IsString()
  @MaxLength(512)
  blobObjectKey!: string;

  @IsString()
  @MaxLength(16384)
  encryptedMetaBlob!: string;

  @IsString()
  @MaxLength(64)
  metaNonce!: string;

  @Type(() => Number)
  @IsInt()
  @Min(1)
  blobSizeBytes!: number;
}
