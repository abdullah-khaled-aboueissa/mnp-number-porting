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
