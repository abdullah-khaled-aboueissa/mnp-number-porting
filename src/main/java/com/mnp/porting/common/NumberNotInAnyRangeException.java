package com.mnp.porting.common;

/** The number is well formed but belongs to no known operator range. */
public class NumberNotInAnyRangeException extends PortingRuleException {

    public NumberNotInAnyRangeException(String phoneNumber) {
        super("Phone number " + phoneNumber + " is not in any known operator range");
    }
}
