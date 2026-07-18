package com.pipeline.notifier;

import com.amazonaws.services.lambda.runtime.Context;
import com.amazonaws.services.lambda.runtime.RequestHandler;
import com.amazonaws.services.lambda.runtime.events.SQSEvent;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.node.ObjectNode;
import software.amazon.awssdk.http.urlconnection.UrlConnectionHttpClient;
import software.amazon.awssdk.services.sns.SnsClient;
import software.amazon.awssdk.services.sns.model.PublishRequest;

import java.util.Map;

public class NotifierHandler implements RequestHandler<SQSEvent, Void> {

    private static final ObjectMapper MAPPER = new ObjectMapper();
    private static final SnsClient SNS = SnsClient.builder()
            .httpClient(UrlConnectionHttpClient.create())
            .build();

    private static final String ALERT_TOPIC_ARN = System.getenv("ALERT_TOPIC_ARN");
    private static final String ENV_NAME = System.getenv("ENV_NAME") != null
            ? System.getenv("ENV_NAME") : "unknown";

    @Override
    public Void handleRequest(SQSEvent event, Context context) {
        for (SQSEvent.SQSMessage message : event.getRecords()) {
            try {
                notifyMessage(message);
            } catch (Exception e) {
                log("ERROR", "Failed to publish DLQ notification",
                        Map.of("messageId", message.getMessageId(), "error", e.getMessage()));
            }
        }
        return null;
    }

    private void notifyMessage(SQSEvent.SQSMessage message) throws Exception {
        if (ALERT_TOPIC_ARN == null || ALERT_TOPIC_ARN.isBlank()) {
            throw new IllegalStateException("ALERT_TOPIC_ARN env var not set");
        }

        Object parsedBody;
        try {
            parsedBody = MAPPER.readTree(message.getBody());
        } catch (Exception e) {
            parsedBody = message.getBody();
        }

        ObjectNode payload = MAPPER.createObjectNode();
        payload.put("alert", "DLQ message detected");
        payload.put("environment", ENV_NAME);
        payload.put("messageId", message.getMessageId());
        payload.put("sentTimestamp", message.getAttributes().get("SentTimestamp"));
        payload.put("approximateReceiveCount", message.getAttributes().get("ApproximateReceiveCount"));
        payload.set("payload", MAPPER.valueToTree(parsedBody));

        String subject = String.format("[%s] Dead-letter queue message received", ENV_NAME.toUpperCase());

        SNS.publish(PublishRequest.builder()
                .topicArn(ALERT_TOPIC_ARN)
                .subject(subject)
                .message(MAPPER.writeValueAsString(payload))
                .build());

        log("WARN", "DLQ notification published",
                Map.of("messageId", message.getMessageId(), "environment", ENV_NAME, "topicArn", ALERT_TOPIC_ARN));
    }

    private static void log(String level, String message, Map<String, String> fields) {
        try {
            ObjectNode node = MAPPER.createObjectNode();
            node.put("level", level);
            node.put("message", message);
            fields.forEach(node::put);
            System.out.println(MAPPER.writeValueAsString(node));
        } catch (Exception e) {
            System.out.println("{\"level\":\"ERROR\",\"message\":\"Failed to serialize log\"}");
        }
    }
}
