package com.mnp.porting.common;

/**
 * Base class for "the request breaks a business rule" errors.
 * The REST phase will turn each subclass into an HTTP status.
 */
public abstract class PortingRuleException extends RuntimeException {

    protected PortingRuleException(String message) {
        super(message);
    }
}
