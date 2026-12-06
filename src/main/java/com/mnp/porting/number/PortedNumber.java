package com.mnp.porting.number;

import java.time.LocalDateTime;

import org.hibernate.annotations.JdbcTypeCode;
import org.hibernate.type.SqlTypes;

import com.mnp.porting.operator.Operator;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.FetchType;
import jakarta.persistence.Id;
import jakarta.persistence.JoinColumn;
import jakarta.persistence.ManyToOne;
import jakarta.persistence.Table;

/**
 * A number that moved to another operator. No row means the range owner still holds it.
 * Table: ported_number.
 */
@Entity
@Table(name = "ported_number")
public class PortedNumber {

    @Id
    @JdbcTypeCode(SqlTypes.CHAR)
    @Column(name = "phone_number", nullable = false, length = 11)
    private String phoneNumber;

    @ManyToOne(fetch = FetchType.EAGER, optional = false)
    @JoinColumn(name = "current_operator_id", nullable = false)
    private Operator currentOperator;

    /** Filled and updated by the database. Read only here. */
    @Column(name = "updated_at", insertable = false, updatable = false)
    private LocalDateTime updatedAt;

    protected PortedNumber() {
        // for JPA
    }

    public PortedNumber(String phoneNumber, Operator currentOperator) {
        this.phoneNumber = phoneNumber;
        this.currentOperator = currentOperator;
    }

    public String getPhoneNumber() {
        return phoneNumber;
    }

    public Operator getCurrentOperator() {
        return currentOperator;
    }

    public void setCurrentOperator(Operator currentOperator) {
        this.currentOperator = currentOperator;
    }

    public LocalDateTime getUpdatedAt() {
        return updatedAt;
    }
}
