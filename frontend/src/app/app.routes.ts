import { Routes } from '@angular/router';

export const routes: Routes = [
  { path: '', pathMatch: 'full', redirectTo: 'requests' },
  {
    path: 'requests',
    loadComponent: () => import('./pages/request-list').then((module) => module.RequestList),
  },
  {
    path: 'requests/new',
    loadComponent: () => import('./pages/create-request').then((module) => module.CreateRequest),
  },
  { path: '**', redirectTo: 'requests' },
];
