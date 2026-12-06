package com.mnp.porting.security;

import org.springframework.stereotype.Component;
import org.springframework.web.servlet.HandlerInterceptor;

import com.mnp.porting.common.UnknownOperatorException;
import com.mnp.porting.operator.Operator;
import com.mnp.porting.operator.OperatorRepository;

import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;

/**
 * Mock authentication from the brief: the "organization" header names the calling operator.
 * A missing or unknown value is rejected (401). A known operator is stored on the request,
 * and controllers read it with @RequestAttribute("currentOperator").
 */
@Component
public class OrganizationInterceptor implements HandlerInterceptor {

    public static final String HEADER = "organization";

    /** Name of the request attribute that holds the calling Operator. Must stay a plain constant. */
    public static final String CURRENT_OPERATOR = "currentOperator";

    private final OperatorRepository operators;

    public OrganizationInterceptor(OperatorRepository operators) {
        this.operators = operators;
    }

    @Override
    public boolean preHandle(HttpServletRequest request, HttpServletResponse response, Object handler) {
        if ("OPTIONS".equalsIgnoreCase(request.getMethod())) {
            return true;
        }
        String value = request.getHeader(HEADER);
        if (value == null || value.isBlank()) {
            throw new UnknownOperatorException(null);
        }
        Operator operator = operators.findByCodeIgnoreCase(value.trim())
                .orElseThrow(() -> new UnknownOperatorException(value));
        request.setAttribute(CURRENT_OPERATOR, operator);
        return true;
    }
}
