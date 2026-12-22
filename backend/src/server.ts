import { createServer } from 'node:http';
import { createApp } from './app';
import { db } from './config/db';
import { env } from './config/env';
import { logger } from './config/logger';
import { redis } from './config/redis';
import { startJobs } from './jobs/scheduler';
import { startRealtime } from './websocket/realtime';

const server = createServer(createApp());
const io = startRealtime(server);
const stopJobs = startJobs();

server.listen(env.PORT, () => {
  logger.info({ port: env.PORT, demoMode: env.DEMO_MODE }, 'NovaBank API listening');
  if (env.DEMO_MODE) logger.warn('DEMO_MODE is on: OTP codes are returned in API responses');
});

async function shutdown(signal: string): Promise<void> {
  logger.info({ signal }, 'Shutting down');
  stopJobs();
  setTimeout(() => process.exit(1), 10_000).unref();
  await io.close(); // also closes the HTTP server and lets open requests finish
  await db.$disconnect();
  redis.disconnect();
  process.exit(0);
}
process.on('SIGTERM', () => void shutdown('SIGTERM'));
process.on('SIGINT', () => void shutdown('SIGINT'));
