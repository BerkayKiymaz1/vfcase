package com.example.orders;

import java.net.InetAddress;
import java.net.UnknownHostException;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.info.BuildProperties;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api")
public class OrderController {

    private final OrderService orderService;
    private final FraudScoringService fraudScoring;
    private final CacheWarmer cacheWarmer;
    private final BuildProperties build;
    private final String environment;

    public OrderController(OrderService orderService, FraudScoringService fraudScoring, CacheWarmer cacheWarmer,
            BuildProperties build, @Value("${app.environment}") String environment) {
        this.orderService = orderService;
        this.fraudScoring = fraudScoring;
        this.cacheWarmer = cacheWarmer;
        this.build = build;
        this.environment = environment;
    }

    @GetMapping("/orders")
    public List<Order> orders() {
        return orderService.findAll();
    }

    @GetMapping("/orders/summary")
    public Map<String, Object> summary() {
        return fraudScoring.summarize(orderService.findAll());
    }

    @GetMapping("/orders/{id}")
    public ResponseEntity<Order> order(@PathVariable String id) {
        return ResponseEntity.of(orderService.findById(id));
    }

    @GetMapping("/info")
    public Map<String, Object> info() {
        Map<String, Object> info = new LinkedHashMap<>();
        info.put("app", build.getName());
        info.put("version", build.getVersion());
        info.put("environment", environment);
        info.put("hostname", hostname());
        info.put("dbPasswordConfigured", isSet(System.getenv("ORDERS_DB_PASSWORD")));
        info.put("cacheDir", cacheWarmer.getCacheDir().toString());
        info.put("cacheWritable", cacheWarmer.isWritable());
        return info;
    }

    private static boolean isSet(String value) {
        return value != null && !value.isBlank();
    }

    private static String hostname() {
        try {
            return InetAddress.getLocalHost().getHostName();
        } catch (UnknownHostException e) {
            return "unknown";
        }
    }
}
