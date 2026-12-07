# Phase 8 generator for the MNP porting project: the Angular operator console.
# Creates frontend\ (Angular 22) with three screens of work: create a request, list the requests the
# signed-in operator may see, accept or reject as the donor operator.
# Run once from inside the project folder (the one with pom.xml):
#   powershell -ExecutionPolicy Bypass -File .\setup-phase8.ps1
# Safe to run twice: an existing frontend\ folder is kept, every app file is overwritten, and
# npm install / ng test / ng build simply run again. To start from a clean scaffold, delete frontend\.
# No backend file is touched and there is no schema change.

$ErrorActionPreference = 'Stop'
$root = (Get-Location).Path

if (-not (Test-Path (Join-Path $root 'pom.xml'))) {
    throw "Run this from the project folder, the one with pom.xml."
}
if (-not (Test-Path (Join-Path $root 'src/main/java/com/mnp/porting/portingrequest/web/PortingRequestController.java'))) {
    throw "Phase 4 files not found. Run setup-phase4b.ps1 first, from inside the project folder."
}

# ================================================================ NODE CHECK

# Angular 22 needs Node ^22.22.3, ^24.15.0 or >= 26.0.0. Any later release of those lines is fine,
# so this only stops when Node is genuinely too old. A warning alone would let npm install a CLI
# that cannot run, so a too-old Node is a hard stop with the fix in the message.
if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
    throw "Node.js was not found on PATH. Install Node 26 LTS (winget install OpenJS.NodeJS.LTS), open a new PowerShell window, then run this again."
}
if (-not (Get-Command npm -ErrorAction SilentlyContinue)) {
    throw "npm was not found on PATH. It ships with Node; reinstall Node 26 LTS and open a new PowerShell window."
}

$nodeVersion = (& node -v).Trim().TrimStart('v')
$nodeParts = $nodeVersion.Split('.')
$nodeMajor = [int]$nodeParts[0]
$nodeMinor = [int]$nodeParts[1]
$nodePatch = [int]$nodeParts[2]

$nodeOk =
    ($nodeMajor -ge 26) -or
    ($nodeMajor -eq 24 -and $nodeMinor -ge 15) -or
    ($nodeMajor -eq 22 -and ($nodeMinor -gt 22 -or ($nodeMinor -eq 22 -and $nodePatch -ge 3)))

if (-not $nodeOk) {
    throw "Node $nodeVersion is too old for Angular 22, which needs 22.22.3+, 24.15.0+ or 26+. Install Node 26 LTS (winget install OpenJS.NodeJS.LTS), open a new PowerShell window, then run this again."
}
Write-Host "Node $nodeVersion is fine for Angular 22."
Write-Host "npm  $((& npm -v).Trim())"

# ================================================================ SCAFFOLD

$frontend = Join-Path $root 'frontend'

if (Test-Path (Join-Path $frontend 'package.json')) {
    Write-Host 'frontend\ already exists, keeping it. (Delete the folder to start from a clean scaffold.)'
} else {
    Write-Host 'Creating the Angular 22 workspace. The CLI is downloaded once, so this takes a minute...'
    Push-Location $root
    try {
        & npx --yes -p "@angular/cli@22.3.0" ng new frontend --routing --style=css --ssr=false --skip-git --skip-install --defaults --package-manager=npm
        if ($LASTEXITCODE -ne 0) {
            throw 'ng new failed. Scroll up for the first error line.'
        }
    } finally {
        Pop-Location
    }
}

if (-not (Test-Path (Join-Path $frontend 'package.json'))) {
    throw 'frontend\package.json is missing after ng new. Delete the frontend folder and run this again.'
}

function Write-ProjectFile {
    param([string]$RelativePath, [string]$Content)
    $full = Join-Path $root $RelativePath
    $dir = Split-Path $full -Parent
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $text = ($Content -replace "`r`n", "`n").TrimEnd("`n") + "`n"
    [System.IO.File]::WriteAllText($full, $text, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host "written: $RelativePath"
}

# ================================================================ APP FILES

Write-ProjectFile 'frontend/src/app/api/models.ts' @'
/** One porting request, exactly as the API returns it. Operators appear as their header codes. */
export interface PortingRequest {
  id: number;
  phoneNumber: string;
  recipient: string;
  donor: string;
  status: 'PENDING' | 'ACCEPTED' | 'REJECTED' | 'CANCELED';
  createdAt: string;
  decidedAt: string | null;
}

/** The body of POST /api/v1/porting-requests. The recipient is the organization header, not a field. */
export interface CreatePortingRequest {
  phoneNumber: string;
}

/** The body the API returns for every error. */
export interface ApiError {
  status: number;
  code: string;
  message: string;
  fieldErrors: { field: string; message: string }[];
}
'@

Write-ProjectFile 'frontend/src/app/api/errors.ts' @'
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
'@

Write-ProjectFile 'frontend/src/app/api/errors.spec.ts' @'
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
'@

Write-ProjectFile 'frontend/src/app/api/organization.ts' @'
import { Injectable, computed, signal } from '@angular/core';

export interface OperatorChoice {
  code: string;
  name: string;
}

/** The three operators from the brief. The API speaks codes; the screen shows names. */
export const OPERATORS: readonly OperatorChoice[] = [
  { code: 'vodafone', name: 'Vodafone' },
  { code: 'orange', name: 'Orange' },
  { code: 'etisalat', name: 'Etisalat' },
];

const STORAGE_KEY = 'mnp.operator';

export function nameOf(code: string): string {
  return OPERATORS.find((operator) => operator.code === code)?.name ?? code;
}

function storedOperator(): string {
  try {
    const saved = localStorage.getItem(STORAGE_KEY);
    if (saved && OPERATORS.some((operator) => operator.code === saved)) {
      return saved;
    }
  } catch {
    // Storage can be blocked by the browser; the first operator is a fine default.
  }
  return OPERATORS[0].code;
}

/** Who is using the console. Every API call carries this operator in the organization header. */
@Injectable({ providedIn: 'root' })
export class OrganizationStore {
  private readonly selected = signal(storedOperator());

  readonly code = this.selected.asReadonly();
  readonly name = computed(() => nameOf(this.selected()));

  choose(code: string): void {
    this.selected.set(code);
    try {
      localStorage.setItem(STORAGE_KEY, code);
    } catch {
      // Nothing to do: the choice just does not survive a reload.
    }
  }
}
'@

Write-ProjectFile 'frontend/src/app/api/organization.interceptor.ts' @'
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
'@

Write-ProjectFile 'frontend/src/app/api/porting-api.ts' @'
import { HttpClient } from '@angular/common/http';
import { Injectable, inject } from '@angular/core';
import { Observable } from 'rxjs';
import { CreatePortingRequest, PortingRequest } from './models';

const BASE = '/api/v1/porting-requests';

/** The four calls the console makes. */
@Injectable({ providedIn: 'root' })
export class PortingApi {
  private readonly http = inject(HttpClient);

  list(): Observable<PortingRequest[]> {
    return this.http.get<PortingRequest[]>(BASE);
  }

  create(phoneNumber: string): Observable<PortingRequest> {
    const body: CreatePortingRequest = { phoneNumber };
    return this.http.post<PortingRequest>(BASE, body);
  }

  accept(id: number): Observable<PortingRequest> {
    return this.http.post<PortingRequest>(BASE + '/' + id + '/accept', {});
  }

  reject(id: number): Observable<PortingRequest> {
    return this.http.post<PortingRequest>(BASE + '/' + id + '/reject', {});
  }
}
'@

Write-ProjectFile 'frontend/src/app/app.routes.ts' @'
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
'@

Write-ProjectFile 'frontend/src/app/app.config.ts' @'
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
'@

Write-ProjectFile 'frontend/src/app/app.ts' @'
import { Component, inject } from '@angular/core';
import { RouterLink, RouterLinkActive, RouterOutlet } from '@angular/router';

import { OPERATORS, OrganizationStore } from './api/organization';

@Component({
  selector: 'app-root',
  imports: [RouterOutlet, RouterLink, RouterLinkActive],
  templateUrl: './app.html',
  styleUrl: './app.css',
})
export class App {
  protected readonly operators = OPERATORS;
  protected readonly organization = inject(OrganizationStore);

  protected onOperatorChange(event: Event): void {
    this.organization.choose((event.target as HTMLSelectElement).value);
  }
}
'@

Write-ProjectFile 'frontend/src/app/app.html' @'
<header class="bar">
  <span class="brand">MNP Operator Console</span>

  <nav>
    <a routerLink="/requests" routerLinkActive="active">Requests</a>
    <a routerLink="/requests/new" routerLinkActive="active">New request</a>
  </nav>

  <label class="picker">
    Signed in as
    <select (change)="onOperatorChange($event)">
      @for (operator of operators; track operator.code) {
        <option [value]="operator.code" [selected]="operator.code === organization.code()">
          {{ operator.name }}
        </option>
      }
    </select>
  </label>
</header>

<main>
  <router-outlet />
</main>
'@

Write-ProjectFile 'frontend/src/app/app.css' @'
:host {
  display: block;
  min-height: 100vh;
}

.bar {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 1.5rem;
  padding: 0.75rem 1.5rem;
  background: #14304a;
  color: #fff;
}

.brand {
  font-weight: 600;
  letter-spacing: 0.02em;
}

nav {
  display: flex;
  gap: 1rem;
}

nav a {
  color: #cfe0ef;
  text-decoration: none;
  padding-bottom: 2px;
  border-bottom: 2px solid transparent;
}

nav a.active,
nav a:hover {
  color: #fff;
  border-bottom-color: #6fb3e0;
}

.picker {
  margin-left: auto;
  display: flex;
  align-items: center;
  gap: 0.5rem;
  font-size: 0.9rem;
}

.picker select {
  padding: 0.25rem 0.5rem;
  border-radius: 4px;
  border: 1px solid #2f5573;
  background: #fff;
  color: #14304a;
}

main {
  padding: 1.5rem;
  max-width: 1100px;
  margin: 0 auto;
}
'@

Write-ProjectFile 'frontend/src/app/pages/request-list.ts' @'
import { Component, computed, effect, inject, signal } from '@angular/core';

import { describeError } from '../api/errors';
import { PortingRequest } from '../api/models';
import { OrganizationStore, nameOf } from '../api/organization';
import { PortingApi } from '../api/porting-api';

@Component({
  selector: 'app-request-list',
  templateUrl: './request-list.html',
  styleUrl: './request-list.css',
})
export class RequestList {
  private readonly api = inject(PortingApi);
  private readonly organization = inject(OrganizationStore);

  protected readonly requests = signal<PortingRequest[]>([]);
  protected readonly loading = signal(false);
  protected readonly error = signal('');
  protected readonly notice = signal('');
  protected readonly busyId = signal<number | null>(null);

  protected readonly me = this.organization.code;
  protected readonly operatorName = computed(() => this.organization.name());
  protected readonly nameOf = nameOf;

  constructor() {
    // Runs once at start and again every time the operator picker changes.
    effect(() => {
      this.me();
      this.load();
    });
  }

  protected load(): void {
    this.loading.set(true);
    this.error.set('');
    this.api.list().subscribe({
      next: (rows) => {
        this.requests.set(rows);
        this.loading.set(false);
      },
      error: (failure) => {
        this.error.set(describeError(failure));
        this.loading.set(false);
      },
    });
  }

  /** Only the donor operator decides, and only while the request is still pending. */
  protected canDecide(row: PortingRequest): boolean {
    return row.status === 'PENDING' && row.donor === this.me();
  }

  protected decide(row: PortingRequest, action: 'accept' | 'reject'): void {
    const verb = action === 'accept' ? 'Accept' : 'Reject';
    if (!confirm(verb + ' the request for ' + row.phoneNumber + '?')) {
      return;
    }
    this.busyId.set(row.id);
    this.error.set('');
    this.notice.set('');
    const call = action === 'accept' ? this.api.accept(row.id) : this.api.reject(row.id);
    call.subscribe({
      next: (updated) => {
        this.busyId.set(null);
        this.notice.set(
          'Request ' + updated.id + ' for ' + updated.phoneNumber + ' is now ' + updated.status + '.',
        );
        this.load();
      },
      error: (failure) => {
        this.busyId.set(null);
        this.error.set(describeError(failure));
      },
    });
  }

  /** The API sends local date-times like 2026-12-07T10:00:00; show them as they are, without a zone guess. */
  protected format(value: string | null): string {
    return value ? value.replace('T', ' ').slice(0, 19) : '-';
  }
}
'@

Write-ProjectFile 'frontend/src/app/pages/request-list.html' @'
<section class="panel">
  <div class="panel-head">
    <h1>Requests visible to {{ operatorName() }}</h1>
    <button type="button" (click)="load()" [disabled]="loading()">
      {{ loading() ? 'Refreshing...' : 'Refresh' }}
    </button>
  </div>

  @if (error()) {
    <p class="error">{{ error() }}</p>
  }

  @if (notice()) {
    <p class="notice">{{ notice() }}</p>
  }

  @if (!loading() && !error() && requests().length === 0) {
    <p class="muted">No requests yet. Create one from "New request".</p>
  }

  @if (requests().length > 0) {
    <table>
      <thead>
        <tr>
          <th>ID</th>
          <th>Number</th>
          <th>From</th>
          <th>To</th>
          <th>Status</th>
          <th>Created</th>
          <th>Decided</th>
          <th>Action</th>
        </tr>
      </thead>
      <tbody>
        @for (row of requests(); track row.id) {
          <tr>
            <td>{{ row.id }}</td>
            <td class="mono">{{ row.phoneNumber }}</td>
            <td>{{ nameOf(row.donor) }}</td>
            <td>{{ nameOf(row.recipient) }}</td>
            <td><span [class]="'status ' + row.status.toLowerCase()">{{ row.status }}</span></td>
            <td class="mono">{{ format(row.createdAt) }}</td>
            <td class="mono">{{ format(row.decidedAt) }}</td>
            <td>
              @if (canDecide(row)) {
                <button type="button" class="accept" (click)="decide(row, 'accept')" [disabled]="busyId() === row.id">
                  Accept
                </button>
                <button type="button" class="reject" (click)="decide(row, 'reject')" [disabled]="busyId() === row.id">
                  Reject
                </button>
              } @else if (row.status === 'PENDING') {
                <span class="muted">Waiting for {{ nameOf(row.donor) }}</span>
              } @else {
                <span class="muted">-</span>
              }
            </td>
          </tr>
        }
      </tbody>
    </table>
  }
</section>
'@

Write-ProjectFile 'frontend/src/app/pages/request-list.css' @'
.panel-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 1rem;
  margin-bottom: 1rem;
}

h1 {
  font-size: 1.15rem;
  margin: 0;
}

table {
  width: 100%;
  border-collapse: collapse;
  font-size: 0.92rem;
}

th,
td {
  text-align: left;
  padding: 0.5rem 0.6rem;
  border-bottom: 1px solid #e2e8ee;
  vertical-align: middle;
}

th {
  background: #f4f7fa;
  font-weight: 600;
  color: #40566b;
}

tr:hover td {
  background: #fafcfe;
}

.mono {
  font-family: ui-monospace, "Cascadia Mono", Consolas, monospace;
}

.status {
  display: inline-block;
  padding: 0.1rem 0.5rem;
  border-radius: 999px;
  font-size: 0.78rem;
  font-weight: 600;
  background: #e6ecf2;
  color: #40566b;
}

.status.pending {
  background: #fff4d6;
  color: #8a6100;
}

.status.accepted {
  background: #dcf3e3;
  color: #1c6b36;
}

.status.rejected,
.status.canceled {
  background: #fbe1e1;
  color: #8c2626;
}

button {
  padding: 0.3rem 0.7rem;
  margin-right: 0.35rem;
  border-radius: 4px;
  border: 1px solid #b9c9d6;
  background: #fff;
  cursor: pointer;
  font-size: 0.85rem;
}

button:disabled {
  opacity: 0.55;
  cursor: default;
}

button.accept {
  border-color: #2f8f52;
  color: #1c6b36;
}

button.reject {
  border-color: #b34444;
  color: #8c2626;
}
'@

Write-ProjectFile 'frontend/src/app/pages/create-request.ts' @'
import { Component, inject, signal } from '@angular/core';
import { FormsModule } from '@angular/forms';
import { RouterLink } from '@angular/router';

import { describeError } from '../api/errors';
import { PortingRequest } from '../api/models';
import { OrganizationStore, nameOf } from '../api/organization';
import { PortingApi } from '../api/porting-api';

@Component({
  selector: 'app-create-request',
  imports: [FormsModule, RouterLink],
  templateUrl: './create-request.html',
  styleUrl: './create-request.css',
})
export class CreateRequest {
  private readonly api = inject(PortingApi);
  protected readonly organization = inject(OrganizationStore);

  protected phoneNumber = '';
  protected readonly saving = signal(false);
  protected readonly error = signal('');
  protected readonly created = signal<PortingRequest | null>(null);
  protected readonly nameOf = nameOf;

  protected submit(): void {
    const phoneNumber = this.phoneNumber.trim();
    this.error.set('');
    this.created.set(null);

    if (!/^[0-9]{11}$/.test(phoneNumber)) {
      this.error.set('The number must be exactly 11 digits, for example 01000000001.');
      return;
    }

    this.saving.set(true);
    this.api.create(phoneNumber).subscribe({
      next: (row) => {
        this.saving.set(false);
        this.created.set(row);
        this.phoneNumber = '';
      },
      error: (failure) => {
        this.saving.set(false);
        this.error.set(describeError(failure));
      },
    });
  }
}
'@

Write-ProjectFile 'frontend/src/app/pages/create-request.html' @'
<section class="panel">
  <h1>New porting request</h1>

  <p class="muted">
    Created as <strong>{{ organization.name() }}</strong>. That operator becomes the recipient (it receives the
    number); the donor is worked out from the number's range.
  </p>

  <form (ngSubmit)="submit()">
    <label>
      Phone number
      <input
        name="phoneNumber"
        [(ngModel)]="phoneNumber"
        maxlength="11"
        inputmode="numeric"
        autocomplete="off"
        placeholder="01000000001"
      />
    </label>
    <button type="submit" [disabled]="saving()">{{ saving() ? 'Sending...' : 'Create request' }}</button>
  </form>

  <p class="muted small">Ranges: 010... Vodafone, 011... Etisalat, 012... Orange.</p>

  @if (error()) {
    <p class="error">{{ error() }}</p>
  }

  @if (created(); as row) {
    <div class="notice">
      <p>
        Request {{ row.id }} created for {{ row.phoneNumber }}: {{ nameOf(row.donor) }} to
        {{ nameOf(row.recipient) }}, {{ row.status }}.
      </p>
      <a routerLink="/requests">Back to the list</a>
    </div>
  }
</section>
'@

Write-ProjectFile 'frontend/src/app/pages/create-request.css' @'
h1 {
  font-size: 1.15rem;
  margin: 0 0 0.75rem;
}

form {
  display: flex;
  align-items: flex-end;
  gap: 0.75rem;
  margin: 1rem 0 0.5rem;
}

label {
  display: flex;
  flex-direction: column;
  gap: 0.35rem;
  font-size: 0.9rem;
  color: #40566b;
}

input {
  width: 14rem;
  padding: 0.45rem 0.6rem;
  border: 1px solid #b9c9d6;
  border-radius: 4px;
  font-family: ui-monospace, "Cascadia Mono", Consolas, monospace;
  font-size: 1rem;
}

button {
  padding: 0.5rem 1rem;
  border-radius: 4px;
  border: 1px solid #14304a;
  background: #14304a;
  color: #fff;
  cursor: pointer;
}

button:disabled {
  opacity: 0.6;
  cursor: default;
}

.small {
  font-size: 0.82rem;
}

.notice a {
  color: #14304a;
}
'@

Write-ProjectFile 'frontend/src/styles.css' @'
:root {
  --ink: #1d2b38;
  --muted: #66798c;
}

* {
  box-sizing: border-box;
}

html,
body {
  margin: 0;
  padding: 0;
}

body {
  font-family: system-ui, -apple-system, "Segoe UI", Roboto, Arial, sans-serif;
  color: var(--ink);
  background: #f7f9fb;
}

.panel {
  background: #fff;
  border: 1px solid #e2e8ee;
  border-radius: 8px;
  padding: 1.25rem 1.35rem;
  box-shadow: 0 1px 2px rgb(20 48 74 / 6%);
}

.muted {
  color: var(--muted);
}

.error {
  margin: 0.75rem 0 0;
  padding: 0.6rem 0.75rem;
  border-left: 3px solid #b34444;
  background: #fdf1f1;
  color: #8c2626;
  font-size: 0.9rem;
}

.notice {
  margin: 0.75rem 0 0;
  padding: 0.6rem 0.75rem;
  border-left: 3px solid #2f8f52;
  background: #eff8f2;
  color: #1c6b36;
  font-size: 0.9rem;
}

.notice p {
  margin: 0 0 0.35rem;
}
'@

Write-ProjectFile 'frontend/src/index.html' @'
<!doctype html>
<html lang="en">
  <head>
    <meta charset="utf-8" />
    <title>MNP Operator Console</title>
    <base href="/" />
    <meta name="viewport" content="width=device-width, initial-scale=1" />
    <link rel="icon" type="image/x-icon" href="favicon.ico" />
  </head>
  <body>
    <app-root></app-root>
  </body>
</html>
'@

Write-ProjectFile 'frontend/proxy.conf.json' @'
{
  "/api": {
    "target": "http://localhost:8080",
    "secure": false,
    "changeOrigin": true
  }
}
'@

Write-ProjectFile 'frontend/README.md' @'
# MNP Operator Console (Angular)

The GUI for the porting API. Angular 22, standalone components, no UI library. In production Spring
Boot serves the built files as static content; in development it runs on its own dev server.

## Run it in development

1. Start the backend from the project root: `docker compose up -d` (or `.\mvnw.cmd spring-boot:run`).
2. In `frontend`: `npm install`, then `npm start`.
3. Open http://localhost:4200.

`npm start` runs `ng serve --proxy-config proxy.conf.json`, so every `/api` call goes to
http://localhost:8080 and no CORS setup is needed.

## Build it

`npm run build` writes the app to `dist/frontend/browser/`. `npm test -- --watch=false` runs the
unit tests.

## What is where

- `src/app/api/` - the API client (models and the four calls), the operator store, the error text
  helper and the interceptor that adds the `organization` header to every `/api` call.
- `src/app/pages/request-list` - the table. Accept and Reject appear only to the donor operator and
  only on PENDING rows; everyone else sees who is being waited on.
- `src/app/pages/create-request` - the create form. The signed-in operator is the recipient; the
  donor comes from the number's range.
- The operator picker in the header is the only place the operator is chosen. It is kept in
  localStorage, and the list reloads when it changes.
- Routing uses the hash (`#/requests`), so the static files need no server-side rewrite.
'@

# The scaffold's own app.spec.ts tests the default welcome page, which no longer exists.
$generatedSpec = Join-Path $root 'frontend/src/app/app.spec.ts'
if (Test-Path $generatedSpec) {
    Remove-Item $generatedSpec
    Write-Host 'removed: frontend/src/app/app.spec.ts (it tested the generated welcome page)'
}

# ================================================================ PACKAGE.JSON

# npm start must go through the proxy, otherwise the browser blocks the calls to :8080 as cross-origin.
$packageJson = Join-Path $root 'frontend/package.json'
$packageText = Get-Content $packageJson -Raw
if ($packageText -notmatch 'proxy\.conf\.json') {
    $packageText = $packageText.Replace('"start": "ng serve"', '"start": "ng serve --proxy-config proxy.conf.json"')
    [System.IO.File]::WriteAllText($packageJson, $packageText, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host 'written: frontend/package.json (the start script now uses the proxy)'
}

# ================================================================ INSTALL, TEST, BUILD

Push-Location $frontend
try {
    Write-Host ''
    Write-Host 'Installing npm packages (a few hundred, about a minute)...'
    & npm install --no-audit --no-fund
    if ($LASTEXITCODE -ne 0) {
        throw 'npm install failed. Scroll up for the first error line.'
    }

    Write-Host ''
    Write-Host 'Running the front-end unit tests...'
    & npm test -- --watch=false
    if ($LASTEXITCODE -ne 0) {
        throw 'ng test failed. Scroll up for the failing test.'
    }

    Write-Host ''
    Write-Host 'Building the production bundle...'
    & npm run build
    if ($LASTEXITCODE -ne 0) {
        throw 'ng build failed. Scroll up for the first error line.'
    }
} finally {
    Pop-Location
}

$built = Join-Path $frontend 'dist/frontend/browser/index.html'
if (-not (Test-Path $built)) {
    throw 'The build finished but frontend\dist\frontend\browser\index.html is missing. Do not continue; report this.'
}
Write-Host ''
Write-Host "Built: frontend\dist\frontend\browser\index.html"

Write-Host ''
Write-Host 'Done. Next:'
Write-Host '  1. Backend, from the project root:'
Write-Host '       docker compose up -d'
Write-Host '  2. Dev server, in frontend\:'
Write-Host '       npm start'
Write-Host '  3. Open http://localhost:4200'
Write-Host '     Switch the operator in the top right, create a request, then accept or reject it as the donor.'
