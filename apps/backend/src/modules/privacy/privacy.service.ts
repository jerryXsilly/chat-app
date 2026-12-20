import { BadRequestException, Injectable, NotFoundException } from '@nestjs/common';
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

  private async assertUserExists(id: string) {
    const exists = await this.prisma.user.findUnique({ where: { id }, select: { id: true } });
    if (!exists) throw new NotFoundException('User not found');
  }

  async blockUser(userId: string, targetUserId: string) {
    if (userId === targetUserId) {
      throw new BadRequestException('Cannot block yourself');
    }
    await this.assertUserExists(targetUserId);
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
    await this.assertUserExists(dto.reportedUserId);
    if (dto.messageId) {
      // Only a message from the reported user, in a conversation the reporter is part of.
      const message = await this.prisma.message.findFirst({
        where: { id: dto.messageId, senderId: dto.reportedUserId, conversation: { participants: { some: { userId } } } },
        select: { id: true },
      });
      if (!message) throw new NotFoundException('Message not found');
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
