import { Type } from 'class-transformer';
import {
  IsBoolean,
  IsIn,
  IsInt,
  IsOptional,
  IsString,
  IsUUID,
  Max,
  MaxLength,
  Min,
} from 'class-validator';

const ALLOWED_MEDIA_MIME_TYPES = [
  'image/jpeg',
  'image/png',
  'image/webp',
  'video/mp4',
  'video/quicktime',
  'application/octet-stream',
] as const;

export class PresignMediaUploadDto {
  @IsUUID()
  conversationId!: string;

  @IsIn(ALLOWED_MEDIA_MIME_TYPES)
  mimeType!: string;

  @Type(() => Number)
  @IsInt()
  @Min(1)
  @Max(150 * 1024 * 1024)
  sizeBytes!: number;

  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(1)
  @Max(10000)
  width?: number;

  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(1)
  @Max(10000)
  height?: number;

  @IsOptional()
  @Type(() => Number)
  @IsInt()
  @Min(0)
  @Max(3600000)
  durationMs?: number;

  @IsOptional()
  @IsString()
  @MaxLength(64)
  sha256?: string;

  @IsOptional()
  @IsString()
  @MaxLength(2048)
  mediaKeyEncrypted?: string;

  @IsOptional()
  @IsBoolean()
  hasThumbnail?: boolean;
}

export class CompleteMediaUploadDto {
  @IsOptional()
  @IsString()
  @MaxLength(64)
  sha256?: string;
}
