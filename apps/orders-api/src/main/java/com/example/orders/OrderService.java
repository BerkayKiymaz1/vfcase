package com.example.orders;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.util.ArrayList;
import java.util.List;
import java.util.Optional;

import org.springframework.stereotype.Service;

@Service
public class OrderService {

    private static final String[] CUSTOMERS = {
        "Ayşe Yılmaz", "Mehmet Kaya", "Zeynep Demir", "Ali Çelik", "Elif Şahin",
        "Can Yıldız", "Deniz Aydın", "Burak Öztürk", "Selin Arslan", "Emre Doğan"
    };
    private static final String[] STATUSES = { "DELIVERED", "SHIPPED", "PREPARING" };

    private final List<Order> orders;

    public OrderService() {
        List<Order> list = new ArrayList<>();
        for (int i = 1; i <= 50; i++) {
            BigDecimal amount = BigDecimal.valueOf((i * 7919L) % 250000, 2).add(BigDecimal.TEN)
                    .setScale(2, RoundingMode.HALF_UP);
            list.add(new Order("ORD-" + (1000 + i), CUSTOMERS[i % CUSTOMERS.length], amount,
                    STATUSES[i % STATUSES.length]));
        }
        this.orders = List.copyOf(list);
    }

    public List<Order> findAll() {
        return orders;
    }

    public Optional<Order> findById(String id) {
        return orders.stream().filter(o -> o.id().equals(id)).findFirst();
    }
}
