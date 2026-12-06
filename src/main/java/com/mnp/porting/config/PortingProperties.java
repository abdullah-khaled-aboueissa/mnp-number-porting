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
