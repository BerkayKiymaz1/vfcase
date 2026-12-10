package com.example.orders;

import static org.assertj.core.api.Assertions.assertThat;

import java.util.Map;

import org.junit.jupiter.api.Test;

class FraudScoringServiceTest {

    private final OrderService orders = new OrderService();
    private final FraudScoringService scoring = new FraudScoringService();

    @Test
    void scoreIsDeterministicAndInRange() {
        Order order = orders.findAll().get(0);
        int score = scoring.score(order);
        assertThat(score).isBetween(0, 99).isEqualTo(scoring.score(order));
    }

    @Test
    void summarizesAllOrders() {
        Map<String, Object> summary = scoring.summarize(orders.findAll());
        assertThat(summary.get("orderCount")).isEqualTo(50);
        assertThat(summary).containsKeys("totalAmount", "byStatus", "highRiskCount");
    }
}
