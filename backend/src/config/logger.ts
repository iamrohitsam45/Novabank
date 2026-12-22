import pino from 'pino';
import { env } from './env';

export const logger = pino({
  level: env.NODE_ENV === 'test' ? 'silent' : 'info',
  redact: {
    paths: [
      'req.headers.authorization', 'req.headers.cookie', 'req.headers["x-step-up-token"]',
      '*.password', '*.newPassword', '*.currentPassword', '*.pin', '*.code', '*.demoCode',
      '*.accessToken', '*.refreshToken', '*.pushToken', '*.accountNumber',
    ],
    censor: '[REDACTED]',
  },
});
