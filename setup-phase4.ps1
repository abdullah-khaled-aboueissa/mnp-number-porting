# Phase 4 generator for the MNP porting project: the donor side of the workflow.
# Adds: GET /api/v1/porting-requests/{id}, POST .../{id}/accept, POST .../{id}/reject.
# Run once from inside the project folder (the one with pom.xml):
#   powershell -ExecutionPolicy Bypass -File .\setup-phase4.ps1
# Safe to run twice: every file is overwritten. Targets Spring Boot 4.x. No schema change.

$ErrorActionPreference = 'Stop'
$root = (Get-Location).Path

if (-not (Test-Path (Join-Path $root 'src/main/java/com/mnp/porting/security/OrganizationInterceptor.java'))) {
    throw "Phase 3 files not found. Run setup-phase3.ps1 first, from inside the project folder."
}

function Write-ProjectFile {
    param([string]$RelativePath, [string]$Content)
    $full = Join-Path $root $RelativePath
    $dir = Split-Path $full -Parent
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $text = ($Content -replace "`r`n", "`n").TrimEnd("`n") + "`n"
    [System.IO.File]::WriteAllText($full, $text, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host "written: $RelativePath"
}

$main = 'src/main/java/com/mnp/porting'
$test = 'src/test/java/com/mnp/porting'

# ================================================================ NEW ERRORS

Write-ProjectFile "$main/common/PortingRequestNotFoundException.java" @'
package com.mnp.porting.common;

/** No porting request has this id. */
public class PortingRequestNotFoundException extends PortingRuleException {

    public PortingRequestNotFoundException(Long id) {
        super("Porting request " + id + " does not exist");
    }
}
'@

Write-ProjectFile "$main/common/RequestNotPendingException.java" @'
package com.mnp.porting.common;

/** Only a PENDING request can be accepted or rejected. Accepted, rejected and canceled ones are final. */
public class RequestNotPendingException extends PortingRuleException {

    public RequestNotPendingException(Long id, String currentStatus) {
        super("Porting request " + id + " is " + currentStatus + " and can no longer be accepted or rejected");
    }
}
'@

# Replaces the Phase 3 file: adds the two new exceptions and bad path values such as /porting-requests/abc.
Write-ProjectFile "$main/common/ApiExceptionHandler.java" @'
package com.mnp.porting.common;

import java.util.List;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.HttpStatus;
import org.springframework.http.HttpStatusCode;
import org.springframework.http.ResponseEntity;
import org.springframework.http.converter.HttpMessageNotReadableException;
import org.springframework.web.ErrorResponse;
import org.springframework.web.bind.MethodArgumentNotValidException;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;
import org.springframework.web.method.annotation.MethodArgumentTypeMismatchException;

/** Turns every exception into the same JSON error body. */
@RestControllerAdvice
public class ApiExceptionHandler {

    private static final Logger log = LoggerFactory.getLogger(ApiExceptionHandler.class);

    @ExceptionHandler(PortingRuleException.class)
    public ResponseEntity<ApiError> handleRule(PortingRuleException ex) {
        HttpStatus status;
        String code;
        if (ex instanceof InvalidPhoneNumberException) {
            status = HttpStatus.BAD_REQUEST;
            code = "INVALID_PHONE_NUMBER";
        } else if (ex instanceof NumberNotInAnyRangeException) {
            status = HttpStatus.BAD_REQUEST;
            code = "NUMBER_NOT_IN_ANY_RANGE";
        } else if (ex instanceof UnknownOperatorException) {
            status = HttpStatus.UNAUTHORIZED;
            code = "UNKNOWN_OPERATOR";
        } else if (ex instanceof OperatorNotAllowedException) {
            status = HttpStatus.FORBIDDEN;
            code = "OPERATOR_NOT_ALLOWED";
        } else if (ex instanceof PortingRequestNotFoundException) {
            status = HttpStatus.NOT_FOUND;
            code = "PORTING_REQUEST_NOT_FOUND";
        } else if (ex instanceof RecipientAlreadyHoldsNumberException) {
            status = HttpStatus.UNPROCESSABLE_ENTITY;
            code = "RECIPIENT_ALREADY_HOLDS_NUMBER";
        } else if (ex instanceof DuplicatePendingRequestException) {
            status = HttpStatus.CONFLICT;
            code = "DUPLICATE_PENDING_REQUEST";
        } else if (ex instanceof RequestNotPendingException) {
            status = HttpStatus.CONFLICT;
            code = "REQUEST_NOT_PENDING";
        } else {
            status = HttpStatus.BAD_REQUEST;
            code = "BUSINESS_RULE_VIOLATION";
        }
        return ResponseEntity.status(status).body(ApiError.of(status.value(), code, ex.getMessage()));
    }

    /** The body was valid JSON but a field broke a Bean Validation rule. */
    @ExceptionHandler(MethodArgumentNotValidException.class)
    public ResponseEntity<ApiError> handleValidation(MethodArgumentNotValidException ex) {
        List<ApiError.FieldIssue> issues = ex.getBindingResult().getFieldErrors().stream()
                .map(e -> new ApiError.FieldIssue(e.getField(), e.getDefaultMessage()))
                .toList();
        ApiError body = new ApiError(HttpStatus.BAD_REQUEST.value(), "VALIDATION_FAILED",
                "Request validation failed", issues);
        return ResponseEntity.status(HttpStatus.BAD_REQUEST).body(body);
    }

    /** The body is not JSON, or a field has the wrong shape (for example a list instead of one number). */
    @ExceptionHandler(HttpMessageNotReadableException.class)
    public ResponseEntity<ApiError> handleUnreadable(HttpMessageNotReadableException ex) {
        return ResponseEntity.status(HttpStatus.BAD_REQUEST).body(ApiError.of(
                HttpStatus.BAD_REQUEST.value(), "MALFORMED_REQUEST",
                "Request body is missing, is not valid JSON, or has a field of the wrong type"));
    }

    /** A path value has the wrong type, for example /porting-requests/abc where a number is expected. */
    @ExceptionHandler(MethodArgumentTypeMismatchException.class)
    public ResponseEntity<ApiError> handleTypeMismatch(MethodArgumentTypeMismatchException ex) {
        return ResponseEntity.status(HttpStatus.BAD_REQUEST).body(ApiError.of(
                HttpStatus.BAD_REQUEST.value(), "INVALID_PARAMETER",
                "Value of '" + ex.getName() + "' has the wrong type"));
    }

    /** Everything else: Spring's own web errors keep their status; anything unexpected becomes 500. */
    @ExceptionHandler(Exception.class)
    public ResponseEntity<ApiError> handleOther(Exception ex) {
        if (ex instanceof ErrorResponse errorResponse) {
            HttpStatusCode statusCode = errorResponse.getStatusCode();
            HttpStatus known = HttpStatus.resolve(statusCode.value());
            String code = known != null ? known.name() : "ERROR";
            String detail = errorResponse.getBody().getDetail();
            return ResponseEntity.status(statusCode)
                    .headers(errorResponse.getHeaders())
                    .body(ApiError.of(statusCode.value(), code, detail != null ? detail : code));
        }
        log.error("Unexpected error", ex);
        return ResponseEntity.status(HttpStatus.INTERNAL_SERVER_ERROR).body(ApiError.of(
                HttpStatus.INTERNAL_SERVER_ERROR.value(), "INTERNAL_ERROR", "Unexpected error"));
    }
}
'@

# ================================================================ DOMAIN

# Replaces the Phase 2 entity: adds accept() and reject(), which refuse any move that is not PENDING -> final.
Write-ProjectFile "$main/portingrequest/PortingRequest.java" @'
package com.mnp.porting.portingrequest;

import java.time.LocalDateTime;

import org.hibernate.annotations.JdbcTypeCode;
import org.hibernate.type.SqlTypes;

import com.mnp.porting.common.RequestNotPendingException;
import com.mnp.porting.operator.Operator;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.EnumType;
import jakarta.persistence.Enumerated;
import jakarta.persistence.FetchType;
import jakarta.persistence.GeneratedValue;
import jakarta.persistence.GenerationType;
import jakarta.persistence.Id;
import jakarta.persistence.JoinColumn;
import jakarta.persistence.ManyToOne;
import jakarta.persistence.Table;

/**
 * One request to move a number. Table: porting_request.
 * The column pending_number is generated by MySQL and is deliberately not mapped here.
 */
@Entity
@Table(name = "porting_request")
public class PortingRequest {

    @Id
    @GeneratedValue(strategy = GenerationType.IDENTITY)
    @Column(name = "id")
    private Long id;

    @JdbcTypeCode(SqlTypes.CHAR)
    @Column(name = "phone_number", nullable = false, length = 11)
    private String phoneNumber;

    @ManyToOne(fetch = FetchType.EAGER, optional = false)
    @JoinColumn(name = "recipient_operator_id", nullable = false)
    private Operator recipientOperator;

    @ManyToOne(fetch = FetchType.EAGER, optional = false)
    @JoinColumn(name = "donor_operator_id", nullable = false)
    private Operator donorOperator;

    // The column is VARCHAR(10). The explicit VARCHAR stops Hibernate expecting a MySQL ENUM column.
    @Enumerated(EnumType.STRING)
    @JdbcTypeCode(SqlTypes.VARCHAR)
    @Column(name = "status", nullable = false, length = 10)
    private PortingStatus status;

    @Column(name = "created_at", nullable = false, updatable = false)
    private LocalDateTime createdAt;

    @Column(name = "decided_at")
    private LocalDateTime decidedAt;

    protected PortingRequest() {
        // for JPA
    }

    private PortingRequest(String phoneNumber, Operator recipient, Operator donor, LocalDateTime createdAt) {
        this.phoneNumber = phoneNumber;
        this.recipientOperator = recipient;
        this.donorOperator = donor;
        this.status = PortingStatus.PENDING;
        this.createdAt = createdAt;
    }

    /** A new request always starts as PENDING. */
    public static PortingRequest pending(String phoneNumber, Operator recipient, Operator donor, LocalDateTime now) {
        return new PortingRequest(phoneNumber, recipient, donor, now);
    }

    /** The donor accepted. Only a PENDING request can move. */
    public void accept(LocalDateTime now) {
        decide(PortingStatus.ACCEPTED, now);
    }

    /** The donor rejected. Only a PENDING request can move. */
    public void reject(LocalDateTime now) {
        decide(PortingStatus.REJECTED, now);
    }

    private void decide(PortingStatus newStatus, LocalDateTime now) {
        if (status != PortingStatus.PENDING) {
            throw new RequestNotPendingException(id, status.name());
        }
        this.status = newStatus;
        this.decidedAt = now;
    }

    public Long getId() {
        return id;
    }

    public String getPhoneNumber() {
        return phoneNumber;
    }

    public Operator getRecipientOperator() {
        return recipientOperator;
    }

    public Operator getDonorOperator() {
        return donorOperator;
    }

    public PortingStatus getStatus() {
        return status;
    }

    public LocalDateTime getCreatedAt() {
        return createdAt;
    }

    public LocalDateTime getDecidedAt() {
        return decidedAt;
    }
}
'@

# Replaces the Phase 3 file: adds findByIdForUpdate (row lock) so two decisions at once cannot both win.
Write-ProjectFile "$main/portingrequest/PortingRequestRepository.java" @'
package com.mnp.porting.portingrequest;

import java.time.LocalDateTime;
import java.util.List;
import java.util.Optional;

import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Lock;
import org.springframework.data.jpa.repository.Modifying;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

import jakarta.persistence.LockModeType;

public interface PortingRequestRepository extends JpaRepository<PortingRequest, Long> {

    /** True if the number has a request in the given status (used with PENDING). */
    boolean existsByPhoneNumberAndStatus(String phoneNumber, PortingStatus status);

    /** The newest request for a number (ties broken by id), if any. */
    Optional<PortingRequest> findFirstByPhoneNumberOrderByCreatedAtDescIdDesc(String phoneNumber);

    /** Loads a request and locks its row until the transaction ends, for accept and reject. */
    @Lock(LockModeType.PESSIMISTIC_WRITE)
    @Query("select r from PortingRequest r where r.id = :id")
    Optional<PortingRequest> findByIdForUpdate(@Param("id") Long id);

    /** Requests in a status that were created before the cutoff (used with PENDING to list expired ones). */
    List<PortingRequest> findByStatusAndCreatedAtBefore(PortingStatus status, LocalDateTime cutoff);

    @Modifying(flushAutomatically = true, clearAutomatically = true)
    @Query("update PortingRequest r set r.status = :to, r.decidedAt = :now "
            + "where r.status = :from and r.createdAt < :cutoff")
    int changeStatusCreatedBefore(@Param("from") PortingStatus from,
                                  @Param("to") PortingStatus to,
                                  @Param("now") LocalDateTime now,
                                  @Param("cutoff") LocalDateTime cutoff);

    /** Cancels every PENDING request created before the cutoff. Returns how many changed. */
    default int cancelPendingCreatedBefore(LocalDateTime cutoff, LocalDateTime now) {
        return changeStatusCreatedBefore(PortingStatus.PENDING, PortingStatus.CANCELED, now, cutoff);
    }
}
'@

# Replaces the Phase 2 service: adds view, accept and reject. create() and cancelExpiredRequests() are unchanged.
Write-ProjectFile "$main/portingrequest/PortingRequestService.java" @'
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
'@

# ================================================================ REST

# Replaces the Phase 3 controller: keeps POST, adds GET /{id}, POST /{id}/accept and POST /{id}/reject.
Write-ProjectFile "$main/portingrequest/web/PortingRequestController.java" @'
package com.mnp.porting.portingrequest.web;

import java.net.URI;

import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestAttribute;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.servlet.support.ServletUriComponentsBuilder;

import com.mnp.porting.operator.Operator;
import com.mnp.porting.portingrequest.PortingRequest;
import com.mnp.porting.portingrequest.PortingRequestService;
import com.mnp.porting.security.OrganizationInterceptor;

import jakarta.validation.Valid;

@RestController
@RequestMapping("/api/v1/porting-requests")
public class PortingRequestController {

    private final PortingRequestService service;

    public PortingRequestController(PortingRequestService service) {
        this.service = service;
    }

    /** The calling operator (from the organization header) becomes the recipient. */
    @PostMapping
    public ResponseEntity<PortingRequestResponse> create(
            @RequestAttribute(OrganizationInterceptor.CURRENT_OPERATOR) Operator recipient,
            @Valid @RequestBody CreatePortingRequest body) {
        PortingRequest created = service.create(recipient.getCode(), body.phoneNumber());
        URI location = ServletUriComponentsBuilder.fromCurrentRequest()
                .path("/{id}")
                .buildAndExpand(created.getId())
                .toUri();
        return ResponseEntity.created(location).body(PortingRequestResponse.from(created));
    }

    /** Recipient and donor see the request in any status. Other operators see it only once accepted. */
    @GetMapping("/{id}")
    public PortingRequestResponse get(
            @RequestAttribute(OrganizationInterceptor.CURRENT_OPERATOR) Operator caller,
            @PathVariable Long id) {
        return PortingRequestResponse.from(service.getVisibleTo(id, caller));
    }

    /** Only the donor operator may accept. The number then belongs to the recipient. */
    @PostMapping("/{id}/accept")
    public PortingRequestResponse accept(
            @RequestAttribute(OrganizationInterceptor.CURRENT_OPERATOR) Operator caller,
            @PathVariable Long id) {
        return PortingRequestResponse.from(service.accept(id, caller));
    }

    /** Only the donor operator may reject. The number stays with the donor. */
    @PostMapping("/{id}/reject")
    public PortingRequestResponse reject(
            @RequestAttribute(OrganizationInterceptor.CURRENT_OPERATOR) Operator caller,
            @PathVariable Long id) {
        return PortingRequestResponse.from(service.reject(id, caller));
    }
}
'@

# ================================================================ TESTS

Write-ProjectFile "$test/api/PortingDecisionApiTest.java" @'
package com.mnp.porting.api;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

import java.net.URI;
import java.time.Duration;
import java.time.Instant;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.context.TestConfiguration;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Primary;
import org.springframework.http.MediaType;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.ResultActions;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.context.WebApplicationContext;

import com.mnp.porting.number.NumberRange;
import com.mnp.porting.number.NumberRangeRepository;
import com.mnp.porting.number.PortedNumberRepository;
import com.mnp.porting.operator.Operator;
import com.mnp.porting.operator.OperatorRepository;
import com.mnp.porting.portingrequest.PortingRequestRepository;
import com.mnp.porting.portingrequest.PortingStatus;
import com.mnp.porting.support.MutableClock;

/**
 * GET /{id}, accept and reject, through the real controllers, interceptor and error handler on H2.
 * The clock is a MutableClock, so the 2-minute timeout is tested without waiting.
 */
@SpringBootTest(properties = "spring.datasource.url=jdbc:h2:mem:mnp-decision;MODE=MySQL;DB_CLOSE_DELAY=-1")
@ActiveProfiles("test")
@Transactional
class PortingDecisionApiTest {

    // Fake numbers inside the ranges from the brief.
    private static final String VODAFONE_NUMBER = "01000000001";
    private static final String BASE = "/api/v1/porting-requests";
    private static final Pattern ID_FIELD = Pattern.compile("\"id\":(\\d+)");

    @TestConfiguration
    static class TestConfig {
        @Bean
        @Primary
        MutableClock testClock() {
            return new MutableClock(Instant.parse("2026-12-07T10:00:00Z"));
        }
    }

    @Autowired
    private WebApplicationContext context;

    @Autowired
    private OperatorRepository operators;

    @Autowired
    private NumberRangeRepository ranges;

    @Autowired
    private PortedNumberRepository portedNumbers;

    @Autowired
    private PortingRequestRepository requests;

    @Autowired
    private MutableClock clock;

    private MockMvc mvc;
    private Operator vodafone;
    private Operator orange;
    private Operator etisalat;

    @BeforeEach
    void setUp() {
        mvc = MockMvcBuilders.webAppContextSetup(context).build();
        vodafone = operators.save(new Operator("vodafone", "Vodafone"));
        orange = operators.save(new Operator("orange", "Orange"));
        etisalat = operators.save(new Operator("etisalat", "Etisalat"));
        ranges.save(new NumberRange(vodafone, "01000000000", "01099999999"));
        ranges.save(new NumberRange(etisalat, "01100000000", "01199999999"));
        ranges.save(new NumberRange(orange, "01200000000", "01299999999"));
    }

    // ---------------------------------------------------------------- helpers

    /** Orange asks for a Vodafone number through the API and returns the new request id. */
    private long createPending(String recipient, String number) throws Exception {
        String body = mvc.perform(post(BASE)
                        .header("organization", recipient)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"phoneNumber\":\"" + number + "\"}"))
                .andExpect(status().isCreated())
                .andReturn().getResponse().getContentAsString();
        Matcher m = ID_FIELD.matcher(body);
        assertThat(m.find()).as("id in response body").isTrue();
        return Long.parseLong(m.group(1));
    }

    private ResultActions getAs(String organization, String path) throws Exception {
        var request = get(path);
        if (organization != null) {
            request = request.header("organization", organization);
        }
        return mvc.perform(request);
    }

    private ResultActions decideAs(String organization, long id, String action) throws Exception {
        var request = post(BASE + "/" + id + "/" + action);
        if (organization != null) {
            request = request.header("organization", organization);
        }
        return mvc.perform(request);
    }

    private PortingStatus statusInDatabase(long id) {
        return requests.findById(id).orElseThrow().getStatus();
    }

    // ---------------------------------------------------------------- GET /{id}

    @Test
    void locationHeaderFromCreateLeadsToTheRequest() throws Exception {
        String location = mvc.perform(post(BASE)
                        .header("organization", "orange")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"phoneNumber\":\"" + VODAFONE_NUMBER + "\"}"))
                .andExpect(status().isCreated())
                .andReturn().getResponse().getHeader("Location");

        mvc.perform(get(URI.create(location)).header("organization", "orange"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.phoneNumber").value(VODAFONE_NUMBER))
                .andExpect(jsonPath("$.status").value("PENDING"));
    }

    @Test
    void recipientAndDonorCanViewAPendingRequest() throws Exception {
        long id = createPending("orange", VODAFONE_NUMBER);

        for (String org : new String[] {"orange", "vodafone"}) {
            getAs(org, BASE + "/" + id)
                    .andExpect(status().isOk())
                    .andExpect(jsonPath("$.id").value((int) id))
                    .andExpect(jsonPath("$.recipient").value("orange"))
                    .andExpect(jsonPath("$.donor").value("vodafone"))
                    .andExpect(jsonPath("$.status").value("PENDING"));
        }
    }

    @Test
    void anotherOperatorCannotViewAPendingRequest() throws Exception {
        long id = createPending("orange", VODAFONE_NUMBER);

        getAs("etisalat", BASE + "/" + id)
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.status").value(403))
                .andExpect(jsonPath("$.code").value("OPERATOR_NOT_ALLOWED"));
    }

    @Test
    void anotherOperatorCanViewAnAcceptedRequest() throws Exception {
        long id = createPending("orange", VODAFONE_NUMBER);
        decideAs("vodafone", id, "accept").andExpect(status().isOk());

        getAs("etisalat", BASE + "/" + id)
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value("ACCEPTED"));
    }

    @Test
    void anotherOperatorCannotViewARejectedRequest() throws Exception {
        long id = createPending("orange", VODAFONE_NUMBER);
        decideAs("vodafone", id, "reject").andExpect(status().isOk());

        getAs("etisalat", BASE + "/" + id)
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.code").value("OPERATOR_NOT_ALLOWED"));
    }

    @Test
    void anExpiredRequestIsShownAsCanceledNotPending() throws Exception {
        long id = createPending("orange", VODAFONE_NUMBER);
        clock.advance(Duration.ofSeconds(121));

        getAs("orange", BASE + "/" + id)
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value("CANCELED"))
                .andExpect(jsonPath("$.decidedAt").isNotEmpty());
    }

    @Test
    void unknownIdIs404() throws Exception {
        getAs("orange", BASE + "/999999")
                .andExpect(status().isNotFound())
                .andExpect(jsonPath("$.status").value(404))
                .andExpect(jsonPath("$.code").value("PORTING_REQUEST_NOT_FOUND"))
                .andExpect(jsonPath("$.fieldErrors").isArray());
    }

    @Test
    void nonNumericIdIs400() throws Exception {
        getAs("orange", BASE + "/abc")
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.code").value("INVALID_PARAMETER"));
    }

    @Test
    void viewWithoutTheHeaderIs401() throws Exception {
        long id = createPending("orange", VODAFONE_NUMBER);

        getAs(null, BASE + "/" + id)
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.code").value("UNKNOWN_OPERATOR"));
    }

    // ---------------------------------------------------------------- accept

    @Test
    void donorAcceptsAndTheNumberMovesToTheRecipient() throws Exception {
        long id = createPending("orange", VODAFONE_NUMBER);

        decideAs("vodafone", id, "accept")
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.id").value((int) id))
                .andExpect(jsonPath("$.status").value("ACCEPTED"))
                .andExpect(jsonPath("$.decidedAt").isNotEmpty());

        assertThat(statusInDatabase(id)).isEqualTo(PortingStatus.ACCEPTED);
        assertThat(portedNumbers.findById(VODAFONE_NUMBER).orElseThrow().getCurrentOperator().getCode())
                .isEqualTo("orange");

        getAs("etisalat", "/api/v1/numbers/" + VODAFONE_NUMBER + "/status")
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.originalOperator").value("vodafone"))
                .andExpect(jsonPath("$.currentOperator").value("orange"))
                .andExpect(jsonPath("$.ported").value(true))
                .andExpect(jsonPath("$.portingStatus").value("ACCEPTED"))
                .andExpect(jsonPath("$.pendingRequestId").isEmpty());
    }

    @Test
    void afterAPortTheNewHolderIsTheDonorOfTheNextRequest() throws Exception {
        long first = createPending("orange", VODAFONE_NUMBER);
        decideAs("vodafone", first, "accept").andExpect(status().isOk());

        long second = createPending("etisalat", VODAFONE_NUMBER);

        getAs("etisalat", BASE + "/" + second)
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.donor").value("orange"));
    }

    @Test
    void aSecondPortUpdatesTheSameRowInsteadOfAddingOne() throws Exception {
        long first = createPending("orange", VODAFONE_NUMBER);
        decideAs("vodafone", first, "accept").andExpect(status().isOk());
        long second = createPending("etisalat", VODAFONE_NUMBER);

        decideAs("orange", second, "accept").andExpect(status().isOk());

        assertThat(portedNumbers.count()).isEqualTo(1);
        assertThat(portedNumbers.findById(VODAFONE_NUMBER).orElseThrow().getCurrentOperator().getCode())
                .isEqualTo("etisalat");
    }

    @Test
    void theRecipientCannotAcceptItsOwnRequest() throws Exception {
        long id = createPending("orange", VODAFONE_NUMBER);

        decideAs("orange", id, "accept")
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.status").value(403))
                .andExpect(jsonPath("$.code").value("OPERATOR_NOT_ALLOWED"));

        assertThat(statusInDatabase(id)).isEqualTo(PortingStatus.PENDING);
        assertThat(portedNumbers.count()).isZero();
    }

    @Test
    void anUnrelatedOperatorCannotAccept() throws Exception {
        long id = createPending("orange", VODAFONE_NUMBER);

        decideAs("etisalat", id, "accept")
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.code").value("OPERATOR_NOT_ALLOWED"));

        assertThat(statusInDatabase(id)).isEqualTo(PortingStatus.PENDING);
    }

    @Test
    void acceptingAnUnknownIdIs404() throws Exception {
        decideAs("vodafone", 999999, "accept")
                .andExpect(status().isNotFound())
                .andExpect(jsonPath("$.code").value("PORTING_REQUEST_NOT_FOUND"));
    }

    @Test
    void acceptingTwiceIs409AndChangesNothing() throws Exception {
        long id = createPending("orange", VODAFONE_NUMBER);
        decideAs("vodafone", id, "accept").andExpect(status().isOk());

        decideAs("vodafone", id, "accept")
                .andExpect(status().isConflict())
                .andExpect(jsonPath("$.status").value(409))
                .andExpect(jsonPath("$.code").value("REQUEST_NOT_PENDING"));

        assertThat(statusInDatabase(id)).isEqualTo(PortingStatus.ACCEPTED);
        assertThat(portedNumbers.count()).isEqualTo(1);
    }

    @Test
    void rejectingAnAcceptedRequestIs409AndKeepsItAccepted() throws Exception {
        long id = createPending("orange", VODAFONE_NUMBER);
        decideAs("vodafone", id, "accept").andExpect(status().isOk());

        decideAs("vodafone", id, "reject")
                .andExpect(status().isConflict())
                .andExpect(jsonPath("$.code").value("REQUEST_NOT_PENDING"));

        assertThat(statusInDatabase(id)).isEqualTo(PortingStatus.ACCEPTED);
    }

    @Test
    void anExpiredRequestCannotBeAcceptedEvenIfTheSweepDidNotRun() throws Exception {
        long id = createPending("orange", VODAFONE_NUMBER);
        clock.advance(Duration.ofSeconds(121));

        decideAs("vodafone", id, "accept")
                .andExpect(status().isConflict())
                .andExpect(jsonPath("$.code").value("REQUEST_NOT_PENDING"))
                .andExpect(jsonPath("$.message").isNotEmpty());

        assertThat(statusInDatabase(id)).isEqualTo(PortingStatus.CANCELED);
        assertThat(portedNumbers.count()).isZero();
    }

    @Test
    void aRequestJustInsideTheTimeoutCanStillBeAccepted() throws Exception {
        long id = createPending("orange", VODAFONE_NUMBER);
        clock.advance(Duration.ofSeconds(119));

        decideAs("vodafone", id, "accept")
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value("ACCEPTED"));
    }

    @Test
    void aNonDonorGets403EvenOnAnAlreadyDecidedRequest() throws Exception {
        long id = createPending("orange", VODAFONE_NUMBER);
        decideAs("vodafone", id, "accept").andExpect(status().isOk());

        decideAs("etisalat", id, "accept")
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.code").value("OPERATOR_NOT_ALLOWED"));
    }

    @Test
    void acceptWithoutTheHeaderIs401() throws Exception {
        long id = createPending("orange", VODAFONE_NUMBER);

        decideAs(null, id, "accept")
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.code").value("UNKNOWN_OPERATOR"));
        assertThat(statusInDatabase(id)).isEqualTo(PortingStatus.PENDING);
    }

    @Test
    void getOnTheAcceptUrlIs405() throws Exception {
        long id = createPending("orange", VODAFONE_NUMBER);

        getAs("vodafone", BASE + "/" + id + "/accept")
                .andExpect(status().isMethodNotAllowed())
                .andExpect(jsonPath("$.code").value("METHOD_NOT_ALLOWED"));
    }

    // ---------------------------------------------------------------- reject

    @Test
    void donorRejectsAndTheNumberStaysWithTheDonor() throws Exception {
        long id = createPending("orange", VODAFONE_NUMBER);

        decideAs("vodafone", id, "reject")
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value("REJECTED"))
                .andExpect(jsonPath("$.decidedAt").isNotEmpty());

        assertThat(statusInDatabase(id)).isEqualTo(PortingStatus.REJECTED);
        assertThat(portedNumbers.count()).isZero();

        getAs("orange", "/api/v1/numbers/" + VODAFONE_NUMBER + "/status")
                .andExpect(jsonPath("$.currentOperator").value("vodafone"))
                .andExpect(jsonPath("$.ported").value(false))
                .andExpect(jsonPath("$.portingStatus").value("REJECTED"));
    }

    @Test
    void aRejectedNumberCanBeRequestedAgain() throws Exception {
        long id = createPending("orange", VODAFONE_NUMBER);
        decideAs("vodafone", id, "reject").andExpect(status().isOk());

        long again = createPending("orange", VODAFONE_NUMBER);

        assertThat(again).isNotEqualTo(id);
    }

    @Test
    void theRecipientCannotRejectItsOwnRequest() throws Exception {
        long id = createPending("orange", VODAFONE_NUMBER);

        decideAs("orange", id, "reject")
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.code").value("OPERATOR_NOT_ALLOWED"));
        assertThat(statusInDatabase(id)).isEqualTo(PortingStatus.PENDING);
    }

    @Test
    void anUnrelatedOperatorCannotReject() throws Exception {
        long id = createPending("orange", VODAFONE_NUMBER);

        decideAs("etisalat", id, "reject")
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.code").value("OPERATOR_NOT_ALLOWED"));
    }

    @Test
    void rejectingAnUnknownIdIs404() throws Exception {
        decideAs("vodafone", 999999, "reject")
                .andExpect(status().isNotFound())
                .andExpect(jsonPath("$.code").value("PORTING_REQUEST_NOT_FOUND"));
    }

    @Test
    void rejectingTwiceIs409() throws Exception {
        long id = createPending("orange", VODAFONE_NUMBER);
        decideAs("vodafone", id, "reject").andExpect(status().isOk());

        decideAs("vodafone", id, "reject")
                .andExpect(status().isConflict())
                .andExpect(jsonPath("$.code").value("REQUEST_NOT_PENDING"));
        assertThat(statusInDatabase(id)).isEqualTo(PortingStatus.REJECTED);
    }

    @Test
    void acceptingARejectedRequestIs409AndMovesNoNumber() throws Exception {
        long id = createPending("orange", VODAFONE_NUMBER);
        decideAs("vodafone", id, "reject").andExpect(status().isOk());

        decideAs("vodafone", id, "accept")
                .andExpect(status().isConflict())
                .andExpect(jsonPath("$.code").value("REQUEST_NOT_PENDING"));

        assertThat(statusInDatabase(id)).isEqualTo(PortingStatus.REJECTED);
        assertThat(portedNumbers.count()).isZero();
    }

    @Test
    void anExpiredRequestCannotBeRejectedEither() throws Exception {
        long id = createPending("orange", VODAFONE_NUMBER);
        clock.advance(Duration.ofSeconds(121));

        decideAs("vodafone", id, "reject")
                .andExpect(status().isConflict())
                .andExpect(jsonPath("$.code").value("REQUEST_NOT_PENDING"));
        assertThat(statusInDatabase(id)).isEqualTo(PortingStatus.CANCELED);
    }

}
'@

Write-Host ''
Write-Host 'Done. Next:'
Write-Host '  .\mvnw.cmd test'
Write-Host '  docker compose up --build -d'
