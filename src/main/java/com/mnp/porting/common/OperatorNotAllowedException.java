package com.mnp.porting.common;

/** The caller is a known operator but may not do this action (for example, only the donor may decide). */
public class OperatorNotAllowedException extends PortingRuleException {

    public OperatorNotAllowedException(String message) {
        super(message);
    }
}
