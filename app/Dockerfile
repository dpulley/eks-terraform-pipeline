# Both base images are pinned by digest, so a rebuild of the same commit gets
# the same bytes. The tag stays for readability. Dependabot proposes digest
# updates monthly, and each one goes through CI like any other change.

# Build stage: the same JDK major version the runtime image uses.
FROM maven:3.9.16-eclipse-temurin-21@sha256:99e61abcff91a9b1333463bd8451fb18495d6eba9250ac66a338b518f8278320 AS build
WORKDIR /src

# Dependencies first, in their own layer, so they are only downloaded again
# when pom.xml changes.
COPY pom.xml .
RUN mvn -B -ntp dependency:go-offline

COPY src ./src
# Tests already ran in the CI job that gates this build.
RUN mvn -B -ntp package -DskipTests

# Runtime stage: distroless. No shell, no package manager, and a non-root
# user (uid 65532) baked into the :nonroot tag.
FROM gcr.io/distroless/java21-debian13:nonroot@sha256:128bd878463537eef7771b50fecf68faace9089f654a2d233f1c4f344e6817d9
COPY --from=build /src/target/hello.jar /app/hello.jar
EXPOSE 8080

# Exec form, so java runs as PID 1 and receives SIGTERM from Kubernetes
# directly. A shell or wrapper process here would sit between the container
# runtime and the JVM, and the signal might never arrive.
# MaxRAMPercentage sizes the heap from the container's memory limit instead
# of the JVM default of a quarter of it.
ENTRYPOINT ["java", "-XX:MaxRAMPercentage=75", "-jar", "/app/hello.jar"]
