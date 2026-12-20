import { ValidationPipe } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { NestFactory } from '@nestjs/core';
import helmet from 'helmet';
import { AppModule } from './app.module';

export async function bootstrap() {
  const app = await NestFactory.create(AppModule);
  const config = app.get(ConfigService);

  if (process.env.NODE_ENV === 'production') {
    for (const key of ['JWT_ACCESS_SECRET','JWT_REFRESH_SECRET','OTP_HMAC_SECRET']) {
      const value = process.env[key] ?? '';
      if (value.length < 32 || /^(change-me|vela-dev|REPLACE)/.test(value)) throw Error('Configure '+key);
    }
  }
  app.use(helmet());
  app.enableCors({
    origin: config.get<string>('CORS_ORIGIN')?.split(',') ?? false,
    credentials: true,
  });

  app.setGlobalPrefix(config.get<string>('API_PREFIX', 'api/v1'));
  app.useGlobalPipes(
    new ValidationPipe({
      whitelist: true,
      forbidNonWhitelisted: true,
      transform: true,
    }),
  );

  const port = Number(config.get('PORT', 3000));
  await app.listen(port, config.get<string>('HOST','127.0.0.1'));
  return app;
}

if (require.main === module) void bootstrap();
