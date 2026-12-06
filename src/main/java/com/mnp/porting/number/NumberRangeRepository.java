package com.mnp.porting.number;

import java.util.List;

import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

public interface NumberRangeRepository extends JpaRepository<NumberRange, Integer> {

    /**
     * Ranges that contain the number (start and end included). Numbers are fixed-length text,
     * so text comparison gives the same answer as numeric comparison.
     */
    @Query("select r from NumberRange r where r.rangeStart <= :number and r.rangeEnd >= :number order by r.id")
    List<NumberRange> findContaining(@Param("number") String number);
}
