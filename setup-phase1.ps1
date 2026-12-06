# Phase 1 infrastructure generator for the MNP porting project.
# Run once from inside the project folder (the one that contains pom.xml):
#   powershell -ExecutionPolicy Bypass -File .\setup-phase1.ps1
# Safe to run twice: every file is overwritten. Nothing is deleted.

$ErrorActionPreference = 'Stop'
$root = (Get-Location).Path

if (-not (Test-Path (Join-Path $root 'pom.xml'))) {
    throw "pom.xml not found in $root. Run this script from inside the project folder (the one with pom.xml)."
}

function Write-ProjectFile {
    param([string]$RelativePath, [string]$Content)
    $full = Join-Path $root $RelativePath
    $dir = Split-Path $full -Parent
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    # LF line endings and UTF-8 without BOM: Docker, MySQL and YAML all need this.
    $text = ($Content -replace "`r`n", "`n").TrimEnd("`n") + "`n"
    [System.IO.File]::WriteAllText($full, $text, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host "written: $RelativePath"
}

# ---------------------------------------------------------------- docker-compose.yml
Write-ProjectFile 'docker-compose.yml' @'
# Two services: MySQL and the Spring Boot app.
# Everything has a default, so "docker compose up --build" works with no .env file.
# To change a value, copy .env.example to .env and edit it.
services:
  mysql:
    image: mysql:8.4
    container_name: mnp-mysql
    restart: unless-stopped
    environment:
      MYSQL_ROOT_PASSWORD: ${MYSQL_ROOT_PASSWORD:-mnp_root_password}
      MYSQL_DATABASE: ${MYSQL_DATABASE:-mnp}
      MYSQL_USER: ${MYSQL_USER:-mnp}
      MYSQL_PASSWORD: ${MYSQL_PASSWORD:-mnp_password}
      TZ: UTC
    command: ["--character-set-server=utf8mb4", "--collation-server=utf8mb4_unicode_ci"]
    ports:
      # Host port 3307 so it does not clash with a MySQL already installed on the machine.
      - "${MYSQL_HOST_PORT:-3307}:3306"
    volumes:
      - mnp-mysql-data:/var/lib/mysql
      # Runs only when the data volume is empty (first start or after "docker compose down -v").
      - ./db/schema.sql:/docker-entrypoint-initdb.d/01-schema.sql:ro
    healthcheck:
      test: ["CMD-SHELL", "mysqladmin ping -h 127.0.0.1 -u root -p$$MYSQL_ROOT_PASSWORD --silent"]
      interval: 5s
      timeout: 5s
      retries: 30
      start_period: 30s

  app:
    build:
      context: .
      dockerfile: Dockerfile
    container_name: mnp-app
    restart: on-failure
    depends_on:
      mysql:
        condition: service_healthy
    environment:
      DB_HOST: mysql
      DB_PORT: 3306
      DB_NAME: ${MYSQL_DATABASE:-mnp}
      DB_USER: ${MYSQL_USER:-mnp}
      DB_PASSWORD: ${MYSQL_PASSWORD:-mnp_password}
      # Brief says 2 minutes. Set PT20S in .env only to make a demo quicker.
      MNP_PORTING_REQUEST_TIMEOUT: ${MNP_PORTING_REQUEST_TIMEOUT:-PT2M}
    ports:
      - "${APP_PORT:-8080}:8080"
    healthcheck:
      test: ["CMD-SHELL", "wget -qO- http://localhost:8080/actuator/health | grep -q UP"]
      interval: 10s
      timeout: 5s
      retries: 12
      start_period: 40s

volumes:
  mnp-mysql-data:
'@

# ---------------------------------------------------------------- Dockerfile
Write-ProjectFile 'Dockerfile' @'
# Stage 1: build the jar with Maven (JDK 21).
FROM maven:3.9-eclipse-temurin-21 AS build
WORKDIR /workspace
# Copy pom first so dependency download is cached until the pom changes.
COPY pom.xml .
RUN mvn -B -q dependency:go-offline
COPY src ./src
RUN mvn -B -q -DskipTests package \
    && cp target/*.jar /workspace/app.jar

# Stage 2: small runtime image with only a JRE 21.
FROM eclipse-temurin:21-jre-alpine
RUN addgroup -S mnp && adduser -S mnp -G mnp
WORKDIR /app
COPY --from=build /workspace/app.jar app.jar
USER mnp
EXPOSE 8080
ENTRYPOINT ["java", "-XX:MaxRAMPercentage=75", "-jar", "/app/app.jar"]
'@

# ---------------------------------------------------------------- .dockerignore
Write-ProjectFile '.dockerignore' @'
target/
.git/
.gitignore
.idea/
.vscode/
*.iml
.env
node_modules/
*.log
setup-phase1.ps1
README.md
'@

# ---------------------------------------------------------------- application.yml
Write-ProjectFile 'src/main/resources/application.yml' @'
spring:
  application:
    name: porting
  datasource:
    url: jdbc:mysql://${DB_HOST:localhost}:${DB_PORT:3306}/${DB_NAME:mnp}?useSSL=false&allowPublicKeyRetrieval=true&serverTimezone=UTC
    username: ${DB_USER:mnp}
    password: ${DB_PASSWORD:mnp_password}
  jpa:
    # The schema comes from db/schema.sql. Hibernate only checks it matches the entities.
    hibernate:
      ddl-auto: validate
    open-in-view: false
    properties:
      hibernate:
        jdbc:
          time_zone: UTC

server:
  port: 8080

management:
  endpoints:
    web:
      exposure:
        include: health
  endpoint:
    health:
      probes:
        enabled: true

# Project settings (read later by a @ConfigurationProperties class).
mnp:
  porting:
    # ISO-8601 duration. The brief says 2 minutes.
    request-timeout: ${MNP_PORTING_REQUEST_TIMEOUT:PT2M}
    # How often the background task looks for expired pending requests.
    cancel-check-interval: ${MNP_PORTING_CANCEL_CHECK_INTERVAL:PT10S}
'@

# ---------------------------------------------------------------- application-local.yml
Write-ProjectFile 'src/main/resources/application-local.yml' @'
# Use from the IDE with the "local" profile (SPRING_PROFILES_ACTIVE=local).
# Start only the database first:  docker compose up -d mysql
spring:
  datasource:
    url: jdbc:mysql://localhost:${MYSQL_HOST_PORT:3307}/${MYSQL_DATABASE:mnp}?useSSL=false&allowPublicKeyRetrieval=true&serverTimezone=UTC
    username: ${MYSQL_USER:mnp}
    password: ${MYSQL_PASSWORD:mnp_password}
  jpa:
    show-sql: true

mnp:
  porting:
    # Short value is handy while developing locally.
    request-timeout: ${MNP_PORTING_REQUEST_TIMEOUT:PT20S}

logging:
  level:
    com.mnp.porting: DEBUG
'@

# ---------------------------------------------------------------- db/schema.sql
Write-ProjectFile 'db/schema.sql' @'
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
'@

# ---------------------------------------------------------------- .env.example
Write-ProjectFile '.env.example' @'
# Copy this file to ".env" to change a value. Without a .env file the defaults below are used.
# These are local demo credentials only. Do not reuse them anywhere real.
MYSQL_ROOT_PASSWORD=mnp_root_password
MYSQL_DATABASE=mnp
MYSQL_USER=mnp
MYSQL_PASSWORD=mnp_password
# Port on your machine for MySQL (inside Docker it is always 3306).
MYSQL_HOST_PORT=3307
APP_PORT=8080
# Porting request timeout, ISO-8601. Brief says 2 minutes (PT2M). Use PT20S only for a quick demo.
MNP_PORTING_REQUEST_TIMEOUT=PT2M
'@

Write-Host ''
Write-Host 'Done. Next: docker compose down -v ; docker compose up --build'
Write-Host 'Then open http://localhost:8080/actuator/health  (expect {"status":"UP"})'
