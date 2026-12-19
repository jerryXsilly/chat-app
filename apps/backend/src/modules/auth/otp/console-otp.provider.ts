import { Injectable, Logger } from '@nestjs/common';
import { OtpDeliveryPayload, OtpDeliveryProvider } from './otp-delivery.interface';

@Injectable()
export class ConsoleOtpProvider implements OtpDeliveryProvider {
  private readonly logger = new Logger(ConsoleOtpProvider.name);

  async sendOtp(payload: OtpDeliveryPayload): Promise<void> {
    if (process.env.NODE_ENV === 'production') {
      throw new Error(
        'ConsoleOtpProvider cannot be used in production. Configure a real SMS/Email OTP adapter.',
      );
    }
    this.logger.log(
      `[DEV OTP] channel=${payload.channel} purpose=${payload.purpose} target=${payload.identifier} code=${payload.code} ttl=${payload.expiresInSeconds}s`,
    );
  }
}
