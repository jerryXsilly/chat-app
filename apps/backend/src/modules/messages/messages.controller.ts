import {
  Body,
  Controller,
  Delete,
  Param,
  ParseUUIDPipe,
  Post,
  Query,
  UseGuards,
} from '@nestjs/common';
import { AuthenticatedUser, CurrentUser } from '../../common/decorators/current-user.decorator';
import { JwtAuthGuard } from '../../common/guards/jwt-auth.guard';
import { RealtimeGateway } from '../realtime/realtime.gateway';
import { SendMessageDto } from './dto/message.dto';
import { MessagesService } from './messages.service';

@Controller('messages')
@UseGuards(JwtAuthGuard)
export class MessagesController {
  constructor(
    private readonly messagesService: MessagesService,
    private readonly realtimeGateway: RealtimeGateway,
  ) {}

  @Post()
  async sendMessage(@CurrentUser() user: AuthenticatedUser, @Body() dto: SendMessageDto) {
    const result = await this.messagesService.sendMessage(user.userId, dto);
    if (!result.deduplicated) {
      this.realtimeGateway.emitNewMessage(result.participantIds, result.message);
    }
    return result.message;
  }

  @Delete(':id')
  async deleteMessage(
    @CurrentUser() user: AuthenticatedUser,
    @Param('id', ParseUUIDPipe) messageId: string,
    @Query('scope') scope: 'me' | 'everyone' = 'me',
  ) {
    const normalizedScope = scope === 'everyone' ? 'everyone' : 'me';
    const result = await this.messagesService.deleteMessage(
      user.userId,
      messageId,
      normalizedScope,
    );
    if (result.scope === 'everyone') {
      this.realtimeGateway.emitMessageDeleted(result.participantIds, {
        messageId: result.messageId,
        conversationId: result.conversationId,
        deletedForEveryoneAt: result.deletedAt,
      });
    }
    return result;
  }
}
