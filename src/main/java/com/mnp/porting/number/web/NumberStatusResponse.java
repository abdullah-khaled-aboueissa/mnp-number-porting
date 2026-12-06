package com.mnp.porting.number.web;

import com.mnp.porting.number.NumberStatus;

/** portingStatus is NONE, PENDING, ACCEPTED, REJECTED or CANCELED (the newest request's status). */
public record NumberStatusResponse(
        String phoneNumber,
        String originalOperator,
        String currentOperator,
        boolean ported,
        String portingStatus,
        Long pendingRequestId) {

    public static NumberStatusResponse from(NumberStatus status) {
        return new NumberStatusResponse(
                status.phoneNumber(),
                status.originalOperator().getCode(),
                status.currentOperator().getCode(),
                status.ported(),
                status.latestStatus() == null ? "NONE" : status.latestStatus().name(),
                status.pendingRequestId());
    }
}
