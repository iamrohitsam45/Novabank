import type { Request } from 'express';

export interface RequestMeta {
  ip: string;
  requestId: string;
}

export interface AuthContext {
  userId: string;
  sessionId: string;
}

export interface MoneyContext extends AuthContext {
  meta: RequestMeta;
  idempotencyKey: string;
  stepUpToken: string;
}

/** What a controller receives: validated input and an authenticated identity. */
export interface Ctx<T extends { params?: unknown; query?: unknown; body?: unknown } = object> {
  req: Request;
  auth: AuthContext;
  meta: RequestMeta;
  /** Present on routes declared `money: true`. */
  money: MoneyContext;
  params: T extends { params: infer P } ? P : Record<string, never>;
  query: T extends { query: infer Q } ? Q : Record<string, never>;
  body: T extends { body: infer B } ? B : Record<string, never>;
}

/** Returned by controllers that send something other than JSON. */
export class FileResponse {
  constructor(readonly contentType: string, readonly filename: string, readonly data: Buffer) {}
}

/** Returned by controllers that pick a status at runtime (idempotent replays). */
export class StatusResponse {
  constructor(readonly status: number, readonly body: unknown, readonly replayed = false) {}
}
