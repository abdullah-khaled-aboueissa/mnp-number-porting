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
