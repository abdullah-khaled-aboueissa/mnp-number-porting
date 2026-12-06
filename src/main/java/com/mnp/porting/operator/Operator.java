package com.mnp.porting.operator;

import org.hibernate.annotations.JdbcTypeCode;
import org.hibernate.type.SqlTypes;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.GeneratedValue;
import jakarta.persistence.GenerationType;
import jakarta.persistence.Id;
import jakarta.persistence.Table;

/** A mobile network operator. Table: operator. */
@Entity
@Table(name = "operator")
public class Operator {

    @Id
    @GeneratedValue(strategy = GenerationType.IDENTITY)
    // The column is TINYINT UNSIGNED. This tells Hibernate's schema check to expect TINYINT.
    @JdbcTypeCode(SqlTypes.TINYINT)
    @Column(name = "id")
    private Short id;

    /** Lower case value of the organization header, for example "vodafone". */
    @Column(name = "code", nullable = false, length = 20)
    private String code;

    @Column(name = "name", nullable = false, length = 50)
    private String name;

    protected Operator() {
        // for JPA
    }

    public Operator(String code, String name) {
        this.code = code;
        this.name = name;
    }

    public Short getId() {
        return id;
    }

    public String getCode() {
        return code;
    }

    public String getName() {
        return name;
    }

    @Override
    public String toString() {
        return "Operator[" + code + "]";
    }
}
