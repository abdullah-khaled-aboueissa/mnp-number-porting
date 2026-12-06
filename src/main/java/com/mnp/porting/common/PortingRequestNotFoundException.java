package com.mnp.porting.common;

/** No porting request has this id. */
public class PortingRequestNotFoundException extends PortingRuleException {

    public PortingRequestNotFoundException(Long id) {
        super("Porting request " + id + " does not exist");
    }
}
