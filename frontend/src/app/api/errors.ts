import { HttpErrorResponse } from '@angular/common/http';
import { ApiError } from './models';

function isApiError(value: unknown): value is ApiError {
  return !!value && typeof value === 'object' && 'code' in value && 'message' in value;
}

/** Turns whatever the API or the network threw into one sentence the operator can read. */
export function describeError(error: unknown): string {
  if (error instanceof HttpErrorResponse) {
    if (error.status === 0) {
      return 'Cannot reach the backend on http://localhost:8080. Is it running?';
    }
    const body = error.error;
    if (isApiError(body)) {
      const fields = (body.fieldErrors ?? []).map((issue) => issue.field + ': ' + issue.message).join('; ');
      return fields ? body.message + ' (' + fields + ')' : body.message + ' [' + body.code + ']';
    }
    return 'The request failed with status ' + error.status + '.';
  }
  return 'Something went wrong.';
}
