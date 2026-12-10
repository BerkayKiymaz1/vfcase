package com.example.orders;

import org.junit.jupiter.api.Test;
import org.springframework.boot.test.context.SpringBootTest;

@SpringBootTest(properties = "app.cache-dir=${java.io.tmpdir}/orders-api-test-cache")
class OrdersApplicationTest {

    @Test
    void contextLoads() {
    }
}
