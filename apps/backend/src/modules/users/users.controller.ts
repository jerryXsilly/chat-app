import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  HttpStatus,
  Param,
  ParseUUIDPipe,
  Patch,
  Post,
  Query,
  UseGuards,
} from '@nestjs/common';
import { Throttle } from '@nestjs/throttler';
import { AuthenticatedUser, CurrentUser } from '../../common/decorators/current-user.decorator';
import { JwtAuthGuard } from '../../common/guards/jwt-auth.guard';
import {
  AvatarUploadUrlDto,
  ConfirmPasswordDto,
  DeviceLinkDto,
  ResetIdentityKeyDto,
  SearchUsersQueryDto,
  UpdateProfileDto,
} from './dto/user.dto';
import { UsersService } from './users.service';

@Controller('users')
@UseGuards(JwtAuthGuard)
export class UsersController {
  constructor(private readonly usersService: UsersService) {}

  @Get('me')
  getMe(@CurrentUser() user: AuthenticatedUser) {
    return this.usersService.getMe(user.userId);
  }

  @Patch('me')
  updateMe(@CurrentUser() user: AuthenticatedUser, @Body() dto: UpdateProfileDto) {
    return this.usersService.updateProfile(user.userId, dto);
  }

  @Post('me/avatar-upload-url')
  createAvatarUploadUrl(
    @CurrentUser() user: AuthenticatedUser,
    @Body() dto: AvatarUploadUrlDto,
  ) {
    return this.usersService.createAvatarUploadUrl(user.userId, dto);
  }

  /** Permanently deletes the account. The password is required. */
  @Delete('me')
  @Throttle({ default: { limit: 5, ttl: 60000 } })
  deleteMe(@CurrentUser() user: AuthenticatedUser, @Body() dto: ConfirmPasswordDto) {
    return this.usersService.deleteAccount(user.userId, dto.password);
  }

  @Post('me/chat-link')
  link(@CurrentUser() user:AuthenticatedUser,@Body() body:DeviceLinkDto){return this.usersService.linkDevice(user.userId,body.envelope)}
  @Get('me/chat-link')
  readLink(@CurrentUser() user:AuthenticatedUser){return this.usersService.readLink(user.userId)}

  /** Start a new chat identity when the old key is lost (password required). */
  @Post('me/identity-key/reset')
  @Throttle({ default: { limit: 5, ttl: 60000 } })
  @HttpCode(HttpStatus.OK)
  resetIdentity(@CurrentUser() user: AuthenticatedUser, @Body() dto: ResetIdentityKeyDto) {
    return this.usersService.resetIdentityKey(user.userId, user.sessionId, dto.password, dto.publicIdentityKey);
  }

  @Get('search')
  searchUsers(
    @CurrentUser() user: AuthenticatedUser,
    @Query() query: SearchUsersQueryDto,
  ) {
    return this.usersService.searchUsers(user.userId, query.q);
  }

  @Get(':id/avatar')
  avatar(@CurrentUser() user: AuthenticatedUser, @Param('id', ParseUUIDPipe) targetId: string) {
    return this.usersService.avatarUrl(user.userId, targetId);
  }

  @Get(':id')
  getPublicProfile(@CurrentUser() user: AuthenticatedUser, @Param('id', ParseUUIDPipe) targetId: string) {
    return this.usersService.getPublicProfile(user.userId, targetId);
  }
}
