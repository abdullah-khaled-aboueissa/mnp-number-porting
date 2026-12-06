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
