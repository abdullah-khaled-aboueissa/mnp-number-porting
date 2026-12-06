package com.mnp.porting.number.web;

import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import com.mnp.porting.number.NumberStatusService;

@RestController
@RequestMapping("/api/v1/numbers")
public class NumberController {

    private final NumberStatusService service;

    public NumberController(NumberStatusService service) {
        this.service = service;
    }

    /** Any known operator (valid organization header) may ask about any number. */
    @GetMapping("/{phoneNumber}/status")
    public NumberStatusResponse status(@PathVariable String phoneNumber) {
        return NumberStatusResponse.from(service.statusOf(phoneNumber));
    }
}
