import type { Server as HttpServer } from 'node:http';
import { Server, type Socket } from 'socket.io';
import { env } from '../config/env';
import { authenticateToken } from '../middleware/authenticate';
import type { AuthContext } from '../types/context';

export type RealtimeEvent = 'transaction.updated' | 'notification.created' | 'session.revoked';

let io: Server | undefined;

export function startRealtime(server: HttpServer): Server {
  io = new Server(server, { cors: { origin: env.CORS_ORIGINS }, maxHttpBufferSize: 10_000 });
  io.use((socket, next) => {
    const { token } = socket.handshake.auth as { token?: unknown };
    authenticateToken(typeof token === 'string' ? token : undefined)
      .then((auth) => {
        (socket.data as { auth: AuthContext }).auth = auth;
        next();
      })
      .catch(() => next(new Error('UNAUTHORIZED')));
  });
  io.on('connection', (socket: Socket) => {
    const { auth } = socket.data as { auth: AuthContext };
    void socket.join([`user:${auth.userId}`, `session:${auth.sessionId}`]);
  });
  return io;
}

/** Payloads carry IDs, not amounts: the app refetches over the authorised REST API. */
export const emitToUser = (userId: string, event: RealtimeEvent, payload: { id: string }) =>
  io?.to(`user:${userId}`).emit(event, payload);

export function disconnectSession(sessionId: string): void {
  io?.to(`session:${sessionId}`).emit('session.revoked', { id: sessionId });
  io?.in(`session:${sessionId}`).disconnectSockets(true);
}
