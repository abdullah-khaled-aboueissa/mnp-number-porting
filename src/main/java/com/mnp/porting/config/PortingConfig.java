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
