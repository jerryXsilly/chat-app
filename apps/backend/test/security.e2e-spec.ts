import { INestApplication, ValidationPipe } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import helmet from 'helmet';
import * as request from 'supertest';
import { AppModule } from '../src/app.module';
import { PrismaService } from '../src/prisma/prisma.service';

describe('Security & API Guardrails (e2e)', () => {
  let app: INestApplication;

  beforeAll(async () => {
    const mockPrisma = {
      $connect: jest.fn(),
      $disconnect: jest.fn(),
      $queryRaw: jest.fn().mockResolvedValue([{ ok: 1 }]),
      otpVerification: { create: jest.fn() },
    };

    const moduleRef = await Test.createTestingModule({
      imports: [AppModule],
    })
      .overrideProvider(PrismaService)
      .useValue(mockPrisma)
      .compile();

    app = moduleRef.createNestApplication();
    app.use(helmet());
    app.setGlobalPrefix('api/v1');
    app.useGlobalPipes(
      new ValidationPipe({
        whitelist: true,
        forbidNonWhitelisted: true,
        transform: true,
      }),
    );
    await app.init();
  });

  afterAll(async () => {
    await app.close();
  });

  it('GET /api/v1/health returns ok with Helmet security headers', async () => {
    const res = await request(app.getHttpServer()).get('/api/v1/health').expect(200);
    expect(res.body.status).toBe('ok');
    expect(res.headers['x-content-type-options']).toBe('nosniff');
  });

  it('hides email codes when no delivery provider is configured', async () => {
    const res = await request(app.getHttpServer()).get('/api/v1/auth/options').expect(200);
    expect(res.body).toMatchObject({ usernamePassword: true, recoveryCode: true });
    if (!process.env.OTP_PROVIDER || process.env.OTP_PROVIDER === 'off') expect(res.body.emailOtp).toBe(false);
  });

  it('rejects unauthenticated access to protected endpoints', async () => {
    await request(app.getHttpServer()).get('/api/v1/users/me').expect(401);
    await request(app.getHttpServer()).get('/api/v1/conversations').expect(401);
    await request(app.getHttpServer()).get('/api/v1/calls/ice-servers').expect(401);
    await request(app.getHttpServer()).get('/api/v1/vault/sync').expect(401);
    await request(app.getHttpServer()).get('/api/v1/notifications').expect(401);
  });

  it('rejects non-whitelisted properties in DTOs', async () => {
    await request(app.getHttpServer())
      .post('/api/v1/auth/otp/request')
      .send({
        identifier: 'alice@example.com',
        channel: 'EMAIL',
        purpose: 'SIGNUP',
        maliciousExtraField: 'admin',
      })
      .expect(400);
  });
});
