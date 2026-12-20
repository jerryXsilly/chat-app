import { BadRequestException, ServiceUnavailableException, UnauthorizedException } from '@nestjs/common';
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
        updateMany: jest.fn().mockResolvedValue({count:1}),
        create: jest.fn(),
        findFirst: jest.fn(),
        update: jest.fn(),
        count: jest.fn().mockResolvedValue(0),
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
    // Explicit values take precedence over process.env, so these tests do not
    // depend on the shell they are started from (e.g. OTP_PROVIDER=off).
    config = new ConfigService({
      NODE_ENV: 'test',
      OTP_PROVIDER: 'console',
      OTP_RESEND_SECONDS: 60,
      OTP_HOURLY_LIMIT: 5,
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
    // The code is only ever handed to the delivery provider, never returned.
    expect(reqRes).not.toHaveProperty('devOtp');
    expect(JSON.stringify(reqRes)).not.toMatch(/\b\d{6}\b/);
    expect(otpProvider.sendOtp).toHaveBeenCalledTimes(1);
    const delivered = otpProvider.sendOtp.mock.calls[0][0];
    expect(delivered.identifier).toBe('alice@example.com');
    expect(delivered.code).toMatch(/^\d{6}$/);

    const expectedHash = hmacSha256(
      `alice@example.com:${OtpPurpose.SIGNUP}:${delivered.code}`,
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
      code: delivered.code,
    });

    expect(verifyRes.verified).toBe(true);
    expect(verifyRes.verificationToken).toBeTruthy();
    expect(prisma.otpVerification.updateMany).toHaveBeenCalledWith({
      where: { id: 'otp-1', consumedAt:null, attempts:{lt:5} },
      data: { consumedAt: expect.any(Date) },
    });
  });

  it('refuses email codes when no delivery provider is configured', async () => {
    const disabled = new AuthService(
      prisma,
      jwtService,
      new ConfigService({ NODE_ENV: 'test', OTP_PROVIDER: 'off' }),
      otpProvider,
    );
    expect(disabled.authOptions()).toMatchObject({ usernamePassword: true, recoveryCode: true, emailOtp: false });
    await expect(
      disabled.requestOtp({ identifier: 'alice@example.com', channel: OtpChannel.EMAIL, purpose: OtpPurpose.SIGNUP }),
    ).rejects.toThrow(ServiceUnavailableException);
    expect(prisma.otpVerification.create).not.toHaveBeenCalled();
    expect(otpProvider.sendOtp).not.toHaveBeenCalled();
  });

  it('never offers the console provider in production', () => {
    const prod = new AuthService(prisma, jwtService, new ConfigService({ NODE_ENV: 'production', OTP_PROVIDER: 'console' }), otpProvider);
    expect(prod.authOptions()).toMatchObject({ emailOtp: false, console: false });
  });

  it('invalidates the stored code when delivery fails', async () => {
    prisma.otpVerification.create.mockResolvedValue({ id: 'otp-fail' });
    otpProvider.sendOtp.mockRejectedValueOnce(new ServiceUnavailableException('smtp down'));
    await expect(
      service.requestOtp({ identifier: 'bob@example.com', channel: OtpChannel.EMAIL, purpose: OtpPurpose.SIGNUP }),
    ).rejects.toThrow(ServiceUnavailableException);
    expect(prisma.otpVerification.updateMany).toHaveBeenCalledWith({
      where: { id: 'otp-fail' },
      data: { consumedAt: expect.any(Date) },
    });
  });

  it('throttles repeated requests for the same address without revealing it', async () => {
    prisma.otpVerification.findFirst.mockResolvedValue({ createdAt: new Date(Date.now() - 5_000) });
    const res = await service.requestOtp({ identifier: 'carol@example.com', channel: OtpChannel.EMAIL, purpose: OtpPurpose.SIGNUP });
    expect(res).toEqual({ sent: true, expiresInSeconds: 300, resendAfterSeconds: 60 });
    expect(otpProvider.sendOtp).not.toHaveBeenCalled();
    expect(prisma.otpVerification.create).not.toHaveBeenCalled();
  });

  it('does not send login codes to addresses without an account', async () => {
    prisma.user.findFirst.mockResolvedValue(null);
    const res = await service.requestOtp({ identifier: 'nobody@example.com', channel: OtpChannel.EMAIL, purpose: OtpPurpose.LOGIN });
    expect(res.sent).toBe(true);
    expect(otpProvider.sendOtp).not.toHaveBeenCalled();
  });

  it('rejects phone codes (no SMS provider is used)', async () => {
    await expect(
      service.requestOtp({ identifier: '+14155552671', channel: OtpChannel.PHONE, purpose: OtpPurpose.SIGNUP }),
    ).rejects.toThrow(BadRequestException);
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

  it('resets the password with a recovery code and stores the replacement code', async () => {
    const used = 'A'.repeat(43);
    const replacement = 'B'.repeat(43);
    const secret = 'test-otp-secret-at-least-32-characters';
    prisma.user.findFirst.mockResolvedValue({ id: 'user-1', status: AccountStatus.ACTIVE });
    prisma.user.update.mockResolvedValue({});
    prisma.deviceSession.updateMany.mockResolvedValue({ count: 2 });

    await expect(
      service.confirmRecovery({ username: 'alice', recoveryCode: used, newRecoveryCode: replacement, newPassword: 'NewStrongPass1' }),
    ).resolves.toEqual({ recovered: true });

    expect(prisma.user.findFirst).toHaveBeenCalledWith({
      where: { profile: { username: 'alice' }, recoveryHash: hmacSha256(used, secret) },
    });
    const update = prisma.user.update.mock.calls[0][0];
    // Guarded by the old hash so a code can only be redeemed once.
    expect(update.where).toEqual({ id: 'user-1', recoveryHash: hmacSha256(used, secret) });
    expect(update.data.recoveryHash).toBe(hmacSha256(replacement, secret));
    expect(update.data.passwordHash).not.toContain('NewStrongPass1');
    expect(prisma.deviceSession.updateMany).toHaveBeenCalledWith({
      where: { userId: 'user-1', revokedAt: null },
      data: { revokedAt: expect.any(Date) },
    });
  });

  it('clears the used recovery code when no replacement is given and rejects reuse of the same code', async () => {
    const used = 'C'.repeat(43);
    prisma.user.findFirst.mockResolvedValue({ id: 'user-2', status: AccountStatus.ACTIVE });
    prisma.user.update.mockResolvedValue({});
    prisma.deviceSession.updateMany.mockResolvedValue({ count: 0 });

    await service.confirmRecovery({ username: 'bob', recoveryCode: used, newPassword: 'NewStrongPass1' });
    expect(prisma.user.update.mock.calls[0][0].data.recoveryHash).toBeNull();

    await expect(
      service.confirmRecovery({ username: 'bob', recoveryCode: used, newRecoveryCode: used, newPassword: 'NewStrongPass1' }),
    ).rejects.toThrow(BadRequestException);
  });

  it('signs out every other session but keeps the current one', async () => {
    prisma.deviceSession.updateMany.mockResolvedValue({ count: 3 });
    await expect(service.revokeOtherSessions('user-1', 'sess-current')).resolves.toEqual({ revoked: 3 });
    expect(prisma.deviceSession.updateMany).toHaveBeenCalledWith({
      where: { userId: 'user-1', id: { not: 'sess-current' }, revokedAt: null },
      data: { revokedAt: expect.any(Date) },
    });
  });

  it('rejects an unknown recovery code', async () => {
    prisma.user.findFirst.mockResolvedValue(null);
    await expect(
      service.confirmRecovery({ username: 'alice', recoveryCode: 'D'.repeat(43), newPassword: 'NewStrongPass1' }),
    ).rejects.toThrow(UnauthorizedException);
    expect(prisma.user.update).not.toHaveBeenCalled();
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
