# Phase 4b generator for the MNP porting project: the list endpoint.
# Adds GET /api/v1/porting-requests (newest first, visible requests only).
# Run once from inside the project folder (the one with pom.xml):
#   powershell -ExecutionPolicy Bypass -File .\setup-phase4b.ps1
# Safe to run twice: every file is overwritten. No schema change.

$ErrorActionPreference = 'Stop'
$root = (Get-Location).Path

if (-not (Test-Path (Join-Path $root 'src/main/java/com/mnp/porting/common/RequestNotPendingException.java'))) {
    throw "Phase 4 files not found. Run setup-phase4.ps1 first, from inside the project folder."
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

# Replaces the Phase 4 file. The "who may see a request" rule now lives in ONE place, the VISIBLE_TO
# text below, and both the list query and the single-request check use it.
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

import com.mnp.porting.operator.Operator;

import jakarta.persistence.LockModeType;

public interface PortingRequestRepository extends JpaRepository<PortingRequest, Long> {

    /**
     * The single definition of who may see a request (brief, acceptance point 4):
     * the recipient and the donor always, every other operator only once it is ACCEPTED.
     * Needs the parameter :operator.
     */
    String VISIBLE_TO = "(r.status = com.mnp.porting.portingrequest.PortingStatus.ACCEPTED"
            + " or r.recipientOperator = :operator or r.donorOperator = :operator)";

    /** Every request the operator may see, newest first. */
    @Query("select r from PortingRequest r where " + VISIBLE_TO + " order by r.createdAt desc, r.id desc")
    List<PortingRequest> findVisibleTo(@Param("operator") Operator operator);

    /** 1 if the operator may see this request, otherwise 0. */
    @Query("select count(r) from PortingRequest r where r.id = :id and " + VISIBLE_TO)
    long countVisibleTo(@Param("id") Long id, @Param("operator") Operator operator);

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

# Replaces the Phase 4 service: adds listVisibleTo and makes getVisibleTo use the shared visibility rule.
Write-ProjectFile "$main/portingrequest/PortingRequestService.java" @'
package com.mnp.porting.portingrequest;

import java.time.Clock;
import java.time.LocalDateTime;
import java.util.List;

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

/** Business rules for porting requests: create, expire, view, list, accept and reject. */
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
     * Returns one request if the caller may see it (rule: PortingRequestRepository.VISIBLE_TO).
     * 404 if the id does not exist, 403 if it exists but the caller may not see it.
     */
    @Transactional
    public PortingRequest getVisibleTo(Long id, Operator caller) {
        cancelExpiredRequests();
        PortingRequest request = requests.findById(id)
                .orElseThrow(() -> new PortingRequestNotFoundException(id));
        if (requests.countVisibleTo(id, caller) == 0) {
            throw new OperatorNotAllowedException(
                    "Only the recipient or the donor can view a request that is not accepted");
        }
        return request;
    }

    /** Every request the caller may see (rule: PortingRequestRepository.VISIBLE_TO), newest first. */
    @Transactional
    public List<PortingRequest> listVisibleTo(Operator caller) {
        cancelExpiredRequests();
        return requests.findVisibleTo(caller);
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
     * Called by the background sweep and before create, view, list and decide.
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
        if (!request.getDonorOperator().getId().equals(caller.getId())) {
            throw new OperatorNotAllowedException("Only the donor operator can accept or reject a request");
        }
        return request;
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

# Replaces the Phase 4 controller: adds GET (list) on the collection URL.
Write-ProjectFile "$main/portingrequest/web/PortingRequestController.java" @'
package com.mnp.porting.portingrequest.web;

import java.net.URI;
import java.util.List;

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

    /**
     * Lists the requests the caller may see, newest first: its own (as recipient or donor) in any
     * status, and everyone else's only once accepted.
     */
    @GetMapping
    public List<PortingRequestResponse> list(
            @RequestAttribute(OrganizationInterceptor.CURRENT_OPERATOR) Operator caller) {
        return service.listVisibleTo(caller).stream()
                .map(PortingRequestResponse::from)
                .toList();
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

Write-ProjectFile "$test/api/PortingListApiTest.java" @'
package com.mnp.porting.api;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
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
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.context.WebApplicationContext;

import com.mnp.porting.number.NumberRange;
import com.mnp.porting.number.NumberRangeRepository;
import com.mnp.porting.operator.Operator;
import com.mnp.porting.operator.OperatorRepository;
import com.mnp.porting.portingrequest.PortingRequest;
import com.mnp.porting.portingrequest.PortingRequestRepository;
import com.mnp.porting.portingrequest.PortingStatus;
import com.mnp.porting.support.MutableClock;

/** GET /api/v1/porting-requests: who sees what, and in which order. */
@SpringBootTest(properties = "spring.datasource.url=jdbc:h2:mem:mnp-list;MODE=MySQL;DB_CLOSE_DELAY=-1")
@ActiveProfiles("test")
@Transactional
class PortingListApiTest {

    // Fake numbers inside the ranges from the brief.
    private static final String VODAFONE_1 = "01000000001";
    private static final String VODAFONE_2 = "01000000002";
    private static final String VODAFONE_4 = "01000000004";
    private static final String ETISALAT_1 = "01100000001";
    private static final String ORANGE_1 = "01200000001";

    private static final String BASE = "/api/v1/porting-requests";
    private static final Pattern ID_FIELD = Pattern.compile("\"id\":(\\d+)");
    private static final String[] OPERATORS = {"vodafone", "orange", "etisalat"};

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
    private PortingRequestRepository requests;

    @Autowired
    private MutableClock clock;

    private MockMvc mvc;

    @BeforeEach
    void setUp() {
        mvc = MockMvcBuilders.webAppContextSetup(context).build();
        Operator vodafone = operators.save(new Operator("vodafone", "Vodafone"));
        Operator orange = operators.save(new Operator("orange", "Orange"));
        Operator etisalat = operators.save(new Operator("etisalat", "Etisalat"));
        ranges.save(new NumberRange(vodafone, "01000000000", "01099999999"));
        ranges.save(new NumberRange(etisalat, "01100000000", "01199999999"));
        ranges.save(new NumberRange(orange, "01200000000", "01299999999"));
    }

    // ---------------------------------------------------------------- helpers

    private long createPending(String recipient, String number) throws Exception {
        String body = mvc.perform(post(BASE)
                        .header("organization", recipient)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"phoneNumber\":\"" + number + "\"}"))
                .andExpect(status().isCreated())
                .andReturn().getResponse().getContentAsString();
        Matcher m = ID_FIELD.matcher(body);
        assertThat(m.find()).isTrue();
        return Long.parseLong(m.group(1));
    }

    private void decide(String donor, long id, String action) throws Exception {
        mvc.perform(post(BASE + "/" + id + "/" + action).header("organization", donor))
                .andExpect(status().isOk());
    }

    /** Ids in the order the list endpoint returned them. */
    private List<Long> listIds(String organization) throws Exception {
        String body = mvc.perform(get(BASE).header("organization", organization))
                .andExpect(status().isOk())
                .andReturn().getResponse().getContentAsString();
        List<Long> ids = new ArrayList<>();
        Matcher m = ID_FIELD.matcher(body);
        while (m.find()) {
            ids.add(Long.parseLong(m.group(1)));
        }
        return ids;
    }

    // ---------------------------------------------------------------- tests

    @Test
    void emptyListIsAnEmptyJsonArray() throws Exception {
        mvc.perform(get(BASE).header("organization", "orange"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$").isArray())
                .andExpect(jsonPath("$").isEmpty());
    }

    @Test
    void eachOperatorSeesItsOwnRequestsNewestFirst() throws Exception {
        long a = createPending("orange", VODAFONE_1);      // recipient orange, donor vodafone
        clock.advance(Duration.ofSeconds(10));
        long b = createPending("etisalat", ORANGE_1);      // recipient etisalat, donor orange
        clock.advance(Duration.ofSeconds(10));
        long c = createPending("vodafone", ETISALAT_1);    // recipient vodafone, donor etisalat

        assertThat(listIds("vodafone")).containsExactly(c, a);
        assertThat(listIds("orange")).containsExactly(b, a);
        assertThat(listIds("etisalat")).containsExactly(c, b);
    }

    @Test
    void listItemsHaveTheSameShapeAsASingleRequest() throws Exception {
        long id = createPending("orange", VODAFONE_1);

        mvc.perform(get(BASE).header("organization", "vodafone"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$[0].id").value((int) id))
                .andExpect(jsonPath("$[0].phoneNumber").value(VODAFONE_1))
                .andExpect(jsonPath("$[0].recipient").value("orange"))
                .andExpect(jsonPath("$[0].donor").value("vodafone"))
                .andExpect(jsonPath("$[0].status").value("PENDING"))
                .andExpect(jsonPath("$[0].createdAt").isNotEmpty())
                .andExpect(jsonPath("$[0].decidedAt").isEmpty());
    }

    @Test
    void requestsCreatedAtTheSameInstantAreOrderedByIdDescending() throws Exception {
        long first = createPending("orange", VODAFONE_1);
        long second = createPending("orange", VODAFONE_2);

        assertThat(second).isGreaterThan(first);
        assertThat(listIds("orange")).containsExactly(second, first);
    }

    @Test
    void anotherOperatorSeesARequestOnlyOnceItIsAccepted() throws Exception {
        long a = createPending("orange", VODAFONE_1);
        assertThat(listIds("etisalat")).isEmpty();

        decide("vodafone", a, "accept");

        assertThat(listIds("etisalat")).containsExactly(a);
    }

    @Test
    void anotherOperatorNeverSeesARejectedRequest() throws Exception {
        long a = createPending("orange", VODAFONE_1);
        decide("vodafone", a, "reject");

        assertThat(listIds("etisalat")).isEmpty();
        assertThat(listIds("orange")).containsExactly(a);
        assertThat(listIds("vodafone")).containsExactly(a);
    }

    @Test
    void anExpiredRequestIsListedAsCanceledForItsPartiesOnly() throws Exception {
        long a = createPending("orange", VODAFONE_1);
        clock.advance(Duration.ofSeconds(121));

        mvc.perform(get(BASE).header("organization", "orange"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$[0].id").value((int) a))
                .andExpect(jsonPath("$[0].status").value("CANCELED"));
        assertThat(listIds("etisalat")).isEmpty();
    }

    /**
     * Mixed statuses. For each operator the list must equal the brief's rule written out in plain Java:
     * recipient or donor in any status, everyone else only ACCEPTED. Newest first.
     */
    @Test
    void listMatchesTheBriefsRuleForEveryOperatorAndStatus() throws Exception {
        createPending("orange", VODAFONE_4);                       // will expire: CANCELED
        clock.advance(Duration.ofSeconds(121));
        long accepted = createPending("etisalat", VODAFONE_1);     // donor vodafone
        decide("vodafone", accepted, "accept");
        clock.advance(Duration.ofSeconds(5));
        long rejected = createPending("orange", ETISALAT_1);       // donor etisalat
        decide("etisalat", rejected, "reject");
        clock.advance(Duration.ofSeconds(5));
        createPending("vodafone", ORANGE_1);                       // stays PENDING

        List<PortingRequest> all = requests.findAll();
        assertThat(all).extracting(PortingRequest::getStatus)
                .containsExactlyInAnyOrder(PortingStatus.CANCELED, PortingStatus.ACCEPTED,
                        PortingStatus.REJECTED, PortingStatus.PENDING);

        for (String org : OPERATORS) {
            List<Long> expected = all.stream()
                    .filter(r -> r.getStatus() == PortingStatus.ACCEPTED
                            || r.getRecipientOperator().getCode().equals(org)
                            || r.getDonorOperator().getCode().equals(org))
                    .sorted(Comparator.comparing(PortingRequest::getCreatedAt)
                            .thenComparing(PortingRequest::getId)
                            .reversed())
                    .map(PortingRequest::getId)
                    .toList();
            assertThat(listIds(org)).as("list for " + org).containsExactlyElementsOf(expected);
        }
    }

    @Test
    void listWithoutTheHeaderIs401() throws Exception {
        mvc.perform(get(BASE))
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.code").value("UNKNOWN_OPERATOR"));
    }

    @Test
    void listWithAnUnknownOperatorIs401() throws Exception {
        mvc.perform(get(BASE).header("organization", "telenor"))
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.code").value("UNKNOWN_OPERATOR"));
    }

    @Test
    void singleRequestAndListAgreeOnWhatAnOperatorMaySee() throws Exception {
        long a = createPending("orange", VODAFONE_1);

        for (String org : OPERATORS) {
            boolean inList = listIds(org).contains(a);
            int expectedStatus = inList ? 200 : 403;
            mvc.perform(get(BASE + "/" + a).header("organization", org))
                    .andExpect(status().is(expectedStatus));
        }
    }
}
'@

# ---------------------------------------------------------------- test fix
# The list endpoint added a GET on the collection, so the old 405 test now hits a real mapping.
# It checks PUT on the collection instead.
Write-ProjectFile "$test/api/PortingApiTest.java" @'
package com.mnp.porting.api;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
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
        mvc.perform(put(CREATE_URL).header("organization", "orange"))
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
