import { IsOptional, IsString, MaxLength } from 'class-validator';

export class RegisterPushTokenDto {
  @IsOptional()
  @IsString()
  @MaxLength(512)
  fcmToken?: string;

  @IsOptional()
  @IsString()
  @MaxLength(512)
  voipToken?: string;
}
