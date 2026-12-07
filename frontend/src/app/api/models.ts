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
