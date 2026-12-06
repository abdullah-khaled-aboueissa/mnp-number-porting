package com.mnp.porting.common;

import java.util.List;

/**
 * The one error body every endpoint returns.
 *
 * @param status      HTTP status code, repeated in the body for convenience
 * @param code        stable machine-readable name, for example DUPLICATE_PENDING_REQUEST
 * @param message     short human-readable text
 * @param fieldErrors per-field problems for validation errors, otherwise an empty list
 */
public record ApiError(int status, String code, String message, List<FieldIssue> fieldErrors) {

    public record FieldIssue(String field, String message) {
    }

    public static ApiError of(int status, String code, String message) {
        return new ApiError(status, code, message, List.of());
    }
}
