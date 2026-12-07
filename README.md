# MNP Number Porting

A mobile number porting system for three operators. It is a Spring Boot REST API, a MySQL schema and an
Angular console, shipped as one Docker image and started with one command.

An operator asks to take over a number that belongs to another operator. The owner of the number, the
donor, accepts or rejects the request. If nobody decides within two minutes the request is cancelled. An
accepted number changes hands, and any operator can then ask which operator holds it.

## Requirements

Docker Desktop, or Docker Engine with Compose v2. Nothing else is needed to run the system: Java, Maven
and Node all run inside the image build.

For working on the front end alone you also want Node 26 and npm.

## Run it

    docker compose up --build -d

Then open http://localhost:8080/

The first build downloads the Maven and npm dependencies and takes about 5 to 10 minutes. A rebuild after
a code change reuses both caches and takes 3 to 4 minutes.

Check that both containers are up:

    docker compose ps

You want `mnp-mysql` and `mnp-app`, both healthy. The app starts after MySQL reports healthy, so give it
about a minute.

Logs, if something looks wrong:

    docker compose logs -f app

## Stop it

    docker compose down

That stops and removes the containers and keeps the database. The next start reuses it.

    docker compose down -v

That also deletes the database volume. The schema and the seed data are recreated on the next start.

## Ports

| What | Address | Change it in .env |
| --- | --- | --- |
| Web console and API | http://localhost:8080 | APP_PORT |
| MySQL from your machine | localhost:3307 | MYSQL_HOST_PORT |
| MySQL inside the Docker network | mysql:3306 | not configurable, on purpose |

Port 3307 is used on the host so a MySQL already installed on your machine does not clash. Inside the
network the app always talks to `mysql:3306`.

## The console

The same process serves the API and the console, so there is nothing to configure between them and no
CORS setup anywhere.

Open http://localhost:8080/ and you get the console:

1. The operator picker in the top right says Vodafone by default. That choice is the `organization`
   header on every API call, and it is remembered in the browser.
2. New request, type `01200000009`, Create request. The form reports: created as Vodafone, donor Orange,
   status PENDING. The donor was worked out from the number's range.
3. Requests shows the row with status PENDING and the note "Waiting for Orange", with no buttons,
   because Vodafone is the recipient here.
4. Switch the picker to Orange. Accept and Reject appear on that row, since Orange is the donor. Press
   Accept and confirm. The row becomes ACCEPTED.
5. Switch the picker to Etisalat. The accepted request is visible with no buttons, because every operator
   may see an accepted request.

Routes are the hash kind, `#/requests` and `#/requests/new`, so the server never has to rewrite a path
and a refresh on any screen works.

## The API

Every `/api` call needs the header `organization` with one of `vodafone`, `orange` or `etisalat`. The
value is matched case-insensitively. That header is the only identification the API has.

The examples below are single-line so they paste into PowerShell, cmd, bash and zsh unchanged. On Windows
use `curl.exe`; in PowerShell `curl` is an alias for `Invoke-WebRequest`, which does not take these flags.

Number ranges, from the brief:

| Prefix | Operator |
| --- | --- |
| 010 | Vodafone |
| 011 | Etisalat |
| 012 | Orange |

### Create a request

    curl -i -X POST http://localhost:8080/api/v1/porting-requests -H "organization: vodafone" -H "Content-Type: application/json" -d "{\"phoneNumber\":\"01200000009\"}"

The caller becomes the recipient. Expected: 201, a `Location` header with the new URL, and

    {"id":1,"phoneNumber":"01200000009","recipient":"vodafone","donor":"orange","status":"PENDING","createdAt":"2026-12-06T20:15:31.123456","decidedAt":null}

Timestamps are ISO-8601 date-times without a zone, taken from the server clock. In the container
that clock is UTC, so a request created at 22:15 in Cairo comes back as 20:15. Fractional seconds may
be present.

### List what an operator may see

    curl -s http://localhost:8080/api/v1/porting-requests -H "organization: vodafone"

Expected: 200 and a JSON array, newest first. An operator sees its own requests in any status, as
recipient or as donor, and every other operator's request only once it is ACCEPTED.

### Read one request

    curl -s http://localhost:8080/api/v1/porting-requests/1 -H "organization: orange"

Expected: 200 and the same object. A third operator asking about a request that is not accepted gets 403:

    {"status":403,"code":"OPERATOR_NOT_ALLOWED","message":"Only the recipient or the donor can view a request that is not accepted","fieldErrors":[]}

### Accept, as the donor

    curl -s -X POST http://localhost:8080/api/v1/porting-requests/1/accept -H "organization: orange"

Expected: 200, `"status":"ACCEPTED"`, and `decidedAt` filled in. The number now belongs to the recipient.
Only the donor may call this, and only while the request is PENDING.

### Reject, as the donor

    curl -s -X POST http://localhost:8080/api/v1/porting-requests/1/reject -H "organization: orange"

Expected: 200, `"status":"REJECTED"`. The number stays with the donor.

### Who holds a number

    curl -s http://localhost:8080/api/v1/numbers/01200000009/status -H "organization: etisalat"

Expected after the accept above:

    {"phoneNumber":"01200000009","originalOperator":"orange","currentOperator":"vodafone","ported":true,"portingStatus":"ACCEPTED","pendingRequestId":null}

`originalOperator` is the owner of the range the number was issued in, `currentOperator` is who holds it
now, and `portingStatus` is `NONE` if the number never had a request. Any known operator may ask about any
number.

### The timeout

A PENDING request whose `createdAt` is strictly older than the timeout is cancelled. The state is checked
every 10 seconds by a background task, and again before every create, read and decision, so an expired
request never blocks a new one and never shows as PENDING.

To see it quickly, set the timeout to 20 seconds for a demo. Copy the example file first: `copy
.env.example .env` on Windows, `cp .env.example .env` on macOS or Linux. Then edit `.env` and set
`MNP_PORTING_REQUEST_TIMEOUT=PT20S`, and start the stack again. Create a request, wait 25 seconds, then
ask for its status: `portingStatus` is `CANCELED` and `pendingRequestId` is null.

### Errors

Every error has the same body:

    {"status":409,"code":"DUPLICATE_PENDING_REQUEST","message":"Number 01200000009 already has a pending porting request","fieldErrors":[]}

`fieldErrors` is empty unless a field broke a validation rule, in which case it lists each field and its
message.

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

## Tests

Backend, 110 tests, on H2 with a mutable clock, no Docker and no MySQL needed:

    ./mvnw test

On Windows:

    .\mvnw.cmd test

Front end, 3 tests:

    cd frontend
    npm install
    npm test -- --watch=false

On Windows, if PowerShell refuses to run npm because of its execution policy, use `npm.cmd` in place of
`npm`: the wrapper is the same program without the blocked script.

## Versions

| Part | Version |
| --- | --- |
| Spring Boot | 4.2.0 |
| Java | 21 |
| Angular | 22.3.0 |
| Node in the build image | 26 |
| MySQL | 8.4 |

There is one image. The Node stage builds the console, the Maven stage copies the built files into
`src/main/resources/static` and packages the jar, and the runtime image is a JRE that starts the jar. The
console therefore comes out of the jar at `/`, and `/api` is the same process, the same port and the same
origin.

## Design decisions

**The organization header is the only identification.** The brief asked for a system between three
operators and did not ask for user accounts, so the header names the caller and is trusted. Every rule
about who may do what is then enforced against that caller. A real deployment would put OAuth2 or mTLS in
front of this and derive the operator from the token; the service layer already takes the caller as an
argument, so that change would stay at the edge.

**The header decides the recipient.** A create call has no recipient field. The operator making the call
is the one that wants the number, which makes it impossible to create a request on someone else's behalf
by accident.

**The donor is resolved from the data, not the caller.** The current holder of a number is looked up in
`ported_number` first and falls back to the static `number_range` table. That is what makes a second port
work: after the first port, the range owner is no longer the holder, and the range table alone would send
the request to the wrong operator.

**Expiry is lazy as well as scheduled.** The background task runs every 10 seconds, and every read and
every create also cancels expired rows before answering. That means a GET can write. It is deliberate: it
is what makes the timeout visible immediately rather than up to 10 seconds later, and it keeps the state
consistent for a client that reads right after a request expires. The cost is a write on some reads.

**The status endpoint shows the current holder to any operator.** Checking who holds a number before
requesting it is the reason the endpoint exists, so the answer cannot depend on who asks. For the same
reason `pendingRequestId` is visible to any operator: `portingStatus` already says a request is pending,
so hiding the id would hide nothing and would only make the client do a second lookup.

**One rule for who may see a request.** The list query and the single-request check share the same
condition, `VISIBLE_TO` in `PortingRequestRepository`, so they cannot drift apart.

**Two guards against a double accept.** A decision locks the request row for the length of the
transaction, and the database has a unique index on a number while a request is pending. A second accept,
or two creates for the same number at the same moment, cannot both win.

**One error shape.** Every failure returns `status`, `code`, `message` and `fieldErrors`, so the console
shows the API's own words instead of guessing.

**Hash routing in the console.** The console is served as static files from the jar. With hash routes,
`/` is the only path the server ever sees, so Spring needs no forwarding rule and no view controller, and
the image stays a single process.

## Assumptions where the brief was silent

- "Orders" in the brief means porting requests. There is no separate order concept.
- One request carries one number, as the brief's example does. Bulk porting is not supported.
- A phone number is exactly 11 digits. The three ranges and their owners come from the brief and are seed
  data in `db/schema.sql`.
- The timeout is two minutes by default, from `MNP_PORTING_REQUEST_TIMEOUT`. A request is cancelled when
  it is strictly older than the timeout, so a request at exactly two minutes is still pending.
- Cancelled is a status of its own, `CANCELED`, not a deletion. The history of a number is kept.
- A number that was ported keeps its `ported_number` row, and a later request goes to whoever holds it at
  that moment.
- A request for a number the caller already holds is refused with 422 rather than silently accepted.
- Timestamps are local date-times without a zone, taken from the server clock. In the container that clock
  is UTC, so a request created at 22:15 in Cairo is stored and returned as 20:15. The console prints the
  value as it arrives and does not convert it. A production version would store an instant with a zone.
- The console shows operator display names and keeps codes in the API. The picker is a stand-in for a
  login, since there are no accounts.
- No pagination on the list, no notifications, no audit trail and no user management. The brief did not
  ask for them and each would change the schema.
- Demo values are configurable: `APP_PORT`, `MYSQL_HOST_PORT`, the MySQL credentials, and the timeout. All
  have working defaults, so a fresh clone starts with no `.env` file at all.

## Project layout

    db/schema.sql              schema and seed data: three operators, three ranges
    docker-compose.yml         MySQL and the app, with healthchecks and defaults for every value
    Dockerfile                 three stages: Angular build, Maven package, JRE runtime
    .env.example               every setting that can be overridden, with the defaults
    pom.xml, mvnw, mvnw.cmd    Maven build

    src/main/java/com/mnp/porting/
      common/                  one exception per rule, the API error body, the exception handler
      config/                  the timeout settings
      number/                  number ranges, ported numbers, donor resolution, the status endpoint
      operator/                the operator entity and repository
      portingrequest/          the request entity, its status, the service, the endpoints, the sweep
      security/                the organization header interceptor and its registration

    src/main/resources/        application.yml: datasource, JPA validate, port, the two durations
    src/test/java/             API tests through the real controllers, plus unit tests

    frontend/                  Angular console
      src/app/api/             models, the four calls, the operator store, the header interceptor
      src/app/pages/           request list and create form
      proxy.conf.json          dev server: /api to localhost:8080, so no CORS is needed
