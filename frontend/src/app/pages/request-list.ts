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
