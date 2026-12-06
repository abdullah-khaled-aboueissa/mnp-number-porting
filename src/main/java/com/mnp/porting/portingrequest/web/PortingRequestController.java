package com.mnp.porting.portingrequest.web;

import java.net.URI;
import java.util.List;

import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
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

    /**
     * Lists the requests the caller may see, newest first: its own (as recipient or donor) in any
     * status, and everyone else's only once accepted.
     */
    @GetMapping
    public List<PortingRequestResponse> list(
            @RequestAttribute(OrganizationInterceptor.CURRENT_OPERATOR) Operator caller) {
        return service.listVisibleTo(caller).stream()
                .map(PortingRequestResponse::from)
                .toList();
    }

    /** Recipient and donor see the request in any status. Other operators see it only once accepted. */
    @GetMapping("/{id}")
    public PortingRequestResponse get(
            @RequestAttribute(OrganizationInterceptor.CURRENT_OPERATOR) Operator caller,
            @PathVariable Long id) {
        return PortingRequestResponse.from(service.getVisibleTo(id, caller));
    }

    /** Only the donor operator may accept. The number then belongs to the recipient. */
    @PostMapping("/{id}/accept")
    public PortingRequestResponse accept(
            @RequestAttribute(OrganizationInterceptor.CURRENT_OPERATOR) Operator caller,
            @PathVariable Long id) {
        return PortingRequestResponse.from(service.accept(id, caller));
    }

    /** Only the donor operator may reject. The number stays with the donor. */
    @PostMapping("/{id}/reject")
    public PortingRequestResponse reject(
            @RequestAttribute(OrganizationInterceptor.CURRENT_OPERATOR) Operator caller,
            @PathVariable Long id) {
        return PortingRequestResponse.from(service.reject(id, caller));
    }
}
