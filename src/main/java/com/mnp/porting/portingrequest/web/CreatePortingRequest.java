package com.mnp.porting.portingrequest.web;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;

/**
 * Body of POST /api/v1/porting-requests. One request carries exactly one number.
 * The recipient is not in the body: it is the operator named in the organization header.
 */
public record CreatePortingRequest(
        @NotBlank(message = "phoneNumber is required")
        @Pattern(regexp = "^[0-9]{11}$", message = "phoneNumber must be exactly 11 digits")
        String phoneNumber) {
}
