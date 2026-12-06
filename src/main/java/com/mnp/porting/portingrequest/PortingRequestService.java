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
import com.mnp.porting.common.OperatorNotAllowedException;
import com.mnp.porting.common.PortingRequestNotFoundException;
import com.mnp.porting.common.RecipientAlreadyHoldsNumberException;
import com.mnp.porting.common.UnknownOperatorException;
import com.mnp.porting.config.PortingProperties;
import com.mnp.porting.number.DonorResolver;
import com.mnp.porting.number.PhoneNumbers;
import com.mnp.porting.number.PortedNumber;
import com.mnp.porting.number.PortedNumberRepository;
import com.mnp.porting.operator.Operator;
import com.mnp.porting.operator.OperatorRepository;

/** Business rules for porting requests: create, expire, view, accept and reject. */
@Service
public class PortingRequestService {

    private static final Logger log = LoggerFactory.getLogger(PortingRequestService.class);

    private final PortingRequestRepository requests;
    private final OperatorRepository operators;
    private final PortedNumberRepository portedNumbers;
    private final DonorResolver donorResolver;
    private final PortingProperties properties;
    private final Clock clock;

    public PortingRequestService(PortingRequestRepository requests,
                                 OperatorRepository operators,
                                 PortedNumberRepository portedNumbers,
                                 DonorResolver donorResolver,
                                 PortingProperties properties,
                                 Clock clock) {
        this.requests = requests;
        this.operators = operators;
        this.portedNumbers = portedNumbers;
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
     * Returns one request if the caller may see it. The recipient and the donor see their request in any
     * status. Every other operator sees it only once it is ACCEPTED (brief, acceptance point 4).
     */
    @Transactional
    public PortingRequest getVisibleTo(Long id, Operator caller) {
        cancelExpiredRequests();
        PortingRequest request = requests.findById(id)
                .orElseThrow(() -> new PortingRequestNotFoundException(id));
        boolean isParty = isRecipient(request, caller) || isDonor(request, caller);
        if (!isParty && request.getStatus() != PortingStatus.ACCEPTED) {
            throw new OperatorNotAllowedException(
                    "Only the recipient or the donor can view a request that is not accepted");
        }
        return request;
    }

    /**
     * The donor accepts: the request becomes ACCEPTED and the number now belongs to the recipient.
     * Rejected with 404 (unknown id), 403 (caller is not the donor) or 409 (not pending, which also
     * covers a request that timed out).
     */
    @Transactional
    public PortingRequest accept(Long id, Operator caller) {
        PortingRequest request = loadForDecision(id, caller);
        request.accept(now());
        PortedNumber ported = portedNumbers.findById(request.getPhoneNumber())
                .orElseGet(() -> new PortedNumber(request.getPhoneNumber(), request.getRecipientOperator()));
        ported.setCurrentOperator(request.getRecipientOperator());
        portedNumbers.save(ported);
        return requests.save(request);
    }

    /** The donor rejects: the request becomes REJECTED and the number stays where it is. */
    @Transactional
    public PortingRequest reject(Long id, Operator caller) {
        PortingRequest request = loadForDecision(id, caller);
        request.reject(now());
        return requests.save(request);
    }

    /**
     * Cancels every PENDING request older than the configured timeout.
     * Called by the background sweep and before create, view and decide.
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

    /**
     * Expires stale requests, then loads the request with a row lock and checks the caller is the donor.
     * The lock means two decisions at the same moment run one after the other, and the second sees
     * a request that is no longer PENDING.
     */
    private PortingRequest loadForDecision(Long id, Operator caller) {
        cancelExpiredRequests();
        PortingRequest request = requests.findByIdForUpdate(id)
                .orElseThrow(() -> new PortingRequestNotFoundException(id));
        if (!isDonor(request, caller)) {
            throw new OperatorNotAllowedException("Only the donor operator can accept or reject a request");
        }
        return request;
    }

    private static boolean isDonor(PortingRequest request, Operator operator) {
        return request.getDonorOperator().getId().equals(operator.getId());
    }

    private static boolean isRecipient(PortingRequest request, Operator operator) {
        return request.getRecipientOperator().getId().equals(operator.getId());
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
