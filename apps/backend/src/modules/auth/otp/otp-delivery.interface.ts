import { OtpChannel, OtpPurpose } from '@prisma/client';

export const OTP_DELIVERY_PROVIDER = Symbol('OTP_DELIVERY_PROVIDER');

export interface OtpDeliveryPayload {
  identifier: string;
  channel: OtpChannel;
  purpose: OtpPurpose;
  code: string;
  expiresInSeconds: number;
}

export interface OtpDeliveryProvider {
  sendOtp(payload: OtpDeliveryPayload): Promise<void>;
}
