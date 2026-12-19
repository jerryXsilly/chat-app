import {
  IsArray,
  IsEnum,
  IsOptional,
  IsString,
  IsUUID,
  MaxLength,
  MinLength,
} from 'class-validator';
import { MessageType } from '@prisma/client';

export class SendMessageDto {
  @IsUUID()
  conversationId!: string;

  @IsString()
  @MinLength(8)
  @MaxLength(64)
  clientMsgId!: string;

  @IsEnum(MessageType)
  type!: MessageType;

  @IsString()
  @MinLength(1)
  @MaxLength(32768)
  ciphertext!: string;

  @IsOptional()
  @IsString()
  @MaxLength(64)
  nonce?: string;

  @IsOptional()
  @IsString()
  @MaxLength(512)
  ephemeralPubKey?: string;

  @IsOptional()
  @IsUUID()
  replyToId?: string;

  @IsOptional()
  @IsArray()
  @IsUUID('4', { each: true })
  attachmentIds?: string[];
}
