# MNP Number Porting

> Mobile Number Portability between three operators

---

## 📖 Project Idea

**MNP Number Porting** moves a mobile number from one operator to another. Three operators are seeded, each with the range it owns: 010 Vodafone, 011 Etisalat, 012 Orange.

The recipient operator creates a porting request for a number it wants. The donor, the operator holding the number right now, accepts or rejects. If nobody answers in two minutes the request is cancelled. After an accept the number belongs to the recipient, and any operator can ask who holds it.

```mermaid
stateDiagram-v2
    [*] --> PENDING: create
    PENDING --> ACCEPTED: donor accepts
    PENDING --> REJECTED: donor rejects
    PENDING --> CANCELED: 2 minutes pass
    ACCEPTED --> [*]
    REJECTED --> [*]
    CANCELED --> [*]
    note right of CANCELED
        A status, not a delete. The row stays.
    end note
```

The system is a Spring Boot REST API, a MySQL schema and an Angular console, shipped as one Docker image and started with one command.

## 🔄 How a Port Works

```mermaid
sequenceDiagram
    participant V as Vodafone
    participant API as Spring Boot API
    participant O as Orange, the donor
    participant E as Etisalat
    V->>API: POST /api/v1/porting-requests<br/>organization: vodafone
    API-->>V: 201 PENDING, donor orange
    O->>API: POST /api/v1/porting-requests/1/accept<br/>organization: orange
    API-->>O: 200 ACCEPTED
    E->>API: GET /api/v1/numbers/01200000009/status<br/>organization: etisalat
    API-->>E: 200 currentOperator vodafone
```

## 🧱 Layers

```mermaid
flowchart TD
    B[Browser<br/>Angular console, hash routes] --> I[Organization interceptor<br/>reads the organization header]
    I --> C[Controllers<br/>/api/v1]
    C --> S[Service<br/>the porting rules]
    S --> R[Repositories]
    R --> DB[(MySQL 8.4)]
    SC[db/schema.sql<br/>tables, seed data, unique index on a pending number] -.->|creates| DB
```

## ❗ Assumptions (the brief was silent here)

- **"Orders" means porting requests.** One request is one number, the way the brief's example reads.
- **A phone number is exactly 11 digits.** The ranges and their owners are seed data in `db/schema.sql`.
- **Two minutes is the default timeout** (`MNP_PORTING_REQUEST_TIMEOUT`). A request is cancelled only when it is strictly older than the timeout, so one sitting at exactly two minutes is still PENDING.
- **Cancelled is a status, not a delete.** `CANCELED` keeps the history of the number.
- **A ported number keeps its `ported_number` row**, so the next request goes to the current holder.
- **I refuse a request for a number the caller already holds** with 422. An operator asking for its own number is a client bug.
- **Timestamps are local date-times with no zone**, from the server clock, which is UTC in the container. The console prints the value as it arrives. A production version would store an instant with a zone.
- **The console shows operator names, the API keeps the codes.** The picker is a stand-in for a login.
- **No pagination, notifications, audit trail or user management.** Each one changes the schema. Every value has a working default, so a fresh clone starts with no `.env` file at all.

---

## 🛠️ Tech Stack

### Backend

| Part | Choice |
|------|--------|
| Framework | Spring Boot 4.2.0 (REST, validation, actuator) |
| Language | Java 21 |
| Database | MySQL 8.4, `ddl-auto=validate` over `db/schema.sql` |
| Build | Maven wrapper (`./mvnw`, `.\mvnw.cmd`) |
| Tests | JUnit 5 on H2 with a mutable clock |
| Image | one image, three stages: Angular on Node 26, Maven on JDK 21, JRE 21 runtime |

### Frontend

| Part | Choice |
|------|--------|
| Framework | Angular 22.3.0, standalone components and signals |
| Styling | Plain CSS, no UI library |
| Routing | Hash routes |

### Containers

Docker Compose, two services: `mnp-mysql` and `mnp-app`.

## 📂 Repository Structure

```
mnp-number-porting/
├── db/schema.sql              # the only SQL: tables, keys, seed operators and ranges
├── docker-compose.yml         # MySQL and the app, healthchecks, a default for every value
├── Dockerfile                 # Angular build, Maven package, JRE runtime
├── pom.xml, mvnw, mvnw.cmd, .env.example
├── src/main/java/com/mnp/porting/
│   ├── common/                # one exception per rule, the error body, the handler
│   ├── config/                # the two durations
│   ├── number/                # ranges, ported numbers, donor resolution, status endpoint
│   ├── operator/              # the operator entity and repository
│   ├── portingrequest/        # entity, status, service, endpoints, expiry sweep
│   └── security/              # the organization header interceptor
├── src/main/resources/        # application.yml: datasource, JPA validate, port, durations
├── src/test/java/             # API tests through the real controllers, plus unit tests
└── frontend/src/app/          # api/ the four calls, pages/ the list and the form
```

## 🚀 How to Run

1. Install Docker Desktop, or Docker Engine with Compose v2, then open a terminal in the project root, the folder with `docker-compose.yml`. Nothing else is needed: Java, Maven and Node run inside the image build.
2. Run `docker compose up --build -d`
3. Wait for the first build, 5 to 10 minutes: it downloads the Maven and npm dependencies. A rebuild reuses both caches and takes 3 to 4 minutes.
4. Run `docker compose ps`. You want `mnp-mysql` and `mnp-app`, both healthy. The app starts after MySQL reports healthy, so give it about a minute.
5. Open http://localhost:8080/

If something looks wrong, `docker compose logs -f app`. To stop, `docker compose down` keeps the database volume, so the next start reuses your data; `docker compose down -v` also deletes the volume, and the schema and seed data are recreated on the next start.

## 🔌 Ports

| What | Address | Change it in `.env` |
|------|---------|---------------------|
| Web console and API | http://localhost:8080 | `APP_PORT` |
| MySQL from your machine | localhost:3307 | `MYSQL_HOST_PORT` |
| MySQL inside the Docker network | mysql:3306 | not configurable, on purpose |

I put MySQL on 3307 on the host so a MySQL already installed on the machine does not clash with the container. Inside the network the app always talks to `mysql:3306`, and I left that one hard-coded: it is the same in every environment.

## 🖥️ The Console

The API and the console are served by the same process, on the same port, from the same origin, so there is no CORS configuration anywhere in this project.

Open http://localhost:8080/ and try this:

1. The operator picker in the top right says Vodafone by default. That choice becomes the `organization` header on every API call, and it is remembered in the browser.
2. Go to **New request**, type `01200000009`, press **Create request**. The form reports: created as Vodafone, donor Orange, status PENDING. The donor was worked out from the number's range.
3. Open **Requests**. The row shows PENDING and the note "Waiting for Orange", with no buttons, because Vodafone is the recipient here.
4. Switch the picker to Orange. Accept and Reject now appear on that row, since Orange is the donor. Press Accept and confirm. The row becomes ACCEPTED.
5. Switch the picker to Etisalat. The accepted request is visible with no buttons, because every operator may see an accepted request.

---

## 🔗 The API

Every `/api` call needs the header `organization` with one of `vodafone`, `orange` or `etisalat`. The value is matched case-insensitively. That header is the only identification the API has.

The examples below are single-line so they paste into PowerShell, cmd, bash and zsh unchanged. On Windows use `curl.exe`; in PowerShell `curl` is an alias for `Invoke-WebRequest`, which does not take these flags.

### Create a request

    curl -i -X POST http://localhost:8080/api/v1/porting-requests -H "organization: vodafone" -H "Content-Type: application/json" -d "{\"phoneNumber\":\"01200000009\"}"

The caller becomes the recipient. Expected: 201, a `Location` header with the new URL, and

    {"id":1,"phoneNumber":"01200000009","recipient":"vodafone","donor":"orange","status":"PENDING","createdAt":"2026-12-06T20:15:31.123456","decidedAt":null}

Timestamps are ISO-8601 date-times without a zone, from the server clock. In the container that clock is UTC, so a request created at 22:15 in Cairo comes back as 20:15. Fractional seconds may be present.

### List what an operator may see

    curl -s http://localhost:8080/api/v1/porting-requests -H "organization: vodafone"

Expected: 200 and a JSON array, newest first. An operator sees its own requests in any status, as recipient or as donor, and every other operator's request only once it is ACCEPTED.

### Read one request

    curl -s http://localhost:8080/api/v1/porting-requests/1 -H "organization: orange"

Expected: 200 and the same object. A third operator asking about a request that is not accepted gets 403:

    {"status":403,"code":"OPERATOR_NOT_ALLOWED","message":"Only the recipient or the donor can view a request that is not accepted","fieldErrors":[]}

### Accept, as the donor

    curl -s -X POST http://localhost:8080/api/v1/porting-requests/1/accept -H "organization: orange"

Expected: 200, `"status":"ACCEPTED"`, and `decidedAt` filled in. The number now belongs to the recipient. Only the donor may call this, and only while the request is PENDING.

### Reject, as the donor

    curl -s -X POST http://localhost:8080/api/v1/porting-requests/1/reject -H "organization: orange"

Expected: 200, `"status":"REJECTED"`. The number stays with the donor.

### Who holds a number

    curl -s http://localhost:8080/api/v1/numbers/01200000009/status -H "organization: etisalat"

Expected after the accept above:

    {"phoneNumber":"01200000009","originalOperator":"orange","currentOperator":"vodafone","ported":true,"portingStatus":"ACCEPTED","pendingRequestId":null}

`originalOperator` is the owner of the range the number was issued in, `currentOperator` is who holds it now, and `portingStatus` is `NONE` if the number never had a request. Any known operator may ask about any number.

### The timeout

A PENDING request whose `createdAt` is strictly older than the timeout is cancelled. The state is checked every 10 seconds by a background task, and again before every create, read and decision, so an expired request never blocks a new one and never shows as PENDING.

To see it quickly, set the timeout to 20 seconds for a demo. Copy the example file first (`copy .env.example .env` on Windows, `cp .env.example .env` on macOS or Linux), edit `.env`, and set `MNP_PORTING_REQUEST_TIMEOUT=PT20S`. Start the stack again, create a request, wait 25 seconds, then ask for its status: `portingStatus` is `CANCELED` and `pendingRequestId` is null.

### Errors

Every error has the same body:

    {"status":409,"code":"DUPLICATE_PENDING_REQUEST","message":"Number 01200000009 already has a pending porting request","fieldErrors":[]}

`fieldErrors` is empty unless a field broke a validation rule, in which case it lists each field and its message.

| Situation | Status | Code |
| --- | --- | --- |
| No `organization` header, or an unknown operator | 401 | UNKNOWN_OPERATOR |
| `phoneNumber` in the body is not 11 digits | 400 | VALIDATION_FAILED, with fieldErrors |
| A malformed number on the status endpoint | 400 | INVALID_PHONE_NUMBER |
| Number is in no operator range | 400 | NUMBER_NOT_IN_ANY_RANGE |
| Body is not valid JSON | 400 | MALFORMED_REQUEST |
| Recipient already holds the number | 422 | RECIPIENT_ALREADY_HOLDS_NUMBER |
| A pending request already exists for the number | 409 | DUPLICATE_PENDING_REQUEST |
| Request is no longer PENDING | 409 | REQUEST_NOT_PENDING |
| Unknown request id | 404 | PORTING_REQUEST_NOT_FOUND |
| Caller may not see or decide this request | 403 | OPERATOR_NOT_ALLOWED |

Health, used by the container healthcheck:

    curl -s http://localhost:8080/actuator/health

## 🧪 How to Test

The backend suite runs on H2 with a mutable clock, so it needs no Docker and no MySQL.

1. Backend, 110 tests: `./mvnw test`
2. On Windows: `.\mvnw.cmd test`
3. Front end, 3 tests: `cd frontend`, then `npm install`, then `npm test -- --watch=false`. If PowerShell refuses to run npm because of its execution policy, use `npm.cmd` in place of `npm`; it is the same program without the blocked script.

The API tests go through the real controllers and the real header interceptor. The rest are unit tests on the service, the donor resolver and the number queries. The three front end tests are on the error-message helper, the only place the console builds text from an API error.

## ⚙️ Configuration

| Setting | Default | What it does |
|---------|---------|--------------|
| `APP_PORT` | 8080 | Host port for the console and the API |
| `MYSQL_HOST_PORT` | 3307 | Host port for MySQL |
| `MYSQL_ROOT_PASSWORD`, `MYSQL_DATABASE`, `MYSQL_USER`, `MYSQL_PASSWORD` | see `.env.example` | Local demo credentials only |
| `MNP_PORTING_REQUEST_TIMEOUT` | `PT2M` | How long a request may stay PENDING |
| `MNP_PORTING_CANCEL_CHECK_INTERVAL` | `PT10S` | How often the sweep looks for expired requests |

Both durations are ISO-8601 and live under `mnp.porting` in `application.yml`. `db/schema.sql` is the only SQL in the project: Compose mounts it read-only into `/docker-entrypoint-initdb.d/01-schema.sql`, so MySQL runs it once, when the data volume is empty, and skips it on every later start. That is why `ddl-auto=validate` is enough: the app checks the tables it finds and fails loudly if they do not match the entities.

## 🧠 Design Decisions

| Decision | Why | Example from this project |
|----------|-----|---------|
| The organization header is the only identification | The brief asked for no accounts, so the header names the caller and is trusted. Real login would sit in front of it. | Every call carries one line saying which operator is calling. If it says vodafone, the request belongs to Vodafone. If the line is missing, or says vodacom, the API answers 401 and does nothing. There are no passwords anywhere. |
| The header decides the recipient | A create call has no recipient field, so nobody can create a request on another operator's behalf. | Vodafone sends a create call for 01200000009 and never names a recipient. The request comes back with Vodafone as the recipient. There is no field in the call where Vodafone could type Orange instead. |
| The donor comes from the data, not the caller | The current holder is checked first and the original owner second, so a second port goes to whoever holds the number now. | 01200000009 starts at Orange. Vodafone takes it and Orange accepts. Etisalat now wants the same number, and the request goes to Vodafone, because Vodafone holds it. The 012 range still belongs to Orange, so a system that only read the ranges would send Etisalat to Orange, which no longer has the number. |
| The status endpoint answers the same for everyone | It exists so an operator can look before it asks, so the answer cannot depend on who is asking. | Etisalat and Vodafone both ask about 01200000009 and both get the same reply: Orange holds it, one request is pending, its id is 7. Same answer whoever asks. But only the two parties to that request can open it: the third operator gets 403. |
| Two guards against a double accept | The row is locked while a decision runs, and the database refuses a second live request for the same number. | One number, one live claim. Vodafone creates a request for 01200000009, and while it is pending Etisalat tries the same number: refused with 409, so the donor never faces two claims at once. And if the donor presses Accept twice, the second press is refused with 409 instead of moving the number twice. |
| Hash routes in the console | The console is static files in the jar, so the server never sees a path and a refresh works on any screen. | The reviewer opens the console, clicks into Requests, and presses F5. The address reads #/requests, the server is only ever asked for "/", and the same screen comes back. On a plain /requests address the refresh would return 404 on their machine. |
| The console and the API share one process | No CORS, no second container, one port to open. | The reviewer opens http://localhost:8080 and the console loads from that same address, so its calls to /api need no permission from the browser. There is no second port to open and no CORS setting to get right. |

**A request also expires when somebody looks at it.** The timer checks every 10 seconds, so it can be up to 10 seconds late. Every read and every create checks the clock as well, so the answer is never stale. That is why a read can change a row, and it is the price of never showing an expired request as PENDING.

Real case: a request created at 10:00:00. At 10:02:01 Etisalat asks about that number. The timer has not run yet, but the read cancels the request there and then, so Etisalat is told CANCELED. Without that check it would be told PENDING, and the timer would flip it nine seconds later.

---

## ⏳ Not Built

| Item | Status |
|------|--------|
| User accounts and login | ⏳ Planned. The header and the picker are the stand-in. |
| OAuth2 or mTLS in front of the header | ⏳ Planned |
| Pagination on the list endpoint | ⏳ Planned |
| Notifications and an audit trail | ⏳ Planned |
| Bulk porting, many numbers in one request | ⏳ Planned |
| Timestamps stored as instants with a zone | ⏳ Planned |
| One-command start with Docker Compose | ✅ Completed |
| The full request lifecycle: create, accept, reject, cancel | ✅ Completed |
| Number status lookup for any operator | ✅ Completed |
| Angular console with the operator picker | ✅ Completed |

There is no authentication. Any caller that reaches port 8080 can put any of the three names in the `organization` header and act as that operator.
