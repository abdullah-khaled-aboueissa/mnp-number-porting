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
