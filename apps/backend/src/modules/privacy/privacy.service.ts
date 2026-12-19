import { BadRequestException, Injectable } from '@nestjs/common';
import { PrismaService } from '../../prisma/prisma.service';
import { CreateReportDto, UpdatePrivacyDto } from './dto/privacy.dto';

@Injectable()
export class PrivacyService {
  constructor(private readonly prisma: PrismaService) {}

  async getSettings(userId: string) {
    return this.prisma.userPrivacySettings.upsert({
      where: { userId },
      update: {},
      create: { userId },
    });
  }

  async updateSettings(userId: string, dto: UpdatePrivacyDto) {
    return this.prisma.userPrivacySettings.upsert({
      where: { userId },
      update: dto,
      create: { userId, ...dto },
    });
  }

  async listBlocked(userId: string) {
    return this.prisma.blockedUser.findMany({
      where: { blockerId: userId },
      include: {
        blocked: {
          select: {
            id: true,
            profile: {
              select: {
                username: true,
                displayName: true,
                avatarObjectKey: true,
              },
            },
          },
        },
      },
      orderBy: { createdAt: 'desc' },
    });
  }

  async blockUser(userId: string, targetUserId: string) {
    if (userId === targetUserId) {
      throw new BadRequestException('Cannot block yourself');
    }
    await this.prisma.blockedUser.upsert({
      where: {
        blockerId_blockedId: { blockerId: userId, blockedId: targetUserId },
      },
      update: {},
      create: { blockerId: userId, blockedId: targetUserId },
    });
    return { blocked: true };
  }

  async unblockUser(userId: string, targetUserId: string) {
    await this.prisma.blockedUser.deleteMany({
      where: { blockerId: userId, blockedId: targetUserId },
    });
    return { blocked: false };
  }

  async reportUser(userId: string, dto: CreateReportDto) {
    if (userId === dto.reportedUserId) {
      throw new BadRequestException('Cannot report yourself');
    }
    const report = await this.prisma.userReport.create({
      data: {
        reporterId: userId,
        reportedUserId: dto.reportedUserId,
        messageId: dto.messageId ?? null,
        reason: dto.reason.trim(),
        details: dto.details?.trim() ?? null,
      },
    });
    return { id: report.id, submitted: true };
  }
}
