package com.mnp.porting.common;

/** The recipient already holds the number, so there is nothing to port. */
public class RecipientAlreadyHoldsNumberException extends PortingRuleException {

    public RecipientAlreadyHoldsNumberException(String phoneNumber, String operatorCode) {
        super("Number " + phoneNumber + " already belongs to " + operatorCode);
    }
}
