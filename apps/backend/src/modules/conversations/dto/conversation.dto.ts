import { IsUUID } from 'class-validator';

export class CreateDirectConversationDto {
  @IsUUID()
  targetUserId!: string;
}

export class SearchMessagesQueryDto {
  q?: string;
}
