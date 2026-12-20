import { Controller, Get, ServiceUnavailableException } from '@nestjs/common';
import { SkipThrottle } from '@nestjs/throttler';
import { PrismaService } from '../../prisma/prisma.service';

@Controller('health')
@SkipThrottle()
export class HealthController {
  constructor(private readonly prisma: PrismaService) {}

  /** Liveness plus a database round trip, so "ok" means the server can really serve requests. */
  @Get()
  async check() {
    try {
      await this.prisma.$queryRaw`SELECT 1`;
    } catch {
      throw new ServiceUnavailableException({ status: 'degraded', service: 'vela-backend', database: 'unreachable' });
    }
    return {
      status: 'ok',
      service: 'vela-backend',
      database: 'ok',
      timestamp: new Date().toISOString(),
    };
  }
}
