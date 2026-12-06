-- MNP porting schema and initial data.
-- Runs automatically on the first start of the MySQL container (empty data volume only).
-- Phone numbers are CHAR(11) text, never integers, because they start with 0.
-- Operator codes match the "organization" header values from the brief.

SET NAMES utf8mb4;

CREATE TABLE IF NOT EXISTS operator (
    id          TINYINT UNSIGNED NOT NULL AUTO_INCREMENT,
    code        VARCHAR(20)      NOT NULL COMMENT 'value of the organization header, lower case',
    name        VARCHAR(50)      NOT NULL,
    PRIMARY KEY (id),
    CONSTRAINT uq_operator_code UNIQUE (code)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4;

-- Number blocks an operator owns by default (before any porting).
CREATE TABLE IF NOT EXISTS number_range (
    id          INT UNSIGNED     NOT NULL AUTO_INCREMENT,
    operator_id TINYINT UNSIGNED NOT NULL,
    range_start CHAR(11)         NOT NULL,
    range_end   CHAR(11)         NOT NULL,
    PRIMARY KEY (id),
    CONSTRAINT fk_number_range_operator FOREIGN KEY (operator_id) REFERENCES operator (id),
    CONSTRAINT ck_number_range_order CHECK (range_start <= range_end),
    KEY ix_number_range_bounds (range_start, range_end),
    KEY ix_number_range_operator (operator_id)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4;

-- Only numbers that changed operator. No row means the range owner still holds the number.
CREATE TABLE IF NOT EXISTS ported_number (
    phone_number        CHAR(11)         NOT NULL,
    current_operator_id TINYINT UNSIGNED NOT NULL,
    updated_at          DATETIME(3)      NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    PRIMARY KEY (phone_number),
    CONSTRAINT fk_ported_number_operator FOREIGN KEY (current_operator_id) REFERENCES operator (id)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4;

CREATE TABLE IF NOT EXISTS porting_request (
    id                    BIGINT UNSIGNED  NOT NULL AUTO_INCREMENT,
    phone_number          CHAR(11)         NOT NULL,
    recipient_operator_id TINYINT UNSIGNED NOT NULL,
    donor_operator_id     TINYINT UNSIGNED NOT NULL,
    status                VARCHAR(10)      NOT NULL DEFAULT 'PENDING',
    created_at            DATETIME(3)      NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    decided_at            DATETIME(3)      NULL COMMENT 'when accepted, rejected or canceled',
    -- Equals the number while the request is PENDING, otherwise NULL.
    -- The unique index below means two pending requests for one number cannot exist,
    -- even if two calls arrive at the same moment. MySQL allows many NULLs in a unique index.
    pending_number        CHAR(11) GENERATED ALWAYS AS (CASE WHEN status = 'PENDING' THEN phone_number ELSE NULL END) STORED,
    PRIMARY KEY (id),
    CONSTRAINT uq_porting_request_pending_number UNIQUE (pending_number),
    CONSTRAINT fk_porting_request_recipient FOREIGN KEY (recipient_operator_id) REFERENCES operator (id),
    CONSTRAINT fk_porting_request_donor FOREIGN KEY (donor_operator_id) REFERENCES operator (id),
    CONSTRAINT ck_porting_request_status CHECK (status IN ('PENDING', 'ACCEPTED', 'REJECTED', 'CANCELED')),
    KEY ix_porting_request_phone (phone_number, created_at),
    KEY ix_porting_request_status_created (status, created_at),
    KEY ix_porting_request_recipient (recipient_operator_id),
    KEY ix_porting_request_donor (donor_operator_id)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4;

-- Initial data: the three operators and number ranges given in the task brief.
INSERT IGNORE INTO operator (id, code, name) VALUES
    (1, 'vodafone', 'Vodafone'),
    (2, 'orange',   'Orange'),
    (3, 'etisalat', 'Etisalat');

INSERT INTO number_range (id, operator_id, range_start, range_end) VALUES
    (1, 1, '01000000000', '01099999999'),
    (2, 3, '01100000000', '01199999999'),
    (3, 2, '01200000000', '01299999999')
ON DUPLICATE KEY UPDATE range_start = VALUES(range_start), range_end = VALUES(range_end);
