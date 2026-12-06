package com.mnp.porting.portingrequest;

import java.time.LocalDateTime;
import java.util.List;
import java.util.Optional;

import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Lock;
import org.springframework.data.jpa.repository.Modifying;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

import com.mnp.porting.operator.Operator;

import jakarta.persistence.LockModeType;

public interface PortingRequestRepository extends JpaRepository<PortingRequest, Long> {

    /**
     * The single definition of who may see a request (brief, acceptance point 4):
     * the recipient and the donor always, every other operator only once it is ACCEPTED.
     * Needs the parameter :operator.
     */
    String VISIBLE_TO = "(r.status = com.mnp.porting.portingrequest.PortingStatus.ACCEPTED"
            + " or r.recipientOperator = :operator or r.donorOperator = :operator)";

    /** Every request the operator may see, newest first. */
    @Query("select r from PortingRequest r where " + VISIBLE_TO + " order by r.createdAt desc, r.id desc")
    List<PortingRequest> findVisibleTo(@Param("operator") Operator operator);

    /** 1 if the operator may see this request, otherwise 0. */
    @Query("select count(r) from PortingRequest r where r.id = :id and " + VISIBLE_TO)
    long countVisibleTo(@Param("id") Long id, @Param("operator") Operator operator);

    /** True if the number has a request in the given status (used with PENDING). */
    boolean existsByPhoneNumberAndStatus(String phoneNumber, PortingStatus status);

    /** The newest request for a number (ties broken by id), if any. */
    Optional<PortingRequest> findFirstByPhoneNumberOrderByCreatedAtDescIdDesc(String phoneNumber);

    /** Loads a request and locks its row until the transaction ends, for accept and reject. */
    @Lock(LockModeType.PESSIMISTIC_WRITE)
    @Query("select r from PortingRequest r where r.id = :id")
    Optional<PortingRequest> findByIdForUpdate(@Param("id") Long id);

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
