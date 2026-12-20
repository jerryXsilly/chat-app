import {
  IsEmail,
  IsEnum,
  IsOptional,
  IsString,
  Matches,
  MaxLength,
  MinLength,
} from 'class-validator';
import { DevicePlatform, OtpChannel, OtpPurpose } from '@prisma/client';

export class RequestOtpDto {
  @IsString()
  @MinLength(3)
  @MaxLength(255)
  identifier!: string;

  @IsEnum(OtpChannel)
  channel!: OtpChannel;

  @IsEnum(OtpPurpose)
  purpose!: OtpPurpose;
}

export class VerifyOtpDto {
  @IsString()
  @MinLength(3)
  @MaxLength(255)
  identifier!: string;

  @IsEnum(OtpChannel)
  channel!: OtpChannel;

  @IsEnum(OtpPurpose)
  purpose!: OtpPurpose;

  @IsString()
  @Matches(/^\d{6}$/, { message: 'OTP code must be 6 digits' })
  code!: string;
}

export class SignupDto {
  @IsOptional() @IsString()
  verificationToken?: string;
  @IsOptional() @Matches(/^[A-Za-z0-9_-]{43}$/)
  recoveryCode?:string;

  @IsOptional()
  @IsEmail()
  email?: string;

  @IsOptional()
  @Matches(/^\+[1-9]\d{6,14}$/, { message: 'Phone must be in E.164 format (e.g. +14155552671)' })
  phoneE164?: string;

  @IsString()
  @MinLength(8)
  @MaxLength(128)
  password!: string;

  @IsString()
  @Matches(/^[a-z0-9_]{3,30}$/, {
    message: 'Username must be 3-30 lowercase alphanumeric characters or underscores',
  })
  username!: string;

  @IsString()
  @MinLength(1)
  @MaxLength(80)
  displayName!: string;

  @IsString()
  @MinLength(1)
  @MaxLength(120)
  deviceName!: string;

  @IsEnum(DevicePlatform)
  platform!: DevicePlatform;

  @IsOptional()
  @IsString()
  @MaxLength(2048)
  publicIdentityKey?: string;
}

export class LoginDto {
  @IsString()
  @MinLength(3)
  @MaxLength(255)
  identifier!: string;

  @IsOptional()
  @IsString()
  @MinLength(8)
  @MaxLength(128)
  password?: string;

  @IsOptional()
  @IsString()
  verificationToken?: string;

  @IsString()
  @MinLength(1)
  @MaxLength(120)
  deviceName!: string;

  @IsEnum(DevicePlatform)
  platform!: DevicePlatform;
}

export class RefreshTokenDto {
  @IsString()
  refreshToken!: string;
}

export class ConfirmRecoveryDto {
  @IsOptional() @IsString() verificationToken?:string;
  @IsOptional() @Matches(/^[a-z0-9_]{3,30}$/) username?:string;
  @IsOptional() @Matches(/^[A-Za-z0-9_-]{43}$/) recoveryCode?:string;
  /** Replacement one-time code, stored in the same step so the account always keeps one. */
  @IsOptional() @Matches(/^[A-Za-z0-9_-]{43}$/) newRecoveryCode?:string;

  @IsString()
  @MinLength(8)
  @MaxLength(128)
  newPassword!: string;
}

export class RotateRecoveryDto {
 @IsString() @MinLength(8) @MaxLength(128) currentPassword!:string;
 @Matches(/^[A-Za-z0-9_-]{43}$/) recoveryCode!:string;
}

export class ChangePasswordDto {
  @IsString()
  @MinLength(8)
  @MaxLength(128)
  currentPassword!: string;

  @IsString()
  @MinLength(8)
  @MaxLength(128)
  newPassword!: string;
}
