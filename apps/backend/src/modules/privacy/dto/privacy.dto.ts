import { IsBoolean, IsEnum, IsOptional, IsString, IsUUID, MaxLength } from 'class-validator';
import { VisibilityScope } from '@prisma/client';

export class UpdatePrivacyDto {
  @IsOptional()
  @IsEnum(VisibilityScope)
  lastSeenVisibility?: VisibilityScope;

  @IsOptional()
  @IsEnum(VisibilityScope)
  onlineVisibility?: VisibilityScope;

  @IsOptional()
  @IsBoolean()
  readReceiptsEnabled?: boolean;

  @IsOptional()
  @IsEnum(VisibilityScope)
  allowCallsFrom?: VisibilityScope;

  @IsOptional()
  @IsBoolean()
  notifyMessages?: boolean;

  @IsOptional()
  @IsBoolean()
  notifyCalls?: boolean;

  @IsOptional()
  @IsBoolean()
  vaultBackupEnabled?: boolean;
}

export class CreateReportDto {
  @IsUUID()
  reportedUserId!: string;

  @IsOptional()
  @IsUUID()
  messageId?: string;

  @IsString()
  @MaxLength(120)
  reason!: string;

  @IsOptional()
  @IsString()
  @MaxLength(1000)
  details?: string;
}
