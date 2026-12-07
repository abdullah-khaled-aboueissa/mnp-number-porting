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
