export class AppError extends Error {
  constructor(
    readonly status: number,
    readonly code: string,
    message: string,
    readonly details?: unknown,
  ) {
    super(message);
  }
}

export const errors = {
  badRequest: (code: string, message: string, details?: unknown) => new AppError(400, code, message, details),
  unauthorized: (code = 'UNAUTHORIZED', message = 'Please sign in again.') => new AppError(401, code, message),
  forbidden: (code = 'FORBIDDEN', message = 'You cannot do this.') => new AppError(403, code, message),
  // Someone else's object is reported exactly like a missing one, so IDs cannot be probed.
  notFound: (what = 'Resource') => new AppError(404, 'NOT_FOUND', `${what} was not found.`),
  conflict: (code: string, message: string) => new AppError(409, code, message),
  business: (code: string, message: string, details?: unknown) => new AppError(422, code, message, details),
};
