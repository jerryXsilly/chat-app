import {
  ArrayMaxSize,
  IsArray,
  IsIn,
  IsOptional,
  IsString,
  IsUUID,
  MaxLength,
  MinLength,
} from 'class-validator';
import { MessageType } from '@prisma/client';

export const CLIENT_MESSAGE_TYPES: MessageType[] = [
  MessageType.TEXT,
  MessageType.IMAGE,
  MessageType.VIDEO,
  MessageType.FILE,
];

export class SendMessageDto {
  @IsUUID()
  conversationId!: string;

  @IsString()
  @MinLength(8)
  @MaxLength(64)
  clientMsgId!: string;

  /** SYSTEM messages are server-generated only; clients cannot send them. */
  @IsIn(CLIENT_MESSAGE_TYPES)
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
  @ArrayMaxSize(1)
  @IsUUID('4', { each: true })
  attachmentIds?: string[];
}
