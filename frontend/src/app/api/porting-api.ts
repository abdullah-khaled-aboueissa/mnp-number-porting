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
