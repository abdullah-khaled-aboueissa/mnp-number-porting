import { HttpErrorResponse } from '@angular/common/http';
import { describeError } from './errors';

describe('describeError', () => {
  it('shows the API message and code', () => {
    const failure = new HttpErrorResponse({
      status: 409,
      error: {
        status: 409,
        code: 'DUPLICATE_PENDING_REQUEST',
        message: 'A request is already pending',
        fieldErrors: [],
      },
    });
    expect(describeError(failure)).toBe('A request is already pending [DUPLICATE_PENDING_REQUEST]');
  });

  it('adds the field errors when the body has them', () => {
    const failure = new HttpErrorResponse({
      status: 400,
      error: {
        status: 400,
        code: 'VALIDATION_FAILED',
        message: 'Request validation failed',
        fieldErrors: [{ field: 'phoneNumber', message: 'must be exactly 11 digits' }],
      },
    });
    expect(describeError(failure)).toContain('phoneNumber: must be exactly 11 digits');
  });

  it('explains a backend that is not running', () => {
    expect(describeError(new HttpErrorResponse({ status: 0 }))).toContain('Cannot reach the backend');
  });
});
