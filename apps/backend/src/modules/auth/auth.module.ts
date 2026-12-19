import { Module } from '@nestjs/common';
import { JwtModule } from '@nestjs/jwt';
import { PassportModule } from '@nestjs/passport';
import { AuthController } from './auth.controller';
import { AuthService } from './auth.service';
import { ConsoleOtpProvider } from './otp/console-otp.provider';
import { OTP_DELIVERY_PROVIDER } from './otp/otp-delivery.interface';
import { JwtStrategy } from './strategies/jwt.strategy';

@Module({
  imports: [PassportModule, JwtModule.register({})],
  controllers: [AuthController],
  providers: [
    AuthService,
    JwtStrategy,
    {
      provide: OTP_DELIVERY_PROVIDER,
      useClass: ConsoleOtpProvider,
    },
  ],
  exports: [AuthService],
})
export class AuthModule {}
