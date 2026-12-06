package com.mnp.porting.number;

import org.springframework.stereotype.Component;

import com.mnp.porting.common.NumberNotInAnyRangeException;
import com.mnp.porting.operator.Operator;

/**
 * Finds which operator holds a number right now.
 * 1. If the number was ported, the operator in ported_number holds it.
 * 2. Otherwise the operator that owns the number range holds it.
 * 3. A number in no range is unknown.
 */
@Component
public class DonorResolver {

    private final PortedNumberRepository portedNumbers;
    private final NumberRangeRepository numberRanges;

    public DonorResolver(PortedNumberRepository portedNumbers, NumberRangeRepository numberRanges) {
        this.portedNumbers = portedNumbers;
        this.numberRanges = numberRanges;
    }

    /** The operator that holds the number now. The caller must pass a correctly formatted number. */
    public Operator resolveDonor(String phoneNumber) {
        return portedNumbers.findById(phoneNumber)
                .map(PortedNumber::getCurrentOperator)
                .orElseGet(() -> numberRanges.findContaining(phoneNumber).stream()
                        .findFirst()
                        .map(NumberRange::getOperator)
                        .orElseThrow(() -> new NumberNotInAnyRangeException(phoneNumber)));
    }
}
