import { BadRequestException, Injectable, Logger, ServiceUnavailableException } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { createTransport } from 'nodemailer';
import { ConsoleOtpProvider } from './console-otp.provider';
import { OtpDeliveryPayload, OtpDeliveryProvider } from './otp-delivery.interface';

/**
 * Optional email one-time codes.
 *
 * OTP_PROVIDER=off      (default) email codes are disabled and hidden in the app.
 * OTP_PROVIDER=console  development only: the code is printed in the backend console.
 * OTP_PROVIDER=smtp     any SMTP server: a free mailbox with an app password, or a
 *                       self-hosted relay. No paid service is required.
 */
@Injectable()
export class EmailOtpProvider implements OtpDeliveryProvider {
  private readonly logger = new Logger(EmailOtpProvider.name);

  constructor(private config: ConfigService) {}

  async sendOtp(payload: OtpDeliveryPayload) {
    const driver = this.config.get<string>('OTP_PROVIDER', 'off');
    if (driver === 'console' && this.config.get('NODE_ENV') !== 'production') {
      return new ConsoleOtpProvider().sendOtp(payload);
    }
    if (driver !== 'smtp') throw new ServiceUnavailableException('Email codes are disabled. Use your username and password.');
    if (payload.channel !== 'EMAIL') throw new BadRequestException('Only email codes are available.');

    const host = this.config.get<string>('SMTP_HOST');
    if (!host) {
      this.logger.error('OTP_PROVIDER=smtp but SMTP_HOST is not set');
      throw new ServiceUnavailableException('Email delivery is not configured.');
    }
    const port = Number(this.config.get('SMTP_PORT', 587));
    // TLS is required by default. SMTP_REQUIRE_TLS=false is only meant for a
    // self-hosted relay on the same machine/LAN (for example Mailpit while testing).
    const requireTLS = String(this.config.get('SMTP_REQUIRE_TLS', 'true')).toLowerCase() !== 'false';
    const user = this.config.get<string>('SMTP_USER');
    const pass = this.config.get<string>('SMTP_PASS');
    const from = this.config.get<string>('SMTP_FROM') || user;
    if (!from) {
      this.logger.error('OTP_PROVIDER=smtp needs SMTP_FROM or SMTP_USER');
      throw new ServiceUnavailableException('Email delivery is not configured.');
    }

    const mail = createTransport({
      host,
      port,
      secure: port === 465,
      requireTLS,
      ...(user ? { auth: { user, pass } } : {}),
      connectionTimeout: 10000,
      socketTimeout: 15000,
    });
    try {
      await mail.sendMail({
        from,
        to: payload.identifier,
        subject: 'Vela verification code',
        text: `Your Vela code is ${payload.code}. It expires in ${Math.round(payload.expiresInSeconds / 60)} minutes. Never share this code.`,
      });
    } catch (error) {
      // Log only the transport error class: never the code, address or credentials.
      this.logger.warn(`SMTP delivery failed (${(error as { code?: string })?.code ?? 'unknown'})`);
      throw new ServiceUnavailableException('Unable to deliver the email code.');
    }
  }
}
