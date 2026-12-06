package com.mnp.porting.common;

/** The number already has a PENDING porting request. */
public class DuplicatePendingRequestException extends PortingRuleException {

    public DuplicatePendingRequestException(String phoneNumber) {
        super("Number " + phoneNumber + " already has a pending porting request");
    }
}
