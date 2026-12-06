package com.mnp.porting.common;

/** The organization value is missing or matches no operator. */
public class UnknownOperatorException extends PortingRuleException {

    public UnknownOperatorException(String code) {
        super(code == null || code.isBlank()
                ? "Missing organization header"
                : "Unknown operator: " + code);
    }
}
