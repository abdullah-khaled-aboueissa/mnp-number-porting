# Phase 2 generator for the MNP porting project: entities, repositories, donor lookup,
# create-request rules, config properties, expiry sweep, and tests.
# Run once from inside D:\Backend\Telecom Company\Project (the folder with pom.xml):
#   powershell -ExecutionPolicy Bypass -File .\setup-phase2.ps1
# Safe to run twice: every file is overwritten. The pom.xml edit is skipped if already done.

$ErrorActionPreference = 'Stop'
$root = (Get-Location).Path

if (-not (Test-Path (Join-Path $root 'pom.xml'))) {
    throw "pom.xml not found in $root. Run this script from inside the project folder (the one with pom.xml)."
}
if (-not (Test-Path (Join-Path $root 'src/main/java/com/mnp/porting'))) {
    throw "src/main/java/com/mnp/porting not found. The Spring Initializr skeleton with package com.mnp.porting is expected."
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

# ---------------------------------------------------------------- pom.xml: add H2 (test scope only)
$pomPath = Join-Path $root 'pom.xml'
$pom = [System.IO.File]::ReadAllText($pomPath)
if ($pom -match 'com\.h2database') {
    Write-Host 'pom.xml: H2 test dependency already present, left unchanged'
} else {
    $idx = $pom.LastIndexOf('</dependencies>')
    if ($idx -lt 0) { throw 'pom.xml has no </dependencies> tag.' }
    $dep = "        <dependency>`n            <groupId>com.h2database</groupId>`n            <artifactId>h2</artifactId>`n            <scope>test</scope>`n        </dependency>`n    "
    $pom = $pom.Insert($idx, $dep)
    [System.IO.File]::WriteAllText($pomPath, $pom, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host 'edited: pom.xml (added com.h2database:h2, scope test)'
}

# ================================================================ MAIN CODE

Write-ProjectFile "$main/config/PortingProperties.java" @'
package com.mnp.porting.config;

import java.time.Duration;

import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.boot.context.properties.bind.DefaultValue;
import org.springframework.validation.annotation.Validated;

import jakarta.validation.constraints.NotNull;

/**
 * Settings under "mnp.porting" in application.yml.
 *
 * @param requestTimeout      how long a request may stay PENDING (brief: 2 minutes)
 * @param cancelCheckInterval how often the background sweep looks for expired requests
 */
@Validated
@ConfigurationProperties(prefix = "mnp.porting")
public record PortingProperties(
        @NotNull @DefaultValue("PT2M") Duration requestTimeout,
        @NotNull @DefaultValue("PT10S") Duration cancelCheckInterval) {

    public PortingProperties {
        if (requestTimeout != null && (requestTimeout.isZero() || requestTimeout.isNegative())) {
            throw new IllegalArgumentException("mnp.porting.request-timeout must be positive");
        }
        if (cancelCheckInterval != null && (cancelCheckInterval.isZero() || cancelCheckInterval.isNegative())) {
            throw new IllegalArgumentException("mnp.porting.cancel-check-interval must be positive");
        }
    }
}
'@

Write-ProjectFile "$main/config/PortingConfig.java" @'
package com.mnp.porting.config;

import java.time.Clock;

import org.springframework.boot.context.properties.EnableConfigurationProperties;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.scheduling.annotation.EnableScheduling;

@Configuration
@EnableScheduling
@EnableConfigurationProperties(PortingProperties.class)
public class PortingConfig {

    /** One clock for the whole app, so tests can replace it and time is always UTC. */
    @Bean
    public Clock clock() {
        return Clock.systemUTC();
    }
}
'@

Write-ProjectFile "$main/operator/Operator.java" @'
package com.mnp.porting.operator;

import org.hibernate.annotations.JdbcTypeCode;
import org.hibernate.type.SqlTypes;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.GeneratedValue;
import jakarta.persistence.GenerationType;
import jakarta.persistence.Id;
import jakarta.persistence.Table;

/** A mobile network operator. Table: operator. */
@Entity
@Table(name = "operator")
public class Operator {

    @Id
    @GeneratedValue(strategy = GenerationType.IDENTITY)
    // The column is TINYINT UNSIGNED. This tells Hibernate's schema check to expect TINYINT.
    @JdbcTypeCode(SqlTypes.TINYINT)
    @Column(name = "id")
    private Short id;

    /** Lower case value of the organization header, for example "vodafone". */
    @Column(name = "code", nullable = false, length = 20)
    private String code;

    @Column(name = "name", nullable = false, length = 50)
    private String name;

    protected Operator() {
        // for JPA
    }

    public Operator(String code, String name) {
        this.code = code;
        this.name = name;
    }

    public Short getId() {
        return id;
    }

    public String getCode() {
        return code;
    }

    public String getName() {
        return name;
    }

    @Override
    public String toString() {
        return "Operator[" + code + "]";
    }
}
'@

Write-ProjectFile "$main/operator/OperatorRepository.java" @'
package com.mnp.porting.operator;

import java.util.Optional;

import org.springframework.data.jpa.repository.JpaRepository;

public interface OperatorRepository extends JpaRepository<Operator, Short> {

    /** Finds an operator by its header code, ignoring case ("Orange" finds "orange"). */
    Optional<Operator> findByCodeIgnoreCase(String code);
}
'@

Write-ProjectFile "$main/number/NumberRange.java" @'
package com.mnp.porting.number;

import org.hibernate.annotations.JdbcTypeCode;
import org.hibernate.type.SqlTypes;

import com.mnp.porting.operator.Operator;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.FetchType;
import jakarta.persistence.GeneratedValue;
import jakarta.persistence.GenerationType;
import jakarta.persistence.Id;
import jakarta.persistence.JoinColumn;
import jakarta.persistence.ManyToOne;
import jakarta.persistence.Table;

/** A block of numbers an operator owns by default. Both ends are included. Table: number_range. */
@Entity
@Table(name = "number_range")
public class NumberRange {

    @Id
    @GeneratedValue(strategy = GenerationType.IDENTITY)
    @Column(name = "id")
    private Integer id;

    @ManyToOne(fetch = FetchType.EAGER, optional = false)
    @JoinColumn(name = "operator_id", nullable = false)
    private Operator operator;

    @JdbcTypeCode(SqlTypes.CHAR)
    @Column(name = "range_start", nullable = false, length = 11)
    private String rangeStart;

    @JdbcTypeCode(SqlTypes.CHAR)
    @Column(name = "range_end", nullable = false, length = 11)
    private String rangeEnd;

    protected NumberRange() {
        // for JPA
    }

    public NumberRange(Operator operator, String rangeStart, String rangeEnd) {
        this.operator = operator;
        this.rangeStart = rangeStart;
        this.rangeEnd = rangeEnd;
    }

    public Integer getId() {
        return id;
    }

    public Operator getOperator() {
        return operator;
    }

    public String getRangeStart() {
        return rangeStart;
    }

    public String getRangeEnd() {
        return rangeEnd;
    }
}
'@

Write-ProjectFile "$main/number/NumberRangeRepository.java" @'
package com.mnp.porting.number;

import java.util.List;

import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

public interface NumberRangeRepository extends JpaRepository<NumberRange, Integer> {

    /**
     * Ranges that contain the number (start and end included). Numbers are fixed-length text,
     * so text comparison gives the same answer as numeric comparison.
     */
    @Query("select r from NumberRange r where r.rangeStart <= :number and r.rangeEnd >= :number order by r.id")
    List<NumberRange> findContaining(@Param("number") String number);
}
'@

Write-ProjectFile "$main/number/PortedNumber.java" @'
package com.mnp.porting.number;

import java.time.LocalDateTime;

import org.hibernate.annotations.JdbcTypeCode;
import org.hibernate.type.SqlTypes;

import com.mnp.porting.operator.Operator;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.FetchType;
import jakarta.persistence.Id;
import jakarta.persistence.JoinColumn;
import jakarta.persistence.ManyToOne;
import jakarta.persistence.Table;

/**
 * A number that moved to another operator. No row means the range owner still holds it.
 * Table: ported_number.
 */
@Entity
@Table(name = "ported_number")
public class PortedNumber {

    @Id
    @JdbcTypeCode(SqlTypes.CHAR)
    @Column(name = "phone_number", nullable = false, length = 11)
    private String phoneNumber;

    @ManyToOne(fetch = FetchType.EAGER, optional = false)
    @JoinColumn(name = "current_operator_id", nullable = false)
    private Operator currentOperator;

    /** Filled and updated by the database. Read only here. */
    @Column(name = "updated_at", insertable = false, updatable = false)
    private LocalDateTime updatedAt;

    protected PortedNumber() {
        // for JPA
    }

    public PortedNumber(String phoneNumber, Operator currentOperator) {
        this.phoneNumber = phoneNumber;
        this.currentOperator = currentOperator;
    }

    public String getPhoneNumber() {
        return phoneNumber;
    }

    public Operator getCurrentOperator() {
        return currentOperator;
    }

    public void setCurrentOperator(Operator currentOperator) {
        this.currentOperator = currentOperator;
    }

    public LocalDateTime getUpdatedAt() {
        return updatedAt;
    }
}
'@

Write-ProjectFile "$main/number/PortedNumberRepository.java" @'
package com.mnp.porting.number;

import org.springframework.data.jpa.repository.JpaRepository;

public interface PortedNumberRepository extends JpaRepository<PortedNumber, String> {
}
'@

Write-ProjectFile "$main/number/PhoneNumbers.java" @'
package com.mnp.porting.number;

import java.util.regex.Pattern;

/** Phone number format rule: exactly 11 digits, as text (they start with 0). */
public final class PhoneNumbers {

    private static final Pattern FORMAT = Pattern.compile("^[0-9]{11}$");

    private PhoneNumbers() {
    }

    public static boolean isValidFormat(String value) {
        return value != null && FORMAT.matcher(value).matches();
    }
}
'@

Write-ProjectFile "$main/number/DonorResolver.java" @'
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
'@

Write-ProjectFile "$main/common/PortingRuleException.java" @'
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
'@

Write-ProjectFile "$main/common/InvalidPhoneNumberException.java" @'
package com.mnp.porting.common;

/** The number is missing or is not exactly 11 digits. */
public class InvalidPhoneNumberException extends PortingRuleException {

    public InvalidPhoneNumberException(String value) {
        super("Phone number must be exactly 11 digits");
    }
}
'@

Write-ProjectFile "$main/common/NumberNotInAnyRangeException.java" @'
package com.mnp.porting.common;

/** The number is well formed but belongs to no known operator range. */
public class NumberNotInAnyRangeException extends PortingRuleException {

    public NumberNotInAnyRangeException(String phoneNumber) {
        super("Phone number " + phoneNumber + " is not in any known operator range");
    }
}
'@

Write-ProjectFile "$main/common/UnknownOperatorException.java" @'
package com.mnp.porting.common;

/** The organization value is missing or matches no operator. */
public class UnknownOperatorException extends PortingRuleException {

    public UnknownOperatorException(String code) {
        super("Unknown operator: " + code);
    }
}
'@

Write-ProjectFile "$main/common/RecipientAlreadyHoldsNumberException.java" @'
package com.mnp.porting.common;

/** The recipient already holds the number, so there is nothing to port. */
public class RecipientAlreadyHoldsNumberException extends PortingRuleException {

    public RecipientAlreadyHoldsNumberException(String phoneNumber, String operatorCode) {
        super("Number " + phoneNumber + " already belongs to " + operatorCode);
    }
}
'@

Write-ProjectFile "$main/common/DuplicatePendingRequestException.java" @'
package com.mnp.porting.common;

/** The number already has a PENDING porting request. */
public class DuplicatePendingRequestException extends PortingRuleException {

    public DuplicatePendingRequestException(String phoneNumber) {
        super("Number " + phoneNumber + " already has a pending porting request");
    }
}
'@

Write-ProjectFile "$main/portingrequest/PortingStatus.java" @'
package com.mnp.porting.portingrequest;

/** Request states from the brief. PENDING moves to exactly one of the other three. */
public enum PortingStatus {
    PENDING,
    ACCEPTED,
    REJECTED,
    CANCELED
}
'@

Write-ProjectFile "$main/portingrequest/PortingRequest.java" @'
package com.mnp.porting.portingrequest;

import java.time.LocalDateTime;

import org.hibernate.annotations.JdbcTypeCode;
import org.hibernate.type.SqlTypes;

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

Write-ProjectFile "$main/portingrequest/PortingRequestRepository.java" @'
package com.mnp.porting.portingrequest;

import java.time.LocalDateTime;
import java.util.List;

import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Modifying;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

public interface PortingRequestRepository extends JpaRepository<PortingRequest, Long> {

    /** True if the number has a request in the given status (used with PENDING). */
    boolean existsByPhoneNumberAndStatus(String phoneNumber, PortingStatus status);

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
'@

Write-ProjectFile "$main/portingrequest/ExpirySweep.java" @'
package com.mnp.porting.portingrequest;

import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

/**
 * Background task from the brief: cancels PENDING requests that waited longer than the timeout.
 * It repeats with a pause of mnp.porting.cancel-check-interval between runs.
 */
@Component
public class ExpirySweep {

    private final PortingRequestService service;

    public ExpirySweep(PortingRequestService service) {
        this.service = service;
    }

    @Scheduled(fixedDelayString = "${mnp.porting.cancel-check-interval:PT10S}")
    public void cancelExpiredRequests() {
        service.cancelExpiredRequests();
    }
}
'@

# ================================================================ TEST RESOURCES AND TESTS

Write-ProjectFile 'src/test/resources/application-test.yml' @'
# Used only by tests. In-memory H2 instead of MySQL, so "mvnw test" needs no Docker.
spring:
  datasource:
    url: jdbc:h2:mem:mnp-test;MODE=MySQL;DB_CLOSE_DELAY=-1
    username: sa
    password: ""
  jpa:
    hibernate:
      ddl-auto: create-drop

mnp:
  porting:
    request-timeout: PT2M
    # Long pause so the sweep does not interfere with tests that start the whole app.
    cancel-check-interval: PT1H
'@

Write-ProjectFile "$test/support/MutableClock.java" @'
package com.mnp.porting.support;

import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneId;
import java.time.ZoneOffset;

/** A clock tests can move forward, so nobody waits 2 real minutes. */
public class MutableClock extends Clock {

    private Instant now;

    public MutableClock(Instant start) {
        this.now = start;
    }

    public void advance(Duration amount) {
        now = now.plus(amount);
    }

    @Override
    public ZoneId getZone() {
        return ZoneOffset.UTC;
    }

    @Override
    public Clock withZone(ZoneId zone) {
        return this;
    }

    @Override
    public Instant instant() {
        return now;
    }
}
'@

# Replaces the generated test: it would start the whole app against MySQL, which fails without Docker.
Write-ProjectFile "$test/PortingApplicationTests.java" @'
package com.mnp.porting;

import org.junit.jupiter.api.Test;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.test.context.ActiveProfiles;

@SpringBootTest
@ActiveProfiles("test")
class PortingApplicationTests {

    @Test
    void contextLoads() {
        // Passes if the whole application (entities, repositories, services, scheduler) starts on H2.
    }
}
'@

Write-ProjectFile "$test/number/DonorResolverTest.java" @'
package com.mnp.porting.number;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;

import java.util.List;
import java.util.Optional;

import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import com.mnp.porting.common.NumberNotInAnyRangeException;
import com.mnp.porting.operator.Operator;

@ExtendWith(MockitoExtension.class)
class DonorResolverTest {

    private static final String NUMBER = "01000000001";

    private final Operator vodafone = new Operator("vodafone", "Vodafone");
    private final Operator orange = new Operator("orange", "Orange");

    @Mock
    private PortedNumberRepository portedNumbers;

    @Mock
    private NumberRangeRepository numberRanges;

    @InjectMocks
    private DonorResolver resolver;

    @Test
    void portedNumberWinsOverTheRange() {
        when(portedNumbers.findById(NUMBER)).thenReturn(Optional.of(new PortedNumber(NUMBER, orange)));

        assertThat(resolver.resolveDonor(NUMBER)).isSameAs(orange);
        verifyNoInteractions(numberRanges);
    }

    @Test
    void usesRangeOwnerWhenNumberWasNeverPorted() {
        when(portedNumbers.findById(NUMBER)).thenReturn(Optional.empty());
        when(numberRanges.findContaining(NUMBER))
                .thenReturn(List.of(new NumberRange(vodafone, "01000000000", "01099999999")));

        assertThat(resolver.resolveDonor(NUMBER)).isSameAs(vodafone);
    }

    @Test
    void numberInNoRangeIsRejected() {
        when(portedNumbers.findById("01300000000")).thenReturn(Optional.empty());
        when(numberRanges.findContaining("01300000000")).thenReturn(List.of());

        assertThatThrownBy(() -> resolver.resolveDonor("01300000000"))
                .isInstanceOf(NumberNotInAnyRangeException.class);
    }
}
'@

Write-ProjectFile "$test/number/NumberQueriesTest.java" @'
package com.mnp.porting.number;

import static org.assertj.core.api.Assertions.assertThat;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.data.jpa.test.autoconfigure.DataJpaTest;
import org.springframework.test.context.ActiveProfiles;

import com.mnp.porting.operator.Operator;
import com.mnp.porting.operator.OperatorRepository;

@DataJpaTest
@ActiveProfiles("test")
class NumberQueriesTest {

    @Autowired
    private OperatorRepository operators;

    @Autowired
    private NumberRangeRepository ranges;

    @BeforeEach
    void seed() {
        Operator vodafone = operators.save(new Operator("vodafone", "Vodafone"));
        Operator orange = operators.save(new Operator("orange", "Orange"));
        ranges.save(new NumberRange(vodafone, "01000000000", "01099999999"));
        ranges.save(new NumberRange(orange, "01200000000", "01299999999"));
    }

    @Test
    void firstAndLastNumberOfARangeAreInsideIt() {
        assertThat(ranges.findContaining("01000000000")).hasSize(1);
        assertThat(ranges.findContaining("01099999999")).hasSize(1);
    }

    @Test
    void numbersJustOutsideEveryRangeMatchNothing() {
        assertThat(ranges.findContaining("01100000000")).isEmpty();
        assertThat(ranges.findContaining("01300000000")).isEmpty();
    }

    @Test
    void returnsTheOperatorThatOwnsTheRange() {
        assertThat(ranges.findContaining("01212345678"))
                .singleElement()
                .satisfies(r -> assertThat(r.getOperator().getCode()).isEqualTo("orange"));
    }
}
'@

Write-ProjectFile "$test/portingrequest/PortingRequestServiceTest.java" @'
package com.mnp.porting.portingrequest;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.NullAndEmptySource;
import org.junit.jupiter.params.provider.ValueSource;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.context.properties.EnableConfigurationProperties;
import org.springframework.boot.data.jpa.test.autoconfigure.DataJpaTest;
import org.springframework.boot.test.context.TestConfiguration;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Import;
import org.springframework.test.context.ActiveProfiles;

import com.mnp.porting.common.DuplicatePendingRequestException;
import com.mnp.porting.common.InvalidPhoneNumberException;
import com.mnp.porting.common.NumberNotInAnyRangeException;
import com.mnp.porting.common.RecipientAlreadyHoldsNumberException;
import com.mnp.porting.common.UnknownOperatorException;
import com.mnp.porting.config.PortingProperties;
import com.mnp.porting.number.DonorResolver;
import com.mnp.porting.number.NumberRange;
import com.mnp.porting.number.NumberRangeRepository;
import com.mnp.porting.number.PortedNumber;
import com.mnp.porting.number.PortedNumberRepository;
import com.mnp.porting.operator.Operator;
import com.mnp.porting.operator.OperatorRepository;
import com.mnp.porting.support.MutableClock;

@DataJpaTest
@ActiveProfiles("test")
@Import({PortingRequestService.class, DonorResolver.class, PortingRequestServiceTest.TestConfig.class})
class PortingRequestServiceTest {

    // Fake numbers inside the ranges from the brief.
    private static final String VODAFONE_NUMBER = "01000000001";
    private static final String ORANGE_NUMBER = "01200000001";
    private static final String OUTSIDE_ANY_RANGE = "01300000000";

    @TestConfiguration
    @EnableConfigurationProperties(PortingProperties.class)
    static class TestConfig {
        @Bean
        MutableClock clock() {
            return new MutableClock(Instant.parse("2026-12-07T10:00:00Z"));
        }
    }

    @Autowired
    private PortingRequestService service;

    @Autowired
    private PortingRequestRepository requests;

    @Autowired
    private OperatorRepository operators;

    @Autowired
    private NumberRangeRepository ranges;

    @Autowired
    private PortedNumberRepository portedNumbers;

    @Autowired
    private MutableClock clock;

    @Autowired
    private PortingProperties properties;

    private Operator vodafone;
    private Operator orange;
    private Operator etisalat;

    @BeforeEach
    void seed() {
        vodafone = operators.save(new Operator("vodafone", "Vodafone"));
        orange = operators.save(new Operator("orange", "Orange"));
        etisalat = operators.save(new Operator("etisalat", "Etisalat"));
        ranges.save(new NumberRange(vodafone, "01000000000", "01099999999"));
        ranges.save(new NumberRange(etisalat, "01100000000", "01199999999"));
        ranges.save(new NumberRange(orange, "01200000000", "01299999999"));
    }

    // ---------------------------------------------------------------- happy path

    @Test
    void createsAPendingRequestWithTheDonorFromTheRange() {
        PortingRequest created = service.create("orange", VODAFONE_NUMBER);

        assertThat(created.getId()).isNotNull();
        assertThat(created.getStatus()).isEqualTo(PortingStatus.PENDING);
        assertThat(created.getPhoneNumber()).isEqualTo(VODAFONE_NUMBER);
        assertThat(created.getRecipientOperator().getCode()).isEqualTo("orange");
        assertThat(created.getDonorOperator().getCode()).isEqualTo("vodafone");
        assertThat(created.getCreatedAt())
                .isEqualTo(LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC));
        assertThat(created.getDecidedAt()).isNull();
    }

    @Test
    void operatorCodeIsMatchedIgnoringCase() {
        PortingRequest created = service.create("Orange", VODAFONE_NUMBER);

        assertThat(created.getRecipientOperator().getCode()).isEqualTo("orange");
    }

    @Test
    void donorIsTheCurrentHolderWhenTheNumberWasPortedBefore() {
        portedNumbers.save(new PortedNumber(VODAFONE_NUMBER, orange));

        PortingRequest created = service.create("etisalat", VODAFONE_NUMBER);

        assertThat(created.getDonorOperator().getCode()).isEqualTo("orange");
    }

    // ---------------------------------------------------------------- rejections: nothing is stored

    @ParameterizedTest
    @NullAndEmptySource
    @ValueSource(strings = {"0100000000", "010000000011", "01a00000001", "+2010000000", " 01000000001"})
    void rejectsAMalformedNumber(String number) {
        assertThatThrownBy(() -> service.create("orange", number))
                .isInstanceOf(InvalidPhoneNumberException.class);
        assertThat(requests.count()).isZero();
    }

    @Test
    void rejectsANumberInNoOperatorRange() {
        assertThatThrownBy(() -> service.create("orange", OUTSIDE_ANY_RANGE))
                .isInstanceOf(NumberNotInAnyRangeException.class);
        assertThat(requests.count()).isZero();
    }

    @ParameterizedTest
    @NullAndEmptySource
    @ValueSource(strings = {"telenor", "  "})
    void rejectsAnUnknownOrMissingOperator(String code) {
        assertThatThrownBy(() -> service.create(code, VODAFONE_NUMBER))
                .isInstanceOf(UnknownOperatorException.class);
        assertThat(requests.count()).isZero();
    }

    @Test
    void rejectsWhenTheRecipientAlreadyHoldsTheNumberByRange() {
        assertThatThrownBy(() -> service.create("vodafone", VODAFONE_NUMBER))
                .isInstanceOf(RecipientAlreadyHoldsNumberException.class);
        assertThat(requests.count()).isZero();
    }

    @Test
    void rejectsWhenTheRecipientAlreadyHoldsTheNumberByPorting() {
        portedNumbers.save(new PortedNumber(VODAFONE_NUMBER, orange));

        assertThatThrownBy(() -> service.create("orange", VODAFONE_NUMBER))
                .isInstanceOf(RecipientAlreadyHoldsNumberException.class);
        assertThat(requests.count()).isZero();
    }

    @Test
    void rejectsASecondRequestWhileOneIsPending() {
        service.create("orange", VODAFONE_NUMBER);

        assertThatThrownBy(() -> service.create("etisalat", VODAFONE_NUMBER))
                .isInstanceOf(DuplicatePendingRequestException.class);
        assertThat(requests.count()).isEqualTo(1);
    }

    @Test
    void differentNumbersDoNotBlockEachOther() {
        service.create("orange", VODAFONE_NUMBER);
        service.create("vodafone", ORANGE_NUMBER);

        assertThat(requests.count()).isEqualTo(2);
    }

    // ---------------------------------------------------------------- expiry

    @Test
    void timeoutComesFromConfigurationAndIsTwoMinutes() {
        assertThat(properties.requestTimeout()).isEqualTo(Duration.ofMinutes(2));
    }

    @Test
    void requestStaysPendingBeforeTheTimeout() {
        PortingRequest created = service.create("orange", VODAFONE_NUMBER);
        clock.advance(Duration.ofSeconds(119));

        assertThat(service.cancelExpiredRequests()).isZero();

        assertThat(requests.findById(created.getId()).orElseThrow().getStatus())
                .isEqualTo(PortingStatus.PENDING);
    }

    @Test
    void sweepCancelsARequestOnceTheTimeoutHasPassed() {
        PortingRequest created = service.create("orange", VODAFONE_NUMBER);
        clock.advance(Duration.ofSeconds(121));

        assertThat(service.cancelExpiredRequests()).isEqualTo(1);

        PortingRequest reloaded = requests.findById(created.getId()).orElseThrow();
        assertThat(reloaded.getStatus()).isEqualTo(PortingStatus.CANCELED);
        assertThat(reloaded.getDecidedAt())
                .isEqualTo(LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC));
    }

    @Test
    void sweepOnlyTouchesExpiredRequests() {
        PortingRequest old = service.create("orange", VODAFONE_NUMBER);
        clock.advance(Duration.ofSeconds(100));
        PortingRequest fresh = service.create("vodafone", ORANGE_NUMBER);
        clock.advance(Duration.ofSeconds(30));

        assertThat(service.cancelExpiredRequests()).isEqualTo(1);

        assertThat(requests.findById(old.getId()).orElseThrow().getStatus()).isEqualTo(PortingStatus.CANCELED);
        assertThat(requests.findById(fresh.getId()).orElseThrow().getStatus()).isEqualTo(PortingStatus.PENDING);
    }

    @Test
    void anExpiredRequestThatWasNotSweptYetDoesNotBlockANewOne() {
        PortingRequest old = service.create("orange", VODAFONE_NUMBER);
        clock.advance(Duration.ofSeconds(121));

        PortingRequest again = service.create("etisalat", VODAFONE_NUMBER);

        assertThat(again.getStatus()).isEqualTo(PortingStatus.PENDING);
        assertThat(requests.findById(old.getId()).orElseThrow().getStatus()).isEqualTo(PortingStatus.CANCELED);
    }

    @Test
    void expiredPendingRequestsCanBeListed() {
        service.create("orange", VODAFONE_NUMBER);
        clock.advance(Duration.ofSeconds(121));
        LocalDateTime now = LocalDateTime.ofInstant(clock.instant(), ZoneOffset.UTC);

        assertThat(requests.findByStatusAndCreatedAtBefore(PortingStatus.PENDING, now.minus(properties.requestTimeout())))
                .hasSize(1);
    }
}
'@

Write-Host ''
Write-Host 'Done. Next:'
Write-Host '  .\mvnw.cmd test'
Write-Host '  docker compose up --build -d'
