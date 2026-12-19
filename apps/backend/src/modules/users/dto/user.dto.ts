import {
  IsIn,
  IsInt,
  IsOptional,
  IsString,
  Matches,
  Max,
  MaxLength,
  Min,
  MinLength,
} from 'class-validator';
import { Type } from 'class-transformer';

export class UpdateProfileDto {
  @IsOptional()
  @IsString()
  @Matches(/^[a-z0-9_]{3,30}$/, {
    message: 'Username must be 3-30 lowercase alphanumeric characters or underscores',
  })
  username?: string;

  @IsOptional()
  @IsString()
  @MinLength(1)
  @MaxLength(80)
  displayName?: string;

  @IsOptional()
  @IsString()
  @MaxLength(240)
  bio?: string;

  @IsOptional()
  @IsString()
  @MaxLength(512)
  avatarObjectKey?: string;

  @IsOptional()
  @IsString()
  @MaxLength(2048)
  publicIdentityKey?: string;

  @IsOptional()
  @IsString()
  @MaxLength(2048)
  signedPreKey?: string;
}

export class AvatarUploadUrlDto {
  @IsIn(['image/jpeg', 'image/png', 'image/webp'])
  mimeType!: string;

  @Type(() => Number)
  @IsInt()
  @Min(1)
  @Max(5 * 1024 * 1024)
  sizeBytes!: number;
}

export class SearchUsersQueryDto {
  @IsString()
  @MinLength(1)
  @MaxLength(60)
  q!: string;
}
