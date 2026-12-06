package com.mnp.porting.number;

import org.hibernate.annotations.JdbcTypeCode;
import org.hibernate.type.SqlTypes;

import com.mnp.porting.operator.Operator;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.FetchType;
import jakarta.persistence.GeneratedValue;
import jakarta.persistence.GenerationType;
import jakarta.persistence.Id;
import jakarta.persistence.JoinColumn;
import jakarta.persistence.ManyToOne;
import jakarta.persistence.Table;

/** A block of numbers an operator owns by default. Both ends are included. Table: number_range. */
@Entity
@Table(name = "number_range")
public class NumberRange {

    @Id
    @GeneratedValue(strategy = GenerationType.IDENTITY)
    @Column(name = "id")
    private Integer id;

    @ManyToOne(fetch = FetchType.EAGER, optional = false)
    @JoinColumn(name = "operator_id", nullable = false)
    private Operator operator;

    @JdbcTypeCode(SqlTypes.CHAR)
    @Column(name = "range_start", nullable = false, length = 11)
    private String rangeStart;

    @JdbcTypeCode(SqlTypes.CHAR)
    @Column(name = "range_end", nullable = false, length = 11)
    private String rangeEnd;

    protected NumberRange() {
        // for JPA
    }

    public NumberRange(Operator operator, String rangeStart, String rangeEnd) {
        this.operator = operator;
        this.rangeStart = rangeStart;
        this.rangeEnd = rangeEnd;
    }

    public Integer getId() {
        return id;
    }

    public Operator getOperator() {
        return operator;
    }

    public String getRangeStart() {
        return rangeStart;
    }

    public String getRangeEnd() {
        return rangeEnd;
    }
}
