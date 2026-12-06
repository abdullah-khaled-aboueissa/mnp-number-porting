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
