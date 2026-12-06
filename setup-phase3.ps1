# Phase 3 generator for the MNP porting project: REST layer.
# Endpoints: POST /api/v1/porting-requests and GET /api/v1/numbers/{number}/status.
# Also: organization header interceptor, one error format, MockMvc tests.
# Run once from inside the project folder (the one with pom.xml):
#   powershell -ExecutionPolicy Bypass -File .\setup-phase3.ps1
# Safe to run twice: every file is overwritten. Targets Spring Boot 4.x.

$ErrorActionPreference = 'Stop'
$root = (Get-Location).Path

if (-not (Test-Path (Join-Path $root 'src/main/java/com/mnp/porting/portingrequest/PortingRequestService.java'))) {
    throw "Phase 2 files not found. Run setup-phase2.ps1 first, from inside the project folder."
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

# ================================================================ ERRORS (common)

# Replaces the Phase 2 file: a missing header now gets a clear message instead of "Unknown operator: null".
Write-ProjectFile "$main/common/UnknownOperatorException.java" @'
package com.mnp.porting.common;

/** The organization value is missing or matches no operator. */
public class UnknownOperatorException extends PortingRuleException {

    public UnknownOperatorException(String code) {
        super(code == null || code.isBlank()
                ? "Missing organization header"
                : "Unknown operator: " + code);
    }
}
'@

Write-ProjectFile "$main/common/OperatorNotAllowedException.java" @'
package com.mnp.porting.common;

/** The caller is a known operator but may not do this action (for example, only the donor may decide). */
public class OperatorNotAllowedException extends PortingRuleException {

    public OperatorNotAllowedException(String message) {
        super(message);
    }
}
'@

Write-ProjectFile "$main/common/ApiError.java" @'
package com.mnp.porting.common;

import java.util.List;

/**
 * The one error body every endpoint returns.
 *
 * @param status      HTTP status code, repeated in the body for convenience
 * @param code        stable machine-readable name, for example DUPLICATE_PENDING_REQUEST
 * @param message     short human-readable text
 * @param fieldErrors per-field problems for validation errors, otherwise an empty list
 */
public record ApiError(int status, String code, String message, List<FieldIssue> fieldErrors) {

    public record FieldIssue(String field, String message) {
    }

    public static ApiError of(int status, String code, String message) {
        return new ApiError(status, code, message, List.of());
    }
}
'@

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
        } else if (ex instanceof RecipientAlreadyHoldsNumberException) {
            status = HttpStatus.UNPROCESSABLE_ENTITY;
            code = "RECIPIENT_ALREADY_HOLDS_NUMBER";
        } else if (ex instanceof DuplicatePendingRequestException) {
            status = HttpStatus.CONFLICT;
            code = "DUPLICATE_PENDING_REQUEST";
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

# ================================================================ ORGANIZATION HEADER

Write-ProjectFile "$main/security/OrganizationInterceptor.java" @'
package com.mnp.porting.security;

import org.springframework.stereotype.Component;
import org.springframework.web.servlet.HandlerInterceptor;

import com.mnp.porting.common.UnknownOperatorException;
import com.mnp.porting.operator.Operator;
import com.mnp.porting.operator.OperatorRepository;

import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;

/**
 * Mock authentication from the brief: the "organization" header names the calling operator.
 * A missing or unknown value is rejected (401). A known operator is stored on the request,
 * and controllers read it with @RequestAttribute("currentOperator").
 */
@Component
public class OrganizationInterceptor implements HandlerInterceptor {

    public static final String HEADER = "organization";

    /** Name of the request attribute that holds the calling Operator. Must stay a plain constant. */
    public static final String CURRENT_OPERATOR = "currentOperator";

    private final OperatorRepository operators;

    public OrganizationInterceptor(OperatorRepository operators) {
        this.operators = operators;
    }

    @Override
    public boolean preHandle(HttpServletRequest request, HttpServletResponse response, Object handler) {
        if ("OPTIONS".equalsIgnoreCase(request.getMethod())) {
            return true;
        }
        String value = request.getHeader(HEADER);
        if (value == null || value.isBlank()) {
            throw new UnknownOperatorException(null);
        }
        Operator operator = operators.findByCodeIgnoreCase(value.trim())
                .orElseThrow(() -> new UnknownOperatorException(value));
        request.setAttribute(CURRENT_OPERATOR, operator);
        return true;
    }
}
'@

Write-ProjectFile "$main/security/WebConfig.java" @'
package com.mnp.porting.security;

import org.springframework.context.annotation.Configuration;
import org.springframework.web.servlet.config.annotation.InterceptorRegistry;
import org.springframework.web.servlet.config.annotation.WebMvcConfigurer;

/** Applies the organization header check to the API only, not to actuator or static files. */
@Configuration
public class WebConfig implements WebMvcConfigurer {

    private final OrganizationInterceptor organizationInterceptor;

    public WebConfig(OrganizationInterceptor organizationInterceptor) {
        this.organizationInterceptor = organizationInterceptor;
    }

    @Override
    public void addInterceptors(InterceptorRegistry registry) {
        registry.addInterceptor(organizationInterceptor).addPathPatterns("/api/**");
    }
}
'@

# ================================================================ PORTING REQUEST ENDPOINT

# Replaces the Phase 2 file: adds the "latest request for a number" query used by the status endpoint.
Write-ProjectFile "$main/portingrequest/PortingRequestRepository.java" @'
package com.mnp.porting.portingrequest;

import java.time.LocalDateTime;
import java.util.List;
import java.util.Optional;

import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Modifying;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

public interface PortingRequestRepository extends JpaRepository<PortingRequest, Long> {

    /** True if the number has a request in the given status (used with PENDING). */
    boolean existsByPhoneNumberAndStatus(String phoneNumber, PortingStatus status);

    /** The newest request for a number (ties broken by id), if any. */
    Optional<PortingRequest> findFirstByPhoneNumberOrderByCreatedAtDescIdDesc(String phoneNumber);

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

Write-ProjectFile "$main/portingrequest/web/CreatePortingRequest.java" @'
package com.mnp.porting.portingrequest.web;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;

/**
 * Body of POST /api/v1/porting-requests. One request carries exactly one number.
 * The recipient is not in the body: it is the operator named in the organization header.
 */
public record CreatePortingRequest(
        @NotBlank(message = "phoneNumber is required")
        @Pattern(regexp = "^[0-9]{11}$", message = "phoneNumber must be exactly 11 digits")
        String phoneNumber) {
}
'@

Write-ProjectFile "$main/portingrequest/web/PortingRequestResponse.java" @'
package com.mnp.porting.portingrequest.web;

import java.time.LocalDateTime;

import com.mnp.porting.portingrequest.PortingRequest;

/** What the API returns for one porting request. Operators are shown by their header code. */
public record PortingRequestResponse(
        Long id,
        String phoneNumber,
        String recipient,
        String donor,
        String status,
        LocalDateTime createdAt,
        LocalDateTime decidedAt) {

    public static PortingRequestResponse from(PortingRequest request) {
        return new PortingRequestResponse(
                request.getId(),
                request.getPhoneNumber(),
                request.getRecipientOperator().getCode(),
                request.getDonorOperator().getCode(),
                request.getStatus().name(),
                request.getCreatedAt(),
                request.getDecidedAt());
    }
}
'@

Write-ProjectFile "$main/portingrequest/web/PortingRequestController.java" @'
package com.mnp.porting.portingrequest.web;

import java.net.URI;

import org.springframework.http.ResponseEntity;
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
}
'@

# ================================================================ NUMBER STATUS ENDPOINT

Write-ProjectFile "$main/number/NumberStatus.java" @'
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
'@

Write-ProjectFile "$main/number/NumberStatusService.java" @'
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
'@

Write-ProjectFile "$main/number/web/NumberStatusResponse.java" @'
package com.mnp.porting.number.web;

import com.mnp.porting.number.NumberStatus;

/** portingStatus is NONE, PENDING, ACCEPTED, REJECTED or CANCELED (the newest request's status). */
public record NumberStatusResponse(
        String phoneNumber,
        String originalOperator,
        String currentOperator,
        boolean ported,
        String portingStatus,
        Long pendingRequestId) {

    public static NumberStatusResponse from(NumberStatus status) {
        return new NumberStatusResponse(
                status.phoneNumber(),
                status.originalOperator().getCode(),
                status.currentOperator().getCode(),
                status.ported(),
                status.latestStatus() == null ? "NONE" : status.latestStatus().name(),
                status.pendingRequestId());
    }
}
'@

Write-ProjectFile "$main/number/web/NumberController.java" @'
package com.mnp.porting.number.web;

import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import com.mnp.porting.number.NumberStatusService;

@RestController
@RequestMapping("/api/v1/numbers")
public class NumberController {

    private final NumberStatusService service;

    public NumberController(NumberStatusService service) {
        this.service = service;
    }

    /** Any known operator (valid organization header) may ask about any number. */
    @GetMapping("/{phoneNumber}/status")
    public NumberStatusResponse status(@PathVariable String phoneNumber) {
        return NumberStatusResponse.from(service.statusOf(phoneNumber));
    }
}
'@

# ================================================================ TESTS

Write-ProjectFile "$test/api/PortingApiTest.java" @'
package com.mnp.porting.api;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

import java.time.Duration;
import java.time.Instant;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.CsvSource;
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
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.context.WebApplicationContext;

import com.mnp.porting.common.DuplicatePendingRequestException;
import com.mnp.porting.common.InvalidPhoneNumberException;
import com.mnp.porting.common.NumberNotInAnyRangeException;
import com.mnp.porting.common.OperatorNotAllowedException;
import com.mnp.porting.common.RecipientAlreadyHoldsNumberException;
import com.mnp.porting.common.UnknownOperatorException;
import com.mnp.porting.number.NumberRange;
import com.mnp.porting.number.NumberRangeRepository;
import com.mnp.porting.number.PortedNumber;
import com.mnp.porting.number.PortedNumberRepository;
import com.mnp.porting.operator.Operator;
import com.mnp.porting.operator.OperatorRepository;
import com.mnp.porting.portingrequest.PortingRequestRepository;
import com.mnp.porting.support.MutableClock;

/**
 * Calls the real controllers, interceptor and error handler through MockMvc on H2.
 * The clock is a MutableClock, so the 2-minute timeout is tested without waiting.
 * Each test runs in a transaction that is rolled back, so tests do not affect each other.
 */
@SpringBootTest(properties = "spring.datasource.url=jdbc:h2:mem:mnp-api;MODE=MySQL;DB_CLOSE_DELAY=-1")
@ActiveProfiles("test")
@Transactional
class PortingApiTest {

    // Fake numbers inside the ranges from the brief.
    private static final String VODAFONE_NUMBER = "01000000001";
    private static final String ORANGE_NUMBER = "01200000001";
    private static final String OUTSIDE_ANY_RANGE = "01300000000";

    private static final String CREATE_URL = "/api/v1/porting-requests";

    @TestConfiguration
    static class TestConfig {

        @Bean
        @Primary
        MutableClock testClock() {
            return new MutableClock(Instant.parse("2026-12-07T10:00:00Z"));
        }

        /** Throws each kind of exception so the error mapping can be checked for all of them. */
        @Bean
        ErrorProbeController errorProbeController() {
            return new ErrorProbeController();
        }
    }

    @RestController
    @RequestMapping("/api/v1/test-errors")
    public static class ErrorProbeController {

        @GetMapping("/{kind}")
        public String fail(@PathVariable String kind) {
            RuntimeException error = switch (kind) {
                case "invalid-phone" -> new InvalidPhoneNumberException("x");
                case "not-in-range" -> new NumberNotInAnyRangeException("01300000000");
                case "unknown-operator" -> new UnknownOperatorException("telenor");
                case "not-allowed" -> new OperatorNotAllowedException("Only the donor may decide");
                case "holds-number" -> new RecipientAlreadyHoldsNumberException("01000000001", "vodafone");
                case "duplicate" -> new DuplicatePendingRequestException("01000000001");
                default -> new IllegalStateException("secret internal detail");
            };
            throw error;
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

    private ResultActions createAs(String organization, String json) throws Exception {
        var request = post(CREATE_URL).contentType(MediaType.APPLICATION_JSON).content(json);
        if (organization != null) {
            request = request.header("organization", organization);
        }
        return mvc.perform(request);
    }

    private ResultActions createNumberAs(String organization, String number) throws Exception {
        return createAs(organization, "{\"phoneNumber\":\"" + number + "\"}");
    }

    private ResultActions statusAs(String organization, String number) throws Exception {
        var request = get("/api/v1/numbers/" + number + "/status");
        if (organization != null) {
            request = request.header("organization", organization);
        }
        return mvc.perform(request);
    }

    // ---------------------------------------------------------------- POST /porting-requests

    @Test
    void createReturns201WithThePendingRequest() throws Exception {
        String location = createNumberAs("orange", VODAFONE_NUMBER)
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.id").isNumber())
                .andExpect(jsonPath("$.phoneNumber").value(VODAFONE_NUMBER))
                .andExpect(jsonPath("$.recipient").value("orange"))
                .andExpect(jsonPath("$.donor").value("vodafone"))
                .andExpect(jsonPath("$.status").value("PENDING"))
                .andExpect(jsonPath("$.createdAt").isNotEmpty())
                .andExpect(jsonPath("$.decidedAt").isEmpty())
                .andReturn().getResponse().getHeader("Location");

        Long id = requests.findAll().get(0).getId();
        assertThat(location).endsWith(CREATE_URL + "/" + id);
    }

    @Test
    void headerValueIsMatchedIgnoringCase() throws Exception {
        createNumberAs("ORANGE", VODAFONE_NUMBER)
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.recipient").value("orange"));
    }

    @Test
    void missingOrganizationHeaderIs401() throws Exception {
        createNumberAs(null, VODAFONE_NUMBER)
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.status").value(401))
                .andExpect(jsonPath("$.code").value("UNKNOWN_OPERATOR"))
                .andExpect(jsonPath("$.message").value("Missing organization header"));
        assertThat(requests.count()).isZero();
    }

    @Test
    void unknownOrganizationHeaderIs401() throws Exception {
        createNumberAs("telenor", VODAFONE_NUMBER)
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.code").value("UNKNOWN_OPERATOR"));
        assertThat(requests.count()).isZero();
    }

    @Test
    void blankOrganizationHeaderIs401() throws Exception {
        createNumberAs("   ", VODAFONE_NUMBER)
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.code").value("UNKNOWN_OPERATOR"));
    }

    @ParameterizedTest
    @CsvSource({
            "{}",
            "'{\"phoneNumber\":\"\"}'",
            "'{\"phoneNumber\":null}'",
            "'{\"phoneNumber\":\"0100000000\"}'",
            "'{\"phoneNumber\":\"010000000011\"}'",
            "'{\"phoneNumber\":\"01a00000001\"}'",
            "'{\"phoneNumbers\":[\"01000000001\"]}'"
    })
    void invalidBodyIs400WithFieldErrors(String json) throws Exception {
        createAs("orange", json)
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.code").value("VALIDATION_FAILED"))
                .andExpect(jsonPath("$.fieldErrors[0].field").value("phoneNumber"));
        assertThat(requests.count()).isZero();
    }

    @Test
    void twoNumbersInOneRequestIs400() throws Exception {
        createAs("orange", "{\"phoneNumber\":[\"01000000001\",\"01000000002\"]}")
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.code").value("MALFORMED_REQUEST"));
        assertThat(requests.count()).isZero();
    }

    @Test
    void bodyThatIsNotJsonIs400() throws Exception {
        createAs("orange", "this is not json")
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.code").value("MALFORMED_REQUEST"));
    }

    @Test
    void missingBodyIs400() throws Exception {
        mvc.perform(post(CREATE_URL).header("organization", "orange").contentType(MediaType.APPLICATION_JSON))
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.code").value("MALFORMED_REQUEST"));
    }

    @Test
    void numberOutsideEveryRangeIs400() throws Exception {
        createNumberAs("orange", OUTSIDE_ANY_RANGE)
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.code").value("NUMBER_NOT_IN_ANY_RANGE"));
        assertThat(requests.count()).isZero();
    }

    @Test
    void recipientThatAlreadyHoldsTheNumberIs422() throws Exception {
        createNumberAs("vodafone", VODAFONE_NUMBER)
                .andExpect(status().isUnprocessableEntity())
                .andExpect(jsonPath("$.code").value("RECIPIENT_ALREADY_HOLDS_NUMBER"));
        assertThat(requests.count()).isZero();
    }

    @Test
    void recipientThatHoldsTheNumberByPortingIs422() throws Exception {
        portedNumbers.save(new PortedNumber(VODAFONE_NUMBER, orange));

        createNumberAs("orange", VODAFONE_NUMBER)
                .andExpect(status().isUnprocessableEntity())
                .andExpect(jsonPath("$.code").value("RECIPIENT_ALREADY_HOLDS_NUMBER"));
    }

    @Test
    void secondRequestForAPendingNumberIs409() throws Exception {
        createNumberAs("orange", VODAFONE_NUMBER).andExpect(status().isCreated());

        createNumberAs("etisalat", VODAFONE_NUMBER)
                .andExpect(status().isConflict())
                .andExpect(jsonPath("$.status").value(409))
                .andExpect(jsonPath("$.code").value("DUPLICATE_PENDING_REQUEST"));
        assertThat(requests.count()).isEqualTo(1);
    }

    @Test
    void anExpiredRequestDoesNotBlockANewOne() throws Exception {
        createNumberAs("orange", VODAFONE_NUMBER).andExpect(status().isCreated());
        clock.advance(Duration.ofSeconds(121));

        createNumberAs("etisalat", VODAFONE_NUMBER)
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.recipient").value("etisalat"));
    }

    @Test
    void wrongMethodOnTheCollectionIs405InTheSameErrorFormat() throws Exception {
        mvc.perform(get(CREATE_URL).header("organization", "orange"))
                .andExpect(status().isMethodNotAllowed())
                .andExpect(jsonPath("$.status").value(405))
                .andExpect(jsonPath("$.code").value("METHOD_NOT_ALLOWED"));
    }

    // ---------------------------------------------------------------- GET /numbers/{number}/status

    @Test
    void statusOfANumberThatNeverMoved() throws Exception {
        statusAs("orange", VODAFONE_NUMBER)
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.phoneNumber").value(VODAFONE_NUMBER))
                .andExpect(jsonPath("$.originalOperator").value("vodafone"))
                .andExpect(jsonPath("$.currentOperator").value("vodafone"))
                .andExpect(jsonPath("$.ported").value(false))
                .andExpect(jsonPath("$.portingStatus").value("NONE"))
                .andExpect(jsonPath("$.pendingRequestId").isEmpty());
    }

    @Test
    void statusShowsThePendingRequest() throws Exception {
        createNumberAs("orange", VODAFONE_NUMBER).andExpect(status().isCreated());
        Long id = requests.findAll().get(0).getId();

        statusAs("etisalat", VODAFONE_NUMBER)
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.currentOperator").value("vodafone"))
                .andExpect(jsonPath("$.ported").value(false))
                .andExpect(jsonPath("$.portingStatus").value("PENDING"))
                .andExpect(jsonPath("$.pendingRequestId").value(id.intValue()));
    }

    @Test
    void statusShowsTheNewHolderAfterAPort() throws Exception {
        portedNumbers.save(new PortedNumber(VODAFONE_NUMBER, orange));

        statusAs("vodafone", VODAFONE_NUMBER)
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.originalOperator").value("vodafone"))
                .andExpect(jsonPath("$.currentOperator").value("orange"))
                .andExpect(jsonPath("$.ported").value(true));
    }

    @Test
    void anExpiredRequestIsShownAsCanceledNotPending() throws Exception {
        createNumberAs("orange", VODAFONE_NUMBER).andExpect(status().isCreated());
        clock.advance(Duration.ofSeconds(121));

        statusAs("orange", VODAFONE_NUMBER)
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.portingStatus").value("CANCELED"))
                .andExpect(jsonPath("$.pendingRequestId").isEmpty());
    }

    @Test
    void statusOfAMalformedNumberIs400() throws Exception {
        statusAs("orange", "123")
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.code").value("INVALID_PHONE_NUMBER"));
    }

    @Test
    void statusOfANumberInNoRangeIs400() throws Exception {
        statusAs("orange", OUTSIDE_ANY_RANGE)
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.code").value("NUMBER_NOT_IN_ANY_RANGE"));
    }

    @Test
    void statusWithoutTheHeaderIs401() throws Exception {
        statusAs(null, ORANGE_NUMBER)
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.code").value("UNKNOWN_OPERATOR"));
    }

    @Test
    void statusWithAnUnknownOperatorIs401() throws Exception {
        statusAs("telenor", ORANGE_NUMBER)
                .andExpect(status().isUnauthorized());
    }

    // ---------------------------------------------------------------- error mapping for every exception type

    @ParameterizedTest
    @CsvSource({
            "invalid-phone,400,INVALID_PHONE_NUMBER",
            "not-in-range,400,NUMBER_NOT_IN_ANY_RANGE",
            "unknown-operator,401,UNKNOWN_OPERATOR",
            "not-allowed,403,OPERATOR_NOT_ALLOWED",
            "holds-number,422,RECIPIENT_ALREADY_HOLDS_NUMBER",
            "duplicate,409,DUPLICATE_PENDING_REQUEST",
            "anything-else,500,INTERNAL_ERROR"
    })
    void everyExceptionIsMappedToItsStatusAndCode(String kind, int httpStatus, String code) throws Exception {
        mvc.perform(get("/api/v1/test-errors/" + kind).header("organization", "orange"))
                .andExpect(status().is(httpStatus))
                .andExpect(jsonPath("$.status").value(httpStatus))
                .andExpect(jsonPath("$.code").value(code))
                .andExpect(jsonPath("$.message").isNotEmpty())
                .andExpect(jsonPath("$.fieldErrors").isArray());
    }

    @Test
    void unexpectedErrorsDoNotLeakInternalDetails() throws Exception {
        mvc.perform(get("/api/v1/test-errors/anything-else").header("organization", "orange"))
                .andExpect(status().isInternalServerError())
                .andExpect(jsonPath("$.message").value("Unexpected error"));
    }
}
'@

Write-Host ''
Write-Host 'Done. Next:'
Write-Host '  .\mvnw.cmd test'
Write-Host '  docker compose up --build -d'
