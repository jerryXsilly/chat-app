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

export class DeviceLinkDto {
 @IsString() @MinLength(60) @MaxLength(512) envelope!:string;
}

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

export class ConfirmPasswordDto {
  @IsString()
  @MinLength(8)
  @MaxLength(128)
  password!: string;
}

export class ResetIdentityKeyDto extends ConfirmPasswordDto {
  @IsString()
  @Matches(/^[A-Za-z0-9+/]{43}=$/, { message: 'Invalid identity key' })
  publicIdentityKey!: string;
}

export class SearchUsersQueryDto {
  @IsString()
  @MinLength(1)
  @MaxLength(60)
  q!: string;
}
