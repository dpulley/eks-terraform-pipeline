package io.github.dpulley.hello;

import static org.assertj.core.api.Assertions.assertThat;

import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.TimeUnit;

import org.junit.jupiter.api.Test;
import org.springframework.boot.builder.SpringApplicationBuilder;
import org.springframework.context.ConfigurableApplicationContext;

/**
 * Covers the path Kubernetes triggers when it stops a pod. On SIGTERM the JVM
 * runs its shutdown hooks, and Spring Boot's hook closes the application
 * context. Closing the context directly runs that same path without killing
 * the test JVM.
 */
class GracefulShutdownTests {

    @Test
    void requestInFlightAtShutdownStillCompletes() throws Exception {
        ConfigurableApplicationContext context = new SpringApplicationBuilder(HelloApplication.class)
                .run("--server.port=0");
        int port = context.getEnvironment().getRequiredProperty("local.server.port", Integer.class);

        try (HttpClient http = HttpClient.newHttpClient()) {
            HttpRequest slow = HttpRequest.newBuilder(
                    URI.create("http://localhost:" + port + "/slow?seconds=3")).build();
            CompletableFuture<HttpResponse<String>> inFlight =
                    http.sendAsync(slow, HttpResponse.BodyHandlers.ofString());

            // Let the request reach the controller before shutdown starts.
            Thread.sleep(1000);
            context.close();

            // With graceful shutdown off, Tomcat would drop the connection
            // here and this would throw instead of returning a response.
            HttpResponse<String> response = inFlight.get(10, TimeUnit.SECONDS);
            assertThat(response.statusCode()).isEqualTo(200);
            assertThat(response.body()).contains("\"sleptSeconds\":3");
        }
    }
}
