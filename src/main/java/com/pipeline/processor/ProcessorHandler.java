package com.pipeline.processor;

import com.amazonaws.services.lambda.runtime.Context;
import com.amazonaws.services.lambda.runtime.RequestHandler;
import com.amazonaws.services.lambda.runtime.events.SQSEvent;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import software.amazon.awssdk.http.urlconnection.UrlConnectionHttpClient;
import software.amazon.awssdk.services.dynamodb.DynamoDbClient;
import software.amazon.awssdk.services.dynamodb.model.AttributeValue;
import software.amazon.awssdk.services.dynamodb.model.PutItemRequest;

import java.time.Instant;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;

public class ProcessorHandler implements RequestHandler<SQSEvent, Void> {

    private static final ObjectMapper MAPPER = new ObjectMapper();
    private static final DynamoDbClient DYNAMO = DynamoDbClient.builder()
            .httpClient(UrlConnectionHttpClient.create())
            .build();

    private static final String TABLE_NAME = System.getenv("TABLE_NAME");

    @Override
    public Void handleRequest(SQSEvent event, Context context) {
        List<String> failures = new ArrayList<>();

        for (SQSEvent.SQSMessage message : event.getRecords()) {
            try {
                processMessage(message);
            } catch (Exception e) {
                log("ERROR", "Record processing failed",
                        Map.of("messageId", message.getMessageId(), "error", e.getMessage()));
                failures.add(message.getMessageId());
            }
        }

        if (!failures.isEmpty()) {
            throw new RuntimeException(failures.size() + " record(s) failed — routing to DLQ");
        }
        return null;
    }

    private void processMessage(SQSEvent.SQSMessage message) throws Exception {
        if (TABLE_NAME == null || TABLE_NAME.isBlank()) {
            throw new IllegalStateException("TABLE_NAME env var not set");
        }

        JsonNode body = MAPPER.readTree(message.getBody());

        // EventBridge wraps payload in a "detail" envelope
        JsonNode detail = body.has("detail") ? body.get("detail") : body;

        OrderEvent order = MAPPER.treeToValue(detail, OrderEvent.class);
        order.validate();

        String timestamp = Instant.now().toString();

        DYNAMO.putItem(PutItemRequest.builder()
                .tableName(TABLE_NAME)
                .item(Map.of(
                        "eventId",    AttributeValue.fromS(order.getOrderId()),
                        "timestamp",  AttributeValue.fromS(timestamp),
                        "customerId", AttributeValue.fromS(order.getCustomerId()),
                        "amount",     AttributeValue.fromN(order.getAmount().toString()),
                        "processedAt", AttributeValue.fromS(timestamp)
                ))
                .build());

        log("INFO", "Order processed",
                Map.of("orderId", order.getOrderId(), "customerId", order.getCustomerId(), "timestamp", timestamp));
    }

    private static void log(String level, String message, Map<String, String> fields) {
        try {
            var node = MAPPER.createObjectNode();
            node.put("level", level);
            node.put("message", message);
            fields.forEach(node::put);
            System.out.println(MAPPER.writeValueAsString(node));
        } catch (Exception e) {
            System.out.println("{\"level\":\"ERROR\",\"message\":\"Failed to serialize log\"}");
        }
    }
}
