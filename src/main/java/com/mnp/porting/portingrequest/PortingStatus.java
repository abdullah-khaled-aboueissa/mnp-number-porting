package com.mnp.porting.portingrequest;

/** Request states from the brief. PENDING moves to exactly one of the other three. */
public enum PortingStatus {
    PENDING,
    ACCEPTED,
    REJECTED,
    CANCELED
}
