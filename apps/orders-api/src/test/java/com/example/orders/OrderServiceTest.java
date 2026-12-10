package com.example.orders;

import static org.assertj.core.api.Assertions.assertThat;

import org.junit.jupiter.api.Test;

class OrderServiceTest {

    private final OrderService service = new OrderService();

    @Test
    void returnsAllOrders() {
        assertThat(service.findAll()).hasSize(50);
    }

    @Test
    void findsOrderById() {
        assertThat(service.findById("ORD-1001")).isPresent();
    }

    @Test
    void returnsEmptyForUnknownOrder() {
        assertThat(service.findById("NOPE")).isEmpty();
    }
}
