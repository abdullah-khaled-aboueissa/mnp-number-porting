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
