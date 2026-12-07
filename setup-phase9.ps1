# Phase 9 generator for the MNP porting project: the Angular console goes into the image.
# Rewrites Dockerfile as three stages (Node builds the console, Maven builds the jar that carries it,
# a small JRE image runs it) and rewrites .dockerignore so the build context stays small.
# Run once from inside the project folder (the one with pom.xml):
#   powershell -ExecutionPolicy Bypass -File .\setup-phase9.ps1
# Safe to run twice: both files are simply overwritten. No Java file and no schema is touched.
# The image still starts with "docker compose up" and nothing else: the GUI and /api come from the
# same Spring Boot process on port 8080.

$ErrorActionPreference = 'Stop'
$root = (Get-Location).Path

if (-not (Test-Path (Join-Path $root 'pom.xml'))) {
    throw "Run this from the project folder, the one with pom.xml."
}
if (-not (Test-Path (Join-Path $root 'src/main/java/com/mnp/porting/portingrequest/web/PortingRequestController.java'))) {
    throw "Phase 4 files not found. Run setup-phase4b.ps1 first, from inside the project folder."
}
if (-not (Test-Path (Join-Path $root 'frontend/src/app/app.config.ts'))) {
    throw "The Angular app was not found. Run setup-phase8.ps1 first (and let it finish npm install), then run this again."
}
if (-not (Test-Path (Join-Path $root 'frontend/package-lock.json'))) {
    throw "frontend/package-lock.json is missing. Run setup-phase8.ps1 again and let npm install finish, then run this again."
}

if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
    Write-Host 'note: docker was not found on PATH. The files will still be written; run the build later.'
}

function Write-ProjectFile {
    param([string]$RelativePath, [string]$Content)
    $full = Join-Path $root $RelativePath
    $dir = Split-Path $full -Parent
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $text = ($Content -replace "`r`n", "`n").TrimEnd("`n") + "`n"
    [System.IO.File]::WriteAllText($full, $text, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host "written: $RelativePath"
}

# ================================================================ DOCKERFILE

# The Maven stage keeps the BuildKit cache mount, so a rebuild does not download Maven again.
# The web stage is first because a later stage may only copy from an earlier one.
Write-ProjectFile 'Dockerfile' @'
# Builds the whole product: the Angular console first, then the Spring Boot jar that carries it.
# docker-compose.yml runs this image next to MySQL. Nothing else is needed to start it.

# Stage 1: the Angular console. Node 26 is the line Angular 22 supports without pinning a minor.
FROM node:26-alpine AS web
WORKDIR /web
# package.json and the lock file first, so this layer is reused until a dependency changes.
COPY frontend/package.json frontend/package-lock.json ./
# npm install, not npm ci: the lock file is written on Windows, and npm ci can fail inside Linux
# when a native package for this platform is missing from the lock file.
RUN npm install --no-audit --no-fund
COPY frontend/ ./
RUN npm run build

# Stage 2: build the jar with Maven (JDK 21).
# The Maven repository is a BuildKit cache mount, so the second build does not download again.
FROM maven:3.9-eclipse-temurin-21 AS build
WORKDIR /workspace
COPY pom.xml .
COPY src ./src
# The console becomes part of the jar: Spring Boot serves these files at /, so the image needs
# no nginx, no second container and no extra step at run time.
COPY --from=web /web/dist/frontend/browser ./src/main/resources/static
RUN --mount=type=cache,target=/root/.m2 mvn -B -q -DskipTests package \
    && cp target/*.jar /workspace/app.jar

# Stage 3: small runtime image with only a JRE 21.
FROM eclipse-temurin:21-jre-alpine
RUN addgroup -S mnp && adduser -S mnp -G mnp
WORKDIR /app
COPY --from=build /workspace/app.jar app.jar
USER mnp
EXPOSE 8080
ENTRYPOINT ["java", "-XX:MaxRAMPercentage=75", "-jar", "/app/app.jar"]
'@

# ================================================================ .DOCKERIGNORE

# Docker matches these patterns from the context root, so frontend\node_modules has to be named.
# Without it the build would send tens of thousands of files to the daemon on every build.
Write-ProjectFile '.dockerignore' @'
target/
.git/
.gitignore
.idea/
.vscode/
**/.vscode/
*.iml
.env
*.log
README.md
setup-phase*.ps1
dockerfile-fast.ps1
node_modules/
frontend/node_modules/
frontend/dist/
frontend/.angular/
frontend/coverage/
'@

Write-Host ''
Write-Host 'What changed:'
Write-Host '  Dockerfile     three stages: node:26-alpine builds the console, Maven packs it into the jar,'
Write-Host '                 eclipse-temurin:21-jre-alpine runs it. The Maven cache mount is kept.'
Write-Host '  .dockerignore  the frontend build folders are kept out of the build context.'
Write-Host ''
Write-Host 'The console is served from the jar, so /api and the GUI share one origin on port 8080.'
Write-Host 'Routing is the hash kind (#/requests), so Spring needs no forwarding rule for deep links.'
Write-Host ''
Write-Host 'Done. Next, from the project folder:'
Write-Host '  docker compose build'
Write-Host '  docker compose up -d'
Write-Host '  docker compose ps'
Write-Host ''
Write-Host 'Then open http://localhost:8080/ in a browser.'
