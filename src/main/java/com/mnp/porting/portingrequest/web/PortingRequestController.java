package com.mnp.porting.portingrequest.web;

import java.net.URI;

import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestAttribute;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.servlet.support.ServletUriComponentsBuilder;

import com.mnp.porting.operator.Operator;
import com.mnp.porting.portingrequest.PortingRequest;
import com.mnp.porting.portingrequest.PortingRequestService;
import com.mnp.porting.security.OrganizationInterceptor;

import jakarta.validation.Valid;

@RestController
@RequestMapping("/api/v1/porting-requests")
public class PortingRequestController {

    private final PortingRequestService service;

    public PortingRequestController(PortingRequestService service) {
        this.service = service;
    }

    /** The calling operator (from the organization header) becomes the recipient. */
    @PostMapping
    public ResponseEntity<PortingRequestResponse> create(
            @RequestAttribute(OrganizationInterceptor.CURRENT_OPERATOR) Operator recipient,
            @Valid @RequestBody CreatePortingRequest body) {
        PortingRequest created = service.create(recipient.getCode(), body.phoneNumber());
        URI location = ServletUriComponentsBuilder.fromCurrentRequest()
                .path("/{id}")
                .buildAndExpand(created.getId())
                .toUri();
        return ResponseEntity.created(location).body(PortingRequestResponse.from(created));
    }
}
