import {
  Body,
  Controller,
  Get,
  HttpCode,
  HttpStatus,
  Param,
  ParseUUIDPipe,
  Post,
  Query,
  UseGuards,
} from '@nestjs/common';
import { AuthenticatedUser, CurrentUser } from '../../common/decorators/current-user.decorator';
import { JwtAuthGuard } from '../../common/guards/jwt-auth.guard';
import { ConversationsService } from './conversations.service';
import { CreateDirectConversationDto } from './dto/conversation.dto';

@Controller('conversations')
@UseGuards(JwtAuthGuard)
export class ConversationsController {
  constructor(private readonly conversationsService: ConversationsService) {}

  @Get()
  listConversations(@CurrentUser() user: AuthenticatedUser) {
    return this.conversationsService.listForUser(user.userId);
  }

  @Post('direct')
  getOrCreateDirect(
    @CurrentUser() user: AuthenticatedUser,
    @Body() dto: CreateDirectConversationDto,
  ) {
    return this.conversationsService.getOrCreateDirect(user.userId, dto.targetUserId);
  }

  @Get(':id')
  getConversation(@CurrentUser() user: AuthenticatedUser, @Param('id', ParseUUIDPipe) conversationId: string) {
    return this.conversationsService.getForUser(conversationId, user.userId);
  }

  @Get(':id/messages')
  getMessages(
    @CurrentUser() user: AuthenticatedUser,
    @Param('id', ParseUUIDPipe) conversationId: string,
    @Query('cursor', new ParseUUIDPipe({ optional: true })) cursor?: string,
    @Query('limit') limit?: string,
  ) {
    const parsedLimit = limit ? Number(limit) : 40;
    return this.conversationsService.getMessages(
      conversationId,
      user.userId,
      cursor,
      Number.isFinite(parsedLimit) ? Math.trunc(parsedLimit) : 40,
    );
  }

  @Post(':id/read')
  @HttpCode(HttpStatus.OK)
  markRead(@CurrentUser() user: AuthenticatedUser, @Param('id', ParseUUIDPipe) conversationId: string) {
    return this.conversationsService.markConversationRead(conversationId, user.userId);
  }
}
