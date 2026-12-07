# MNP Operator Console (Angular)

The GUI for the porting API. Angular 22, standalone components, no UI library. In production Spring
Boot serves the built files as static content; in development it runs on its own dev server.

## Run it in development

1. Start the backend from the project root: `docker compose up -d` (or `.\mvnw.cmd spring-boot:run`).
2. In `frontend`: `npm install`, then `npm start`.
3. Open http://localhost:4200.

`npm start` runs `ng serve --proxy-config proxy.conf.json`, so every `/api` call goes to
http://localhost:8080 and no CORS setup is needed.

## Build it

`npm run build` writes the app to `dist/frontend/browser/`. `npm test -- --watch=false` runs the
unit tests.

## What is where

- `src/app/api/` - the API client (models and the four calls), the operator store, the error text
  helper and the interceptor that adds the `organization` header to every `/api` call.
- `src/app/pages/request-list` - the table. Accept and Reject appear only to the donor operator and
  only on PENDING rows; everyone else sees who is being waited on.
- `src/app/pages/create-request` - the create form. The signed-in operator is the recipient; the
  donor comes from the number's range.
- The operator picker in the header is the only place the operator is chosen. It is kept in
  localStorage, and the list reloads when it changes.
- Routing uses the hash (`#/requests`), so the static files need no server-side rewrite.
