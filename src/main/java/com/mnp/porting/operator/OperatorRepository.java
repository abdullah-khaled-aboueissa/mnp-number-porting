package com.mnp.porting.operator;

import java.util.Optional;

import org.springframework.data.jpa.repository.JpaRepository;

public interface OperatorRepository extends JpaRepository<Operator, Short> {

    /** Finds an operator by its header code, ignoring case ("Orange" finds "orange"). */
    Optional<Operator> findByCodeIgnoreCase(String code);
}
