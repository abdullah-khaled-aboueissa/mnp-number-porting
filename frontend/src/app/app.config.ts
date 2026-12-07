import { provideHttpClient, withInterceptors } from '@angular/common/http';
import { ApplicationConfig, provideBrowserGlobalErrorListeners } from '@angular/core';
import { provideRouter, withHashLocation } from '@angular/router';

import { organizationInterceptor } from './api/organization.interceptor';
import { routes } from './app.routes';

export const appConfig: ApplicationConfig = {
  providers: [
    provideBrowserGlobalErrorListeners(),
    // Hash routing (#/requests): the built app is served by Spring Boot as static files,
    // so no server-side rewrite is needed.
    provideRouter(routes, withHashLocation()),
    provideHttpClient(withInterceptors([organizationInterceptor])),
  ],
};
