package com.mnp.porting.number;

import java.util.Optional;

import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import com.mnp.porting.common.InvalidPhoneNumberException;
import com.mnp.porting.common.NumberNotInAnyRangeException;
import com.mnp.porting.operator.Operator;
import com.mnp.porting.portingrequest.PortingRequest;
import com.mnp.porting.portingrequest.PortingRequestRepository;
import com.mnp.porting.portingrequest.PortingRequestService;
import com.mnp.porting.portingrequest.PortingStatus;

/** Answers "what is the status of this number and who holds it now" for operator agents. */
@Service
public class NumberStatusService {

    private final NumberRangeRepository numberRanges;
    private final PortedNumberRepository portedNumbers;
    private final PortingRequestRepository requests;
    private final PortingRequestService requestService;

    public NumberStatusService(NumberRangeRepository numberRanges,
                               PortedNumberRepository portedNumbers,
                               PortingRequestRepository requests,
                               PortingRequestService requestService) {
        this.numberRanges = numberRanges;
        this.portedNumbers = portedNumbers;
        this.requests = requests;
        this.requestService = requestService;
    }

    @Transactional
    public NumberStatus statusOf(String phoneNumber) {
        if (!PhoneNumbers.isValidFormat(phoneNumber)) {
            throw new InvalidPhoneNumberException(phoneNumber);
        }
        Operator original = numberRanges.findContaining(phoneNumber).stream()
                .findFirst()
                .map(NumberRange::getOperator)
                .orElseThrow(() -> new NumberNotInAnyRangeException(phoneNumber));

        // An expired request must not be shown as PENDING just because the sweep has not run yet.
        requestService.cancelExpiredRequests();

        Optional<PortedNumber> ported = portedNumbers.findById(phoneNumber);
        Operator current = ported.map(PortedNumber::getCurrentOperator).orElse(original);
        Optional<PortingRequest> latest = requests.findFirstByPhoneNumberOrderByCreatedAtDescIdDesc(phoneNumber);

        PortingStatus latestStatus = latest.map(PortingRequest::getStatus).orElse(null);
        Long pendingId = latest
                .filter(r -> r.getStatus() == PortingStatus.PENDING)
                .map(PortingRequest::getId)
                .orElse(null);
        return new NumberStatus(phoneNumber, original, current, ported.isPresent(), latestStatus, pendingId);
    }
}
