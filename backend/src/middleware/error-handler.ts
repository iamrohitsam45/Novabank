import type { ErrorRequestHandler, RequestHandler } from 'express';
import { ZodError } from 'zod';
import { logger } from '../config/logger';
import { AppError } from '../utils/errors';

export const notFoundHandler: RequestHandler = (_req, _res, next) =>
  next(new AppError(404, 'ROUTE_NOT_FOUND', 'This endpoint does not exist.'));

function normalise(error: unknown): AppError {
  if (error instanceof AppError) return error;
  if (error instanceof ZodError) {
    return new AppError(400, 'VALIDATION_ERROR', 'Some fields are not valid.',
      error.issues.map((i) => ({ field: i.path.join('.'), message: i.message })));
  }
  const status = (error as { status?: number })?.status;
  if (status === 400) return new AppError(400, 'MALFORMED_JSON', 'The request body is not valid JSON.');
  if (status === 413) return new AppError(413, 'PAYLOAD_TOO_LARGE', 'The request body is too large.');
  return new AppError(500, 'INTERNAL_ERROR', 'Something went wrong on our side. Please try again.');
}

export const errorHandler: ErrorRequestHandler = (error, req, res, _next) => {
  const appError = normalise(error);
  if (appError.status >= 500) logger.error({ err: error as Error, requestId: req.id }, 'Unhandled error');
  res.status(appError.status).json({
    error: { code: appError.code, message: appError.message, details: appError.details, requestId: req.id as string },
  });
};
