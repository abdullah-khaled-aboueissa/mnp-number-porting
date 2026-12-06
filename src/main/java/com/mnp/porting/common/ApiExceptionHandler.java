package com.mnp.porting.common;

import java.util.List;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.HttpStatus;
import org.springframework.http.HttpStatusCode;
import org.springframework.http.ResponseEntity;
import org.springframework.http.converter.HttpMessageNotReadableException;
import org.springframework.web.ErrorResponse;
import org.springframework.web.bind.MethodArgumentNotValidException;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;
import org.springframework.web.method.annotation.MethodArgumentTypeMismatchException;

/** Turns every exception into the same JSON error body. */
@RestControllerAdvice
public class ApiExceptionHandler {

    private static final Logger log = LoggerFactory.getLogger(ApiExceptionHandler.class);

    @ExceptionHandler(PortingRuleException.class)
    public ResponseEntity<ApiError> handleRule(PortingRuleException ex) {
        HttpStatus status;
        String code;
        if (ex instanceof InvalidPhoneNumberException) {
            status = HttpStatus.BAD_REQUEST;
            code = "INVALID_PHONE_NUMBER";
        } else if (ex instanceof NumberNotInAnyRangeException) {
            status = HttpStatus.BAD_REQUEST;
            code = "NUMBER_NOT_IN_ANY_RANGE";
        } else if (ex instanceof UnknownOperatorException) {
            status = HttpStatus.UNAUTHORIZED;
            code = "UNKNOWN_OPERATOR";
        } else if (ex instanceof OperatorNotAllowedException) {
            status = HttpStatus.FORBIDDEN;
            code = "OPERATOR_NOT_ALLOWED";
        } else if (ex instanceof PortingRequestNotFoundException) {
            status = HttpStatus.NOT_FOUND;
            code = "PORTING_REQUEST_NOT_FOUND";
        } else if (ex instanceof RecipientAlreadyHoldsNumberException) {
            status = HttpStatus.UNPROCESSABLE_ENTITY;
            code = "RECIPIENT_ALREADY_HOLDS_NUMBER";
        } else if (ex instanceof DuplicatePendingRequestException) {
            status = HttpStatus.CONFLICT;
            code = "DUPLICATE_PENDING_REQUEST";
        } else if (ex instanceof RequestNotPendingException) {
            status = HttpStatus.CONFLICT;
            code = "REQUEST_NOT_PENDING";
        } else {
            status = HttpStatus.BAD_REQUEST;
            code = "BUSINESS_RULE_VIOLATION";
        }
        return ResponseEntity.status(status).body(ApiError.of(status.value(), code, ex.getMessage()));
    }

    /** The body was valid JSON but a field broke a Bean Validation rule. */
    @ExceptionHandler(MethodArgumentNotValidException.class)
    public ResponseEntity<ApiError> handleValidation(MethodArgumentNotValidException ex) {
        List<ApiError.FieldIssue> issues = ex.getBindingResult().getFieldErrors().stream()
                .map(e -> new ApiError.FieldIssue(e.getField(), e.getDefaultMessage()))
                .toList();
        ApiError body = new ApiError(HttpStatus.BAD_REQUEST.value(), "VALIDATION_FAILED",
                "Request validation failed", issues);
        return ResponseEntity.status(HttpStatus.BAD_REQUEST).body(body);
    }

    /** The body is not JSON, or a field has the wrong shape (for example a list instead of one number). */
    @ExceptionHandler(HttpMessageNotReadableException.class)
    public ResponseEntity<ApiError> handleUnreadable(HttpMessageNotReadableException ex) {
        return ResponseEntity.status(HttpStatus.BAD_REQUEST).body(ApiError.of(
                HttpStatus.BAD_REQUEST.value(), "MALFORMED_REQUEST",
                "Request body is missing, is not valid JSON, or has a field of the wrong type"));
    }

    /** A path value has the wrong type, for example /porting-requests/abc where a number is expected. */
    @ExceptionHandler(MethodArgumentTypeMismatchException.class)
    public ResponseEntity<ApiError> handleTypeMismatch(MethodArgumentTypeMismatchException ex) {
        return ResponseEntity.status(HttpStatus.BAD_REQUEST).body(ApiError.of(
                HttpStatus.BAD_REQUEST.value(), "INVALID_PARAMETER",
                "Value of '" + ex.getName() + "' has the wrong type"));
    }

    /** Everything else: Spring's own web errors keep their status; anything unexpected becomes 500. */
    @ExceptionHandler(Exception.class)
    public ResponseEntity<ApiError> handleOther(Exception ex) {
        if (ex instanceof ErrorResponse errorResponse) {
            HttpStatusCode statusCode = errorResponse.getStatusCode();
            HttpStatus known = HttpStatus.resolve(statusCode.value());
            String code = known != null ? known.name() : "ERROR";
            String detail = errorResponse.getBody().getDetail();
            return ResponseEntity.status(statusCode)
                    .headers(errorResponse.getHeaders())
                    .body(ApiError.of(statusCode.value(), code, detail != null ? detail : code));
        }
        log.error("Unexpected error", ex);
        return ResponseEntity.status(HttpStatus.INTERNAL_SERVER_ERROR).body(ApiError.of(
                HttpStatus.INTERNAL_SERVER_ERROR.value(), "INTERNAL_ERROR", "Unexpected error"));
    }
}
