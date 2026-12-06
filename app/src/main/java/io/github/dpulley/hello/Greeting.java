package io.github.dpulley.hello;

/**
 * The message the service returns, and where it came from: "ssm" when it was
 * read from Parameter Store, "default" otherwise. The deploy workflow's smoke
 * test checks for "ssm", which proves the pod's IRSA credentials worked.
 */
record Greeting(String message, String source) {
}
