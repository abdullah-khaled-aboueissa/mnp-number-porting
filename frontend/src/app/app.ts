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
