import { randomUUID } from 'node:crypto';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import cors from 'cors';
import express, { type Express } from 'express';
import helmet from 'helmet';
import { pinoHttp } from 'pino-http';
import swaggerUi from 'swagger-ui-express';
import { env } from './config/env';
import { logger } from './config/logger';
import { errorHandler, notFoundHandler } from './middleware/error-handler';
import { rateLimit } from './middleware/rate-limit';
import { allRoutes } from './routes';
import { buildRouter } from './routes/define';
import { buildOpenApi, type Examples } from './routes/openapi';

function loadExamples(): Examples {
  const file = join(process.cwd(), 'docs', 'response-examples.json');
  return existsSync(file) ? (JSON.parse(readFileSync(file, 'utf8')) as Examples) : {};
}

export function createApp(): Express {
  const app = express();
  app.disable('x-powered-by');
  // Exact hop count: trusting every proxy would let clients spoof their IP and dodge rate limits.
  app.set('trust proxy', env.TRUST_PROXY_HOPS);
  app.use(pinoHttp({
    logger,
    genReqId: (_req, res) => {
      const id = randomUUID();
      res.setHeader('X-Request-Id', id);
      return id;
    },
    // Paths only: query strings can hold search text and account numbers.
    serializers: { req: (req: { id: string; method: string; url: string }) => ({ id: req.id, method: req.method, path: req.url.split('?')[0] }) },
    autoLogging: { ignore: (req) => req.url?.startsWith('/api/v1/health') ?? false },
  }));

  const openApi = buildOpenApi(allRoutes, loadExamples());
  // Swagger UI needs inline styles, so it gets its own policy. Everything else stays strict.
  app.use('/docs', helmet({ contentSecurityPolicy: { directives: { 'script-src': ["'self'"], 'upgrade-insecure-requests': null } } }), swaggerUi.serve, swaggerUi.setup(openApi));
  app.use(helmet({ contentSecurityPolicy: { directives: { 'default-src': ["'none'"], 'frame-ancestors': ["'none'"] } } }));
  app.use(cors({ origin: env.CORS_ORIGINS, allowedHeaders: ['Authorization', 'Content-Type', 'Idempotency-Key', 'X-Step-Up-Token'] }));
  app.use(express.json({ limit: '32kb' }));
  app.get('/openapi.json', (_req, res) => void res.json(openApi));

  // Lets iOS open https links to this host in the app. Needs a real team ID to take effect.
  app.get('/.well-known/apple-app-site-association', (_req, res) => {
    const appID = `${env.APNS_TEAM_ID ?? 'TEAMID'}.${env.APNS_BUNDLE_ID ?? 'com.novabank.demo'}`;
    res.json({ applinks: { details: [{ appIDs: [appID], components: [{ '/': '/app/*' }] }] } });
  });

  app.use('/api/v1', rateLimit('global'), buildRouter(allRoutes));
  app.use(notFoundHandler);
  app.use(errorHandler);
  return app;
}
