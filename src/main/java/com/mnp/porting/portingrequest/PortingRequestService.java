package com.mnp.porting.portingrequest;

import java.time.Clock;
import java.time.LocalDateTime;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import com.mnp.porting.common.DuplicatePendingRequestException;
import com.mnp.porting.common.InvalidPhoneNumberException;
import com.mnp.porting.common.RecipientAlreadyHoldsNumberException;
import com.mnp.porting.common.UnknownOperatorException;
import com.mnp.porting.config.PortingProperties;
import com.mnp.porting.number.DonorResolver;
import com.mnp.porting.number.PhoneNumbers;
import com.mnp.porting.operator.Operator;
import com.mnp.porting.operator.OperatorRepository;

/** Business rules for porting requests (create and expire). Decisions and views come in later phases. */
@Service
public class PortingRequestService {

    private static final Logger log = LoggerFactory.getLogger(PortingRequestService.class);

    private final PortingRequestRepository requests;
    private final OperatorRepository operators;
    private final DonorResolver donorResolver;
    private final PortingProperties properties;
    private final Clock clock;

    public PortingRequestService(PortingRequestRepository requests,
                                 OperatorRepository operators,
                                 DonorResolver donorResolver,
                                 PortingProperties properties,
                                 Clock clock) {
        this.requests = requests;
        this.operators = operators;
        this.donorResolver = donorResolver;
        this.properties = properties;
        this.clock = clock;
    }

    /**
     * Creates a PENDING request for one number. Every rule is checked before anything is saved,
     * so an invalid request leaves no row behind.
     *
     * @param recipientCode value of the organization header (the operator that wants the number)
     * @param phoneNumber   the single number to move
     */
    @Transactional
    public PortingRequest create(String recipientCode, String phoneNumber) {
        if (!PhoneNumbers.isValidFormat(phoneNumber)) {
            throw new InvalidPhoneNumberException(phoneNumber);
        }
        Operator recipient = findOperator(recipientCode);
        Operator donor = donorResolver.resolveDonor(phoneNumber);
        if (donor.getId().equals(recipient.getId())) {
            throw new RecipientAlreadyHoldsNumberException(phoneNumber, recipient.getCode());
        }

        // A request past its timeout must not block a new one, even if the sweep has not run yet.
        cancelExpiredRequests();

        if (requests.existsByPhoneNumberAndStatus(phoneNumber, PortingStatus.PENDING)) {
            throw new DuplicatePendingRequestException(phoneNumber);
        }
        try {
            return requests.saveAndFlush(PortingRequest.pending(phoneNumber, recipient, donor, now()));
        } catch (DataIntegrityViolationException e) {
            // Two calls at the same moment: the database unique index on pending_number stopped the second.
            throw new DuplicatePendingRequestException(phoneNumber);
        }
    }

    /**
     * Cancels every PENDING request older than the configured timeout.
     * Called by the background sweep and before each create.
     *
     * @return how many requests were canceled
     */
    @Transactional
    public int cancelExpiredRequests() {
        LocalDateTime now = now();
        LocalDateTime cutoff = now.minus(properties.requestTimeout());
        int canceled = requests.cancelPendingCreatedBefore(cutoff, now);
        if (canceled > 0) {
            log.info("Canceled {} expired pending porting request(s)", canceled);
        }
        return canceled;
    }

    private Operator findOperator(String code) {
        if (code == null || code.isBlank()) {
            throw new UnknownOperatorException(code);
        }
        return operators.findByCodeIgnoreCase(code.trim())
                .orElseThrow(() -> new UnknownOperatorException(code));
    }

    private LocalDateTime now() {
        return LocalDateTime.now(clock);
    }
}
