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
