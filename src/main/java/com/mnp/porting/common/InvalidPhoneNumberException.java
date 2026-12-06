package com.mnp.porting.common;

/** The number is missing or is not exactly 11 digits. */
public class InvalidPhoneNumberException extends PortingRuleException {

    public InvalidPhoneNumberException(String value) {
        super("Phone number must be exactly 11 digits");
    }
}
