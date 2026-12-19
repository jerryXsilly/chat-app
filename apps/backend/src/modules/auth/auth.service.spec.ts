import { UnauthorizedException } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { JwtService } from '@nestjs/jwt';
import { AccountStatus, DevicePlatform, OtpChannel, OtpPurpose } from '@prisma/client';
import { hashPassword, hmacSha256 } from '../../common/crypto/password.util';
import { AuthService } from './auth.service';

describe('AuthService', () => {
  let service: AuthService;
  let prisma: any;
  let jwtService: JwtService;
  let config: ConfigService;
  let otpProvider: { sendOtp: jest.Mock };

  beforeEach(() => {
    prisma = {
      otpVerification: {
        create: jest.fn(),
        findFirst: jest.fn(),
        update: jest.fn(),
      },
      user: {
        create: jest.fn(),
        findFirst: jest.fn(),
        findUnique: jest.fn(),
        update: jest.fn(),
      },
      deviceSession: {
        create: jest.fn(),
        findUnique: jest.fn(),
        update: jest.fn(),
        updateMany: jest.fn(),
        findMany: jest.fn(),
      },
      $transaction: jest.fn(async (arg: any) => {
        if (typeof arg === 'function') {
          return arg(prisma);
        }
        return Promise.all(arg);
      }),
    };

    jwtService = new JwtService();
    config = new ConfigService({
      NODE_ENV: 'test',
      OTP_HMAC_SECRET: 'test-otp-secret-at-least-32-characters',
      JWT_ACCESS_SECRET: 'test-access-secret-at-least-32-characters',
      JWT_REFRESH_SECRET: 'test-refresh-secret-at-least-32-characters',
      OTP_TTL_SECONDS: 300,
      OTP_MAX_ATTEMPTS: 5,
      JWT_ACCESS_TTL_SECONDS: 900,
      JWT_REFRESH_TTL_DAYS: 30,
    });
    otpProvider = { sendOtp: jest.fn().mockResolvedValue(undefined) };

    service = new AuthService(prisma, jwtService, config, otpProvider);
  });

  it('requests and verifies an OTP code', async () => {
    prisma.otpVerification.create.mockResolvedValue({ id: 'otp-1' });
    const reqRes = await service.requestOtp({
      identifier: 'Alice@Example.com',
      channel: OtpChannel.EMAIL,
      purpose: OtpPurpose.SIGNUP,
    });

    expect(reqRes.sent).toBe(true);
    expect(reqRes.devOtp).toMatch(/^\d{6}$/);
    expect(otpProvider.sendOtp).toHaveBeenCalledTimes(1);

    const expectedHash = hmacSha256(
      `alice@example.com:${OtpPurpose.SIGNUP}:${reqRes.devOtp}`,
      'test-otp-secret-at-least-32-characters',
    );
    prisma.otpVerification.findFirst.mockResolvedValue({
      id: 'otp-1',
      identifier: 'alice@example.com',
      channel: OtpChannel.EMAIL,
      purpose: OtpPurpose.SIGNUP,
      codeHash: expectedHash,
      attempts: 0,
      expiresAt: new Date(Date.now() + 60_000),
      consumedAt: null,
    });

    const verifyRes = await service.verifyOtp({
      identifier: 'alice@example.com',
      channel: OtpChannel.EMAIL,
      purpose: OtpPurpose.SIGNUP,
      code: reqRes.devOtp!,
    });

    expect(verifyRes.verified).toBe(true);
    expect(verifyRes.verificationToken).toBeTruthy();
    expect(prisma.otpVerification.update).toHaveBeenCalledWith({
      where: { id: 'otp-1' },
      data: { consumedAt: expect.any(Date) },
    });
  });

  it('increments attempts and rejects wrong OTP', async () => {
    prisma.otpVerification.findFirst.mockResolvedValue({
      id: 'otp-2',
      codeHash: hmacSha256(
        'alice@example.com:SIGNUP:123456',
        'test-otp-secret-at-least-32-characters',
      ),
      attempts: 1,
      expiresAt: new Date(Date.now() + 60_000),
      consumedAt: null,
    });

    await expect(
      service.verifyOtp({
        identifier: 'alice@example.com',
        channel: OtpChannel.EMAIL,
        purpose: OtpPurpose.SIGNUP,
        code: '000000',
      }),
    ).rejects.toThrow(UnauthorizedException);

    expect(prisma.otpVerification.update).toHaveBeenCalledWith({
      where: { id: 'otp-2' },
      data: { attempts: { increment: 1 } },
    });
  });

  it('logs in with valid password and rotates refresh tokens', async () => {
    const pwHash = await hashPassword('StrongPass123!');
    prisma.user.findFirst.mockResolvedValue({
      id: 'user-1',
      email: 'alice@example.com',
      phoneE164: null,
      passwordHash: pwHash,
      isVerified: true,
      status: AccountStatus.ACTIVE,
      createdAt: new Date(),
      profile: { username: 'alice', displayName: 'Alice' },
      privacySettings: {},
    });
    prisma.deviceSession.create.mockResolvedValue({ id: 'sess-1' });
    prisma.deviceSession.update.mockResolvedValue({});

    const loginRes = await service.login({
      identifier: 'alice@example.com',
      password: 'StrongPass123!',
      deviceName: 'Pixel 9',
      platform: DevicePlatform.ANDROID,
    });

    expect(loginRes.accessToken).toBeTruthy();
    expect(loginRes.refreshToken).toBeTruthy();

    const storedRefreshHash = hmacSha256(
      loginRes.refreshToken,
      'test-refresh-secret-at-least-32-characters',
    );
    prisma.deviceSession.findUnique.mockResolvedValue({
      id: 'sess-1',
      userId: 'user-1',
      refreshTokenHash: storedRefreshHash,
      revokedAt: null,
      user: { status: AccountStatus.ACTIVE },
    });

    const refreshed = await service.refresh({ refreshToken: loginRes.refreshToken });
    expect(refreshed.accessToken).toBeTruthy();
    expect(refreshed.refreshToken).toBeTruthy();
  });

  it('revokes session on refresh token reuse', async () => {
    const token = await jwtService.signAsync(
      { sub: 'user-1', sid: 'sess-1', jti: 'j1', type: 'refresh' },
      { secret: 'test-refresh-secret-at-least-32-characters', expiresIn: '30d' },
    );
    prisma.deviceSession.findUnique.mockResolvedValue({
      id: 'sess-1',
      userId: 'user-1',
      refreshTokenHash: hmacSha256('newer-token', 'test-refresh-secret-at-least-32-characters'),
      revokedAt: null,
      user: { status: AccountStatus.ACTIVE },
    });

    await expect(service.refresh({ refreshToken: token })).rejects.toThrow(
      UnauthorizedException,
    );
    expect(prisma.deviceSession.update).toHaveBeenCalledWith({
      where: { id: 'sess-1' },
      data: { revokedAt: expect.any(Date) },
    });
  });
});
