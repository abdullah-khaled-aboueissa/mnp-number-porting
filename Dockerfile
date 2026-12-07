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
