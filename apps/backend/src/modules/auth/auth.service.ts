import {
  BadRequestException,
  ConflictException,
  Inject,
  Injectable,
  NotFoundException,
  UnauthorizedException,
} from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { JwtService } from '@nestjs/jwt';
import { AccountStatus, OtpChannel, OtpPurpose, Prisma } from '@prisma/client';
import { v4 as uuidv4 } from 'uuid';
import {
  generateNumericOtp,
  hashPassword,
  hmacSha256,
  timingSafeHexEqual,
  verifyPassword,
} from '../../common/crypto/password.util';
import { PrismaService } from '../../prisma/prisma.service';
import {
  ChangePasswordDto,
  ConfirmRecoveryDto,
  LoginDto,
  RefreshTokenDto,
  RequestOtpDto,
  SignupDto,
  VerifyOtpDto,
} from './dto/auth.dto';
import { OTP_DELIVERY_PROVIDER, OtpDeliveryProvider } from './otp/otp-delivery.interface';

interface VerificationJwtPayload {
  identifier: string;
  channel: OtpChannel;
  purpose: OtpPurpose;
  type: 'otp_verification';
}

interface RefreshJwtPayload {
  sub: string;
  sid: string;
  jti: string;
  type: 'refresh';
}

@Injectable()
export class AuthService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly jwtService: JwtService,
    private readonly config: ConfigService,
    @Inject(OTP_DELIVERY_PROVIDER) private readonly otpDelivery: OtpDeliveryProvider,
  ) {}

  private normalizeIdentifier(raw: string, channel?: OtpChannel): string {
    const trimmed = raw.trim();
    if (channel === OtpChannel.EMAIL || trimmed.includes('@')) {
      return trimmed.toLowerCase();
    }
    return trimmed;
  }

  private getOtpSecret(): string {
    return this.config.get<string>(
      'OTP_HMAC_SECRET',
      'vela-dev-otp-hmac-secret-minimum-32-characters',
    );
  }

  private getAccessSecret(): string {
    return this.config.get<string>(
      'JWT_ACCESS_SECRET',
      'vela-dev-access-secret-minimum-32-characters-long',
    );
  }

  private getRefreshSecret(): string {
    return this.config.get<string>(
      'JWT_REFRESH_SECRET',
      'vela-dev-refresh-secret-minimum-32-characters-long',
    );
  }

  async requestOtp(dto: RequestOtpDto) {
    const identifier = this.normalizeIdentifier(dto.identifier, dto.channel);
    const ttlSeconds = Number(this.config.get('OTP_TTL_SECONDS', 300));
    const code = generateNumericOtp(6);
    const codeHash = hmacSha256(`${identifier}:${dto.purpose}:${code}`, this.getOtpSecret());
    const expiresAt = new Date(Date.now() + ttlSeconds * 1000);

    await this.prisma.otpVerification.create({
      data: {
        identifier,
        channel: dto.channel,
        purpose: dto.purpose,
        codeHash,
        expiresAt,
      },
    });

    await this.otpDelivery.sendOtp({
      identifier,
      channel: dto.channel,
      purpose: dto.purpose,
      code,
      expiresInSeconds: ttlSeconds,
    });

    return {
      sent: true,
      expiresInSeconds: ttlSeconds,
      ...(this.config.get('NODE_ENV') === 'test' ? { devOtp: code } : {}),
    };
  }

  async verifyOtp(dto: VerifyOtpDto) {
    const identifier = this.normalizeIdentifier(dto.identifier, dto.channel);
    const maxAttempts = Number(this.config.get('OTP_MAX_ATTEMPTS', 5));

    const record = await this.prisma.otpVerification.findFirst({
      where: {
        identifier,
        channel: dto.channel,
        purpose: dto.purpose,
        consumedAt: null,
        expiresAt: { gt: new Date() },
      },
      orderBy: { createdAt: 'desc' },
    });

    if (!record) {
      throw new BadRequestException('OTP expired or not found');
    }

    if (record.attempts >= maxAttempts) {
      throw new UnauthorizedException('Maximum OTP verification attempts exceeded');
    }

    const expectedHash = hmacSha256(`${identifier}:${dto.purpose}:${dto.code}`, this.getOtpSecret());
    if (!timingSafeHexEqual(expectedHash, record.codeHash)) {
      await this.prisma.otpVerification.update({
        where: { id: record.id },
        data: { attempts: { increment: 1 } },
      });
      throw new UnauthorizedException('Invalid verification code');
    }

    await this.prisma.otpVerification.update({
      where: { id: record.id },
      data: { consumedAt: new Date() },
    });

    const verificationToken = await this.jwtService.signAsync(
      {
        identifier,
        channel: dto.channel,
        purpose: dto.purpose,
        type: 'otp_verification',
      } satisfies VerificationJwtPayload,
      {
        secret: this.getOtpSecret(),
        expiresIn: '15m',
      },
    );

    return {
      verified: true,
      verificationToken,
    };
  }

  private async verifyScopedOtpToken(
    token: string,
    expectedPurpose: OtpPurpose,
  ): Promise<VerificationJwtPayload> {
    try {
      const payload = await this.jwtService.verifyAsync<VerificationJwtPayload>(token, {
        secret: this.getOtpSecret(),
      });
      if (payload.type !== 'otp_verification' || payload.purpose !== expectedPurpose) {
        throw new UnauthorizedException('Invalid verification token purpose');
      }
      return payload;
    } catch {
      throw new UnauthorizedException('Invalid or expired verification token');
    }
  }

  async signup(dto: SignupDto, ipAddress?: string) {
    const verified = await this.verifyScopedOtpToken(dto.verificationToken, OtpPurpose.SIGNUP);

    const email =
      verified.channel === OtpChannel.EMAIL
        ? verified.identifier
        : dto.email?.trim().toLowerCase() ?? null;
    const phoneE164 =
      verified.channel === OtpChannel.PHONE ? verified.identifier : dto.phoneE164?.trim() ?? null;

    if (!email && !phoneE164) {
      throw new BadRequestException('Either email or phone number is required');
    }

    const normalizedUsername = dto.username.trim().toLowerCase();
    const passwordHash = await hashPassword(dto.password);
    const ipHash = ipAddress ? hmacSha256(ipAddress, this.getOtpSecret()) : null;

    try {
      const created = await this.prisma.$transaction(async (tx) => {
        const user = await tx.user.create({
          data: {
            email,
            phoneE164,
            passwordHash,
            isVerified: true,
            profile: {
              create: {
                username: normalizedUsername,
                displayName: dto.displayName.trim(),
                publicIdentityKey: dto.publicIdentityKey ?? null,
              },
            },
            privacySettings: {
              create: {},
            },
          },
          include: {
            profile: true,
            privacySettings: true,
          },
        });

        const session = await tx.deviceSession.create({
          data: {
            userId: user.id,
            deviceName: dto.deviceName.trim(),
            platform: dto.platform,
            refreshTokenHash: 'pending',
            ipHash,
          },
        });

        return { user, session };
      });

      const tokens = await this.issueSessionTokens(created.user.id, created.session.id);

      return {
        user: this.sanitizeUser(created.user),
        sessionId: created.session.id,
        ...tokens,
      };
    } catch (error) {
      if (error instanceof Prisma.PrismaClientKnownRequestError && error.code === 'P2002') {
        throw new ConflictException('Email, phone number, or username is already registered');
      }
      throw error;
    }
  }

  async login(dto: LoginDto, ipAddress?: string) {
    const identifier = this.normalizeIdentifier(dto.identifier);

    const user = await this.prisma.user.findFirst({
      where: {
        OR: [{ email: identifier }, { phoneE164: identifier }],
      },
      include: {
        profile: true,
        privacySettings: true,
      },
    });

    if (!user || user.status !== AccountStatus.ACTIVE) {
      throw new UnauthorizedException('Invalid credentials');
    }

    if (dto.verificationToken) {
      const verified = await this.verifyScopedOtpToken(dto.verificationToken, OtpPurpose.LOGIN);
      if (verified.identifier !== identifier) {
        throw new UnauthorizedException('Verification token does not match account');
      }
    } else if (dto.password) {
      const valid = await verifyPassword(dto.password, user.passwordHash);
      if (!valid) {
        throw new UnauthorizedException('Invalid credentials');
      }
    } else {
      throw new BadRequestException('Provide password or OTP verificationToken');
    }

    const ipHash = ipAddress ? hmacSha256(ipAddress, this.getOtpSecret()) : null;
    const session = await this.prisma.deviceSession.create({
      data: {
        userId: user.id,
        deviceName: dto.deviceName.trim(),
        platform: dto.platform,
        refreshTokenHash: 'pending',
        ipHash,
      },
    });

    const tokens = await this.issueSessionTokens(user.id, session.id);

    return {
      user: this.sanitizeUser(user),
      sessionId: session.id,
      ...tokens,
    };
  }

  async refresh(dto: RefreshTokenDto) {
    let payload: RefreshJwtPayload;
    try {
      payload = await this.jwtService.verifyAsync<RefreshJwtPayload>(dto.refreshToken, {
        secret: this.getRefreshSecret(),
      });
    } catch {
      throw new UnauthorizedException('Invalid or expired refresh token');
    }

    if (payload.type !== 'refresh' || !payload.sub || !payload.sid) {
      throw new UnauthorizedException('Invalid refresh token');
    }

    const session = await this.prisma.deviceSession.findUnique({
      where: { id: payload.sid },
      include: { user: { select: { status: true } } },
    });

    if (!session || session.userId !== payload.sub || session.revokedAt !== null) {
      throw new UnauthorizedException('Session is revoked');
    }

    if (session.user.status !== AccountStatus.ACTIVE) {
      throw new UnauthorizedException('Account is inactive');
    }

    const incomingHash = hmacSha256(dto.refreshToken, this.getRefreshSecret());
    if (!timingSafeHexEqual(incomingHash, session.refreshTokenHash)) {
      await this.prisma.deviceSession.update({
        where: { id: session.id },
        data: { revokedAt: new Date() },
      });
      throw new UnauthorizedException('Refresh token reuse detected; session revoked');
    }

    return this.issueSessionTokens(session.userId, session.id);
  }

  async logout(userId: string, sessionId: string) {
    await this.prisma.deviceSession.updateMany({
      where: { id: sessionId, userId, revokedAt: null },
      data: { revokedAt: new Date() },
    });
    return { loggedOut: true };
  }

  async confirmRecovery(dto: ConfirmRecoveryDto) {
    const verified = await this.verifyScopedOtpToken(dto.verificationToken, OtpPurpose.RECOVERY);

    const user = await this.prisma.user.findFirst({
      where: {
        OR: [{ email: verified.identifier }, { phoneE164: verified.identifier }],
      },
    });

    if (!user || user.status !== AccountStatus.ACTIVE) {
      throw new NotFoundException('Account not found');
    }

    const newPasswordHash = await hashPassword(dto.newPassword);
    await this.prisma.$transaction([
      this.prisma.user.update({
        where: { id: user.id },
        data: { passwordHash: newPasswordHash },
      }),
      this.prisma.deviceSession.updateMany({
        where: { userId: user.id, revokedAt: null },
        data: { revokedAt: new Date() },
      }),
    ]);

    return { recovered: true };
  }

  async changePassword(userId: string, currentSessionId: string, dto: ChangePasswordDto) {
    const user = await this.prisma.user.findUnique({ where: { id: userId } });
    if (!user || user.status !== AccountStatus.ACTIVE) {
      throw new UnauthorizedException('Account not found');
    }

    const matches = await verifyPassword(dto.currentPassword, user.passwordHash);
    if (!matches) {
      throw new UnauthorizedException('Current password is incorrect');
    }

    const newPasswordHash = await hashPassword(dto.newPassword);
    await this.prisma.$transaction([
      this.prisma.user.update({
        where: { id: userId },
        data: { passwordHash: newPasswordHash },
      }),
      this.prisma.deviceSession.updateMany({
        where: { userId, id: { not: currentSessionId }, revokedAt: null },
        data: { revokedAt: new Date() },
      }),
    ]);

    return { updated: true };
  }

  async listSessions(userId: string, currentSessionId: string) {
    const sessions = await this.prisma.deviceSession.findMany({
      where: { userId, revokedAt: null },
      orderBy: { lastActiveAt: 'desc' },
      select: {
        id: true,
        deviceName: true,
        platform: true,
        lastActiveAt: true,
        createdAt: true,
      },
    });

    return sessions.map((s) => ({
      ...s,
      isCurrent: s.id === currentSessionId,
    }));
  }

  async revokeSession(userId: string, targetSessionId: string) {
    const result = await this.prisma.deviceSession.updateMany({
      where: { id: targetSessionId, userId, revokedAt: null },
      data: { revokedAt: new Date() },
    });
    if (result.count === 0) {
      throw new NotFoundException('Active session not found');
    }
    return { revoked: true };
  }

  private async issueSessionTokens(userId: string, sessionId: string) {
    const accessTtl = Number(this.config.get('JWT_ACCESS_TTL_SECONDS', 900));
    const refreshTtlDays = Number(this.config.get('JWT_REFRESH_TTL_DAYS', 30));

    const accessToken = await this.jwtService.signAsync(
      { sub: userId, sid: sessionId, type: 'access' },
      { secret: this.getAccessSecret(), expiresIn: accessTtl },
    );

    const refreshToken = await this.jwtService.signAsync(
      { sub: userId, sid: sessionId, jti: uuidv4(), type: 'refresh' } satisfies RefreshJwtPayload,
      { secret: this.getRefreshSecret(), expiresIn: `${refreshTtlDays}d` },
    );

    const refreshTokenHash = hmacSha256(refreshToken, this.getRefreshSecret());
    await this.prisma.deviceSession.update({
      where: { id: sessionId },
      data: { refreshTokenHash, lastActiveAt: new Date() },
    });

    return {
      accessToken,
      refreshToken,
      expiresInSeconds: accessTtl,
    };
  }

  private sanitizeUser(user: {
    id: string;
    email: string | null;
    phoneE164: string | null;
    isVerified: boolean;
    createdAt: Date;
    profile: unknown;
    privacySettings: unknown;
  }) {
    return {
      id: user.id,
      email: user.email,
      phoneE164: user.phoneE164,
      isVerified: user.isVerified,
      createdAt: user.createdAt,
      profile: user.profile,
      privacySettings: user.privacySettings,
    };
  }
}
