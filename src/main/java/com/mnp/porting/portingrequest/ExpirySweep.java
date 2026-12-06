package com.mnp.porting.portingrequest;

import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

/**
 * Background task from the brief: cancels PENDING requests that waited longer than the timeout.
 * It repeats with a pause of mnp.porting.cancel-check-interval between runs.
 */
@Component
public class ExpirySweep {

    private final PortingRequestService service;

    public ExpirySweep(PortingRequestService service) {
        this.service = service;
    }

    @Scheduled(fixedDelayString = "${mnp.porting.cancel-check-interval:PT10S}")
    public void cancelExpiredRequests() {
        service.cancelExpiredRequests();
    }
}
