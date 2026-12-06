# Rewrites the Dockerfile so the Maven download is cached between builds.
# Run once from inside the project folder (the one that contains pom.xml).
#   powershell -ExecutionPolicy Bypass -File .\dockerfile-fast.ps1
# Safe to run twice: the file is simply overwritten.

$ErrorActionPreference = 'Stop'
$root = (Get-Location).Path

if (-not (Test-Path (Join-Path $root 'pom.xml'))) {
    throw "pom.xml not found in $root. Run this script from inside the project folder (the one with pom.xml)."
}

$dockerfile = @'
# Stage 1: build the jar with Maven (JDK 21).
# The Maven repository is a BuildKit cache mount, so the second build does not download again.
FROM maven:3.9-eclipse-temurin-21 AS build
WORKDIR /workspace
COPY pom.xml .
COPY src ./src
RUN --mount=type=cache,target=/root/.m2 mvn -B -q -DskipTests package \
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

$text = ($dockerfile -replace "`r`n", "`n").TrimEnd("`n") + "`n"
[System.IO.File]::WriteAllText((Join-Path $root 'Dockerfile'), $text, (New-Object System.Text.UTF8Encoding($false)))
Write-Host 'written: Dockerfile'
Write-Host ''
Write-Host 'Done. Next:'
Write-Host '  docker compose up --build -d'
