import type {} from 'pino-http';
import type { AuthContext } from './context';

declare global {
   
  namespace Express {
    interface Request {
      auth?: AuthContext;
    }
  }
}
