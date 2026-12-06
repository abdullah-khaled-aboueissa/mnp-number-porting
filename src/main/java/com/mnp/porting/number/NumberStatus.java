package com.mnp.porting.number;

import com.mnp.porting.operator.Operator;
import com.mnp.porting.portingrequest.PortingStatus;

/**
 * Where a number stands now.
 *
 * @param originalOperator   owner of the range the number belongs to
 * @param currentOperator    who holds it now (differs from the original after a port)
 * @param ported             true if the number has a ported_number row
 * @param latestStatus       status of the newest request for the number, or null if it never had one
 * @param pendingRequestId   id of the PENDING request, or null if none
 */
public record NumberStatus(
        String phoneNumber,
        Operator originalOperator,
        Operator currentOperator,
        boolean ported,
        PortingStatus latestStatus,
        Long pendingRequestId) {
}
