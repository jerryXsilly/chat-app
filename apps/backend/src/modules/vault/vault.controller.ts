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
import {
  RecoveryEnvelopeDto,
  CreateVaultAlbumDto,
  CreateVaultItemDto,
  PresignVaultUploadDto,
  UpdateVaultAlbumDto,
} from './dto/vault.dto';
import { VaultService } from './vault.service';

@Controller('vault')
@UseGuards(JwtAuthGuard)
export class VaultController {
  constructor(private readonly vaultService: VaultService) {}

  @Get('sync')
  sync(@CurrentUser() user: AuthenticatedUser) {
    return this.vaultService.sync(user.userId);
  }

  @Post('recovery')
  saveRecovery(@CurrentUser() user:AuthenticatedUser,@Body() dto:RecoveryEnvelopeDto) {
    return this.vaultService.putRecovery(user.userId,dto.recoveryEnvelope);
  }

  @Post('albums')
  createAlbum(@CurrentUser() user: AuthenticatedUser, @Body() dto: CreateVaultAlbumDto) {
    return this.vaultService.createAlbum(user.userId, dto);
  }

  @Patch('albums/:id')
  updateAlbum(
    @CurrentUser() user: AuthenticatedUser,
    @Param('id', ParseUUIDPipe) albumId: string,
    @Body() dto: UpdateVaultAlbumDto,
  ) {
    return this.vaultService.updateAlbum(user.userId, albumId, dto);
  }

  @Delete('albums/:id')
  deleteAlbum(@CurrentUser() user: AuthenticatedUser, @Param('id', ParseUUIDPipe) albumId: string) {
    return this.vaultService.deleteAlbum(user.userId, albumId);
  }

  @Post('items/presign-upload')
  presignBlobUpload(
    @CurrentUser() user: AuthenticatedUser,
    @Body() dto: PresignVaultUploadDto,
  ) {
    return this.vaultService.presignBlobUpload(user.userId, dto);
  }

  @Post('items')
  createItem(@CurrentUser() user: AuthenticatedUser, @Body() dto: CreateVaultItemDto) {
    return this.vaultService.createItem(user.userId, dto);
  }

  @Get('items/:id/presign-download')
  presignBlobDownload(
    @CurrentUser() user: AuthenticatedUser,
    @Param('id', ParseUUIDPipe) itemId: string,
  ) {
    return this.vaultService.presignBlobDownload(user.userId, itemId);
  }

  @Delete('items/:id')
  deleteItem(@CurrentUser() user: AuthenticatedUser, @Param('id', ParseUUIDPipe) itemId: string) {
    return this.vaultService.deleteItem(user.userId, itemId);
  }
}
