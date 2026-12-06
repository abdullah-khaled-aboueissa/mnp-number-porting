package com.mnp.porting.portingrequest.web;

import java.time.LocalDateTime;

import com.mnp.porting.portingrequest.PortingRequest;

/** What the API returns for one porting request. Operators are shown by their header code. */
public record PortingRequestResponse(
        Long id,
        String phoneNumber,
        String recipient,
        String donor,
        String status,
        LocalDateTime createdAt,
        LocalDateTime decidedAt) {

    public static PortingRequestResponse from(PortingRequest request) {
        return new PortingRequestResponse(
                request.getId(),
                request.getPhoneNumber(),
                request.getRecipientOperator().getCode(),
                request.getDonorOperator().getCode(),
                request.getStatus().name(),
                request.getCreatedAt(),
                request.getDecidedAt());
    }
}
