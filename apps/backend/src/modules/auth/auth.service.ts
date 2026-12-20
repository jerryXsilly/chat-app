import {
  BadRequestException,
  ConflictException,
  Inject,
  Injectable,
  NotFoundException,
  ServiceUnavailableException,
  UnauthorizedException,
} from '@nestjs/common';
import {revoke} from './session-events';
import { isEmail } from 'class-validator';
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
  ChangePasswordDto, RotateRecoveryDto,
  ConfirmRecoveryDto,
  LoginDto,
  RefreshTokenDto,
  RequestOtpDto,
  SignupDto,
  VerifyOtpDto,
} from './dto/auth.dto';
import { OTP_DELIVERY_PROVIDER, OtpDeliveryProvider } from './otp/otp-delivery.interface';

interface VerificationJwtPayload {
  otpId:string;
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

  /**
   * Sign-in methods this server can offer. Username + password with one-time
   * recovery codes is always available; email codes only when a delivery
   * driver is configured (`smtp`, or `console` outside production).
   */
  authOptions() {
    const driver = this.config.get<string>('OTP_PROVIDER', 'off');
    const consoleDriver = driver === 'console' && this.config.get<string>('NODE_ENV') !== 'production';
    return {
      usernamePassword: true,
      recoveryCode: true,
      emailOtp: driver === 'smtp' || consoleDriver,
      console: consoleDriver,
    };
  }

  async requestOtp(dto: RequestOtpDto) {
    if (!this.authOptions().emailOtp) {
      throw new ServiceUnavailableException('Email codes are disabled. Use your username and password.');
    }
    if (dto.channel !== OtpChannel.EMAIL) throw new BadRequestException('Only email codes are available.');
    const identifier = this.normalizeIdentifier(dto.identifier, dto.channel);
    if (!isEmail(identifier)) throw new BadRequestException('Invalid address');
    const ttlSeconds = Number(this.config.get('OTP_TTL_SECONDS', 300));
    const resendAfterSeconds = Number(this.config.get('OTP_RESEND_SECONDS', 60));
    const hourlyLimit = Number(this.config.get('OTP_HOURLY_LIMIT', 5));
    // The response is identical whether or not a code was actually sent, so this
    // endpoint cannot be used to discover which addresses have accounts.
    const response = { sent: true, expiresInSeconds: ttlSeconds, resendAfterSeconds };

    if (dto.purpose !== OtpPurpose.SIGNUP) {
      const account = await this.prisma.user.findFirst({
        where: { email: identifier, status: AccountStatus.ACTIVE },
        select: { id: true },
      });
      if (!account) return response;
    }

    // Per-address throttling (in addition to the per-IP route throttle):
    // one code per resend window and a small hourly cap.
    const now = Date.now();
    const sentLastHour = await this.prisma.otpVerification.count({
      where: { identifier, channel: dto.channel, createdAt: { gt: new Date(now - 3_600_000) } },
    });
    const latest = await this.prisma.otpVerification.findFirst({
      where: { identifier, channel: dto.channel, purpose: dto.purpose },
      orderBy: { createdAt: 'desc' },
      select: { createdAt: true },
    });
    if (sentLastHour >= hourlyLimit || (latest && now - latest.createdAt.getTime() < resendAfterSeconds * 1000)) {
      return response;
    }

    const code = generateNumericOtp(6);
    const codeHash = hmacSha256(`${identifier}:${dto.purpose}:${code}`, this.getOtpSecret());
    const expiresAt = new Date(now + ttlSeconds * 1000);

    await this.prisma.otpVerification.updateMany({where:{identifier,channel:dto.channel,purpose:dto.purpose,consumedAt:null},data:{consumedAt:new Date()}});
    const created = await this.prisma.otpVerification.create({
      data: {
        identifier,
        channel: dto.channel,
        purpose: dto.purpose,
        codeHash,
        expiresAt,
      },
    });

    try {
      await this.otpDelivery.sendOtp({
        identifier,
        channel: dto.channel,
        purpose: dto.purpose,
        code,
        expiresInSeconds: ttlSeconds,
      });
    } catch (error) {
      // Never leave a redeemable code behind that the user did not receive.
      await this.prisma.otpVerification.updateMany({ where: { id: created.id }, data: { consumedAt: new Date() } });
      throw error;
    }

    return response;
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

    const consumed = await this.prisma.otpVerification.updateMany({where:{id:record.id, consumedAt:null,attempts:{lt:maxAttempts}}, data:{consumedAt:new Date()}});
    if(!consumed.count) throw new UnauthorizedException('Code has expired');

    const verificationToken = await this.jwtService.signAsync(
      {
        identifier,
        channel: dto.channel,
        purpose: dto.purpose,
        type: 'otp_verification',otpId:record.id,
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
      if (!payload.otpId) throw new UnauthorizedException();
      const claim=await this.prisma.otpVerification.updateMany({where:{id:payload.otpId,redeemedAt:null,consumedAt:{not:null}},data:{redeemedAt:new Date()}});
      if(!claim.count) throw new UnauthorizedException();
      return payload;
    } catch {
      throw new UnauthorizedException('Invalid or expired verification token');
    }
  }

  async signup(dto: SignupDto, ipAddress?: string) {
    const verified = dto.verificationToken ? await this.verifyScopedOtpToken(dto.verificationToken, OtpPurpose.SIGNUP) : null;
    if(!verified && (!dto.recoveryCode || dto.email || dto.phoneE164)) throw new BadRequestException('Use an account recovery code or verify your contact');
    const email=verified?.channel===OtpChannel.EMAIL?verified.identifier:null;
    const phoneE164=verified?.channel===OtpChannel.PHONE?verified.identifier:null;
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
            isVerified: !!verified,
            recoveryHash: dto.recoveryCode ? hmacSha256(dto.recoveryCode,this.getOtpSecret()) : null,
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
        OR: [{ email: identifier }, { phoneE164: identifier }, ...(!dto.verificationToken ? [{profile:{username:identifier.toLowerCase().replace(/^@/,'')}}] : [])],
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
      revoke({userId:session.userId,sessionId:session.id});
      throw new UnauthorizedException('Refresh token reuse detected; session revoked');
    }

    return this.issueSessionTokens(session.userId, session.id,incomingHash);
  }

  async logout(userId: string, sessionId: string) {
    await this.prisma.deviceSession.updateMany({
      where: { id: sessionId, userId, revokedAt: null },
      data: { revokedAt: new Date() },
    });
    revoke({userId,sessionId});
    return { loggedOut: true };
  }

  async confirmRecovery(dto: ConfirmRecoveryDto) {
    if (dto.newRecoveryCode && dto.newRecoveryCode === dto.recoveryCode) {
      throw new BadRequestException('Choose a new recovery code');
    }
    const verified=dto.verificationToken?await this.verifyScopedOtpToken(dto.verificationToken,OtpPurpose.RECOVERY):null;
    if(!verified && (!dto.username || !dto.recoveryCode)) throw new BadRequestException('Provide your username and recovery code');
    const recoveryHash = !verified ? hmacSha256(dto.recoveryCode!,this.getOtpSecret()):null;
    const user=await this.prisma.user.findFirst({where:verified?{OR:[{email:verified.identifier},{phoneE164:verified.identifier}]}:{profile:{username:dto.username!},recoveryHash}});
    if(!user||user.status!==AccountStatus.ACTIVE) throw new UnauthorizedException('Invalid account or recovery code');
    const newPasswordHash = await hashPassword(dto.newPassword);
    // The used code is always invalidated; a replacement supplied by the client
    // is stored in the same update so the account never loses its recovery option.
    const nextRecoveryHash = dto.newRecoveryCode ? hmacSha256(dto.newRecoveryCode, this.getOtpSecret()) : null;
    await this.prisma.$transaction([
      this.prisma.user.update({
        where: { id: user.id, ...(!verified?{recoveryHash}:{}) },
        data: { passwordHash: newPasswordHash, recoveryHash: nextRecoveryHash },
      }),
      this.prisma.deviceSession.updateMany({
        where: { userId: user.id, revokedAt: null },
        data: { revokedAt: new Date() },
      }),
    ]);

    revoke({userId:user.id});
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

    revoke({userId,except:currentSessionId});
    return { updated: true };
  }

  async rotateRecovery(userId:string, dto:RotateRecoveryDto) {
    const user=await this.prisma.user.findUniqueOrThrow({where:{id:userId}});
    if (!(await verifyPassword(dto.currentPassword,user.passwordHash))) throw new UnauthorizedException('Incorrect password');
    await this.prisma.user.update({where:{id:userId},data:{recoveryHash:hmacSha256(dto.recoveryCode,this.getOtpSecret())}});
    return {updated:true};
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
    revoke({userId,sessionId:targetSessionId});
    return { revoked: true };
  }

  async revokeOtherSessions(userId: string, currentSessionId: string) {
    const result = await this.prisma.deviceSession.updateMany({
      where: { userId, id: { not: currentSessionId }, revokedAt: null },
      data: { revokedAt: new Date() },
    });
    revoke({ userId, except: currentSessionId });
    return { revoked: result.count };
  }

  private async issueSessionTokens(userId: string, sessionId: string,currentHash='pending') {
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
      where: { id: sessionId,refreshTokenHash:currentHash,revokedAt:null },
      data: { refreshTokenHash, lastActiveAt: new Date() },
    }).catch(()=>{throw new UnauthorizedException('Session token no longer current');});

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
