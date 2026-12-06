package io.github.dpulley.hello;

import java.time.Duration;
import java.util.Map;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

@RestController
class GreetingController {

    private static final int MAX_SLOW_SECONDS = 15;

    private final Greeting greeting;
    private final String podName;

    // Kubernetes sets HOSTNAME to the pod name, which shows which replica
    // answered.
    GreetingController(Greeting greeting, @Value("${HOSTNAME:local}") String podName) {
        this.greeting = greeting;
        this.podName = podName;
    }

    @GetMapping("/greeting")
    Map<String, String> greeting() {
        return Map.of(
                "message", greeting.message(),
                "source", greeting.source(),
                "pod", podName);
    }

    /**
     * Holds the request open for a few seconds, to watch graceful shutdown:
     * start a slow request, delete the pod, and the request still completes.
     * Capped at 15 seconds so it always fits in the 20-second shutdown window.
     */
    @GetMapping("/slow")
    Map<String, Object> slow(@RequestParam(defaultValue = "10") int seconds) throws InterruptedException {
        int capped = Math.clamp(seconds, 0, MAX_SLOW_SECONDS);
        Thread.sleep(Duration.ofSeconds(capped));
        return Map.of("sleptSeconds", capped, "pod", podName);
    }
}
