package com.mnp.porting.common;

/** Only a PENDING request can be accepted or rejected. Accepted, rejected and canceled ones are final. */
public class RequestNotPendingException extends PortingRuleException {

    public RequestNotPendingException(Long id, String currentStatus) {
        super("Porting request " + id + " is " + currentStatus + " and can no longer be accepted or rejected");
    }
}
