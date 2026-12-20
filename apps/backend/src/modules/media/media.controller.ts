import { Body, Controller, Get, Param, ParseUUIDPipe, Post, UseGuards } from '@nestjs/common';
import { AuthenticatedUser, CurrentUser } from '../../common/decorators/current-user.decorator';
import { JwtAuthGuard } from '../../common/guards/jwt-auth.guard';
import { CompleteMediaUploadDto, PresignMediaUploadDto } from './dto/media.dto';
import { MediaService } from './media.service';

@Controller('media')
@UseGuards(JwtAuthGuard)
export class MediaController {
  constructor(private readonly mediaService: MediaService) {}

  @Post('presign-upload')
  presignUpload(
    @CurrentUser() user: AuthenticatedUser,
    @Body() dto: PresignMediaUploadDto,
  ) {
    return this.mediaService.presignUpload(user.userId, dto);
  }

  @Post(':id/complete')
  completeUpload(
    @CurrentUser() user: AuthenticatedUser,
    @Param('id', ParseUUIDPipe) mediaId: string,
    @Body() dto: CompleteMediaUploadDto,
  ) {
    return this.mediaService.completeUpload(user.userId, mediaId, dto);
  }

  @Get(':id/presign-download')
  presignDownload(
    @CurrentUser() user: AuthenticatedUser,
    @Param('id', ParseUUIDPipe) mediaId: string,
  ) {
    return this.mediaService.presignDownload(user.userId, mediaId);
  }
}
