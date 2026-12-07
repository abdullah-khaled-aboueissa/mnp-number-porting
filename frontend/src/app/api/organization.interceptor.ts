import { HttpInterceptorFn } from '@angular/common/http';
import { inject } from '@angular/core';
import { OrganizationStore } from './organization';

/** Adds the organization header the backend requires on every /api call. */
export const organizationInterceptor: HttpInterceptorFn = (request, next) => {
  if (!request.url.startsWith('/api/')) {
    return next(request);
  }
  const organization = inject(OrganizationStore).code();
  return next(request.clone({ setHeaders: { organization } }));
};
