package com.mnp.porting.portingrequest;

import java.time.LocalDateTime;
import java.util.List;
import java.util.Optional;

import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Modifying;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

public interface PortingRequestRepository extends JpaRepository<PortingRequest, Long> {

    /** True if the number has a request in the given status (used with PENDING). */
    boolean existsByPhoneNumberAndStatus(String phoneNumber, PortingStatus status);

    /** The newest request for a number (ties broken by id), if any. */
    Optional<PortingRequest> findFirstByPhoneNumberOrderByCreatedAtDescIdDesc(String phoneNumber);

    /** Requests in a status that were created before the cutoff (used with PENDING to list expired ones). */
    List<PortingRequest> findByStatusAndCreatedAtBefore(PortingStatus status, LocalDateTime cutoff);

    @Modifying(flushAutomatically = true, clearAutomatically = true)
    @Query("update PortingRequest r set r.status = :to, r.decidedAt = :now "
            + "where r.status = :from and r.createdAt < :cutoff")
    int changeStatusCreatedBefore(@Param("from") PortingStatus from,
                                  @Param("to") PortingStatus to,
                                  @Param("now") LocalDateTime now,
                                  @Param("cutoff") LocalDateTime cutoff);

    /** Cancels every PENDING request created before the cutoff. Returns how many changed. */
    default int cancelPendingCreatedBefore(LocalDateTime cutoff, LocalDateTime now) {
        return changeStatusCreatedBefore(PortingStatus.PENDING, PortingStatus.CANCELED, now, cutoff);
    }
}
