// Test-only values. The suite truncates tables, so it insists on a database named *_test.
process.env.NODE_ENV = 'test';
process.env.DATABASE_URL = process.env.TEST_DATABASE_URL ?? 'postgresql://novabank:novabank_local@localhost:5432/novabank_test';
process.env.REDIS_URL = process.env.TEST_REDIS_URL ?? 'redis://localhost:6379/1';
process.env.JWT_ACCESS_SECRET = 'test-only-access-secret-0123456789abcdef';
process.env.OTP_HMAC_SECRET = 'test-only-otp-secret-0123456789abcdefgh';
process.env.DEMO_MODE = 'true';
process.env.REVIEW_HOLD_SECONDS = '30';
if (!new URL(process.env.DATABASE_URL).pathname.endsWith('_test')) throw new Error('Refusing to run tests against a non-test database');
