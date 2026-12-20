import {
  Body,
  Controller,
  Delete,
  Get,
  Param,
  ParseUUIDPipe,
  Patch,
  Post,
  UseGuards,
} from '@nestjs/common';
import { AuthenticatedUser, CurrentUser } from '../../common/decorators/current-user.decorator';
import { JwtAuthGuard } from '../../common/guards/jwt-auth.guard';
import { CreateReportDto, UpdatePrivacyDto } from './dto/privacy.dto';
import { PrivacyService } from './privacy.service';

@Controller()
@UseGuards(JwtAuthGuard)
export class PrivacyController {
  constructor(private readonly privacyService: PrivacyService) {}

  @Get('privacy')
  getSettings(@CurrentUser() user: AuthenticatedUser) {
    return this.privacyService.getSettings(user.userId);
  }

  @Patch('privacy')
  updateSettings(@CurrentUser() user: AuthenticatedUser, @Body() dto: UpdatePrivacyDto) {
    return this.privacyService.updateSettings(user.userId, dto);
  }

  @Get('blocks')
  listBlocked(@CurrentUser() user: AuthenticatedUser) {
    return this.privacyService.listBlocked(user.userId);
  }

  @Post('blocks/:userId')
  blockUser(@CurrentUser() user: AuthenticatedUser, @Param('userId', ParseUUIDPipe) targetUserId: string) {
    return this.privacyService.blockUser(user.userId, targetUserId);
  }

  @Delete('blocks/:userId')
  unblockUser(@CurrentUser() user: AuthenticatedUser, @Param('userId', ParseUUIDPipe) targetUserId: string) {
    return this.privacyService.unblockUser(user.userId, targetUserId);
  }

  @Post('reports')
  reportUser(@CurrentUser() user: AuthenticatedUser, @Body() dto: CreateReportDto) {
    return this.privacyService.reportUser(user.userId, dto);
  }
}
