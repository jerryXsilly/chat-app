import { Type } from 'class-transformer';
import { IsBoolean, IsIn, IsInt, IsObject, IsOptional, IsString, IsUUID, MaxLength, Min, ValidateNested } from 'class-validator';

/** Socket payloads are validated exactly like REST bodies (whitelisted, typed). */
export class MessageIdPayload {
  @IsUUID()
  messageId!: string;
}

export class ConversationIdPayload {
  @IsUUID()
  conversationId!: string;
}

export class CallInitiatePayload extends ConversationIdPayload {
  /** false = voice call (no camera). Omitted by older apps, which only make video calls. */
  @IsOptional()
  @IsBoolean()
  video?: boolean;
}

export class CallIdPayload {
  @IsUUID()
  callId!: string;
}

export class SessionDescriptionPayload {
  @IsIn(['offer', 'answer'])
  type!: 'offer' | 'answer';

  @IsString()
  @MaxLength(100_000)
  sdp!: string;
}

export class CallSdpPayload {
  @IsUUID()
  callId!: string;

  @IsObject()
  @ValidateNested()
  @Type(() => SessionDescriptionPayload)
  sdp!: SessionDescriptionPayload;
}

export class IceCandidatePayload {
  @IsString()
  @MaxLength(4096)
  candidate!: string;

  @IsOptional()
  @IsString()
  @MaxLength(256)
  sdpMid?: string | null;

  @IsOptional()
  @IsInt()
  @Min(0)
  sdpMLineIndex?: number | null;
}

export class CallIcePayload {
  @IsUUID()
  callId!: string;

  @IsObject()
  @ValidateNested()
  @Type(() => IceCandidatePayload)
  candidate!: IceCandidatePayload;
}
