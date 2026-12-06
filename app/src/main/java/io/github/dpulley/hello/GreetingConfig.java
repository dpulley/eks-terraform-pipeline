package io.github.dpulley.hello;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import software.amazon.awssdk.services.ssm.SsmClient;

@Configuration
class GreetingConfig {

    private static final Logger log = LoggerFactory.getLogger(GreetingConfig.class);

    /**
     * Reads the greeting once, at startup. If a parameter name is configured
     * and the read fails, startup fails with it. On Kubernetes that means the
     * pod never turns ready and the deploy rolls back, instead of quietly
     * serving a default that hides a broken IAM setup.
     */
    @Bean
    Greeting greeting(@Value("${greeting.ssm-parameter}") String parameterName,
                      @Value("${greeting.default-message}") String defaultMessage) {
        if (parameterName.isBlank()) {
            log.info("No SSM parameter configured, using the default greeting");
            return new Greeting(defaultMessage, "default");
        }

        // No credentials in code. The SDK's default provider chain finds the
        // web identity token file and role ARN that EKS injects for IRSA, and
        // AWS_REGION from the pod's environment.
        try (SsmClient ssm = SsmClient.create()) {
            String value = ssm.getParameter(request -> request.name(parameterName))
                    .parameter()
                    .value();
            log.info("Read greeting from SSM parameter {}", parameterName);
            return new Greeting(value, "ssm");
        }
    }
}
