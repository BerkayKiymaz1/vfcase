package com.example.orders;

import java.math.BigDecimal;

public record Order(String id, String customer, BigDecimal amount, String status) {
}
