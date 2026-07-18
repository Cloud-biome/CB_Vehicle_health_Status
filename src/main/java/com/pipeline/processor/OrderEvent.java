package com.pipeline.processor;

import com.fasterxml.jackson.annotation.JsonIgnoreProperties;

@JsonIgnoreProperties(ignoreUnknown = true)
public class OrderEvent {

    private String orderId;
    private String customerId;
    private Double amount;

    public String getOrderId()      { return orderId; }
    public String getCustomerId()   { return customerId; }
    public Double getAmount()       { return amount; }

    public void setOrderId(String orderId)        { this.orderId = orderId; }
    public void setCustomerId(String customerId)  { this.customerId = customerId; }
    public void setAmount(Double amount)          { this.amount = amount; }

    public void validate() {
        if (orderId == null || orderId.isBlank()) {
            throw new IllegalArgumentException("Missing or invalid field: orderId");
        }
        if (customerId == null || customerId.isBlank()) {
            throw new IllegalArgumentException("Missing or invalid field: customerId");
        }
        if (amount == null) {
            throw new IllegalArgumentException("Missing or invalid field: amount");
        }
    }
}
