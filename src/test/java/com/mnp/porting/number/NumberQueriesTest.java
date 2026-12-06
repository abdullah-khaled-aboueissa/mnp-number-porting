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
