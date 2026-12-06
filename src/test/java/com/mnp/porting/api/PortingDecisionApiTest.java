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
