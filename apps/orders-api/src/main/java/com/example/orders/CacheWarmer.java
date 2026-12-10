package com.example.orders;

import java.io.IOException;
import java.io.UncheckedIOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Instant;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.ApplicationArguments;
import org.springframework.boot.ApplicationRunner;
import org.springframework.stereotype.Component;

/**
 * Açılışta sipariş listesini yerel bir cache dosyasına yazar.
 * Dizin yazılabilir değilse uygulama açılmaz.
 */
@Component
public class CacheWarmer implements ApplicationRunner {

    private static final Logger log = LoggerFactory.getLogger(CacheWarmer.class);

    private final OrderService orderService;
    private final Path cacheDir;

    public CacheWarmer(OrderService orderService, @Value("${app.cache-dir}") String cacheDir) {
        this.orderService = orderService;
        this.cacheDir = Path.of(cacheDir);
    }

    @Override
    public void run(ApplicationArguments args) {
        try {
            Files.createDirectories(cacheDir);
            Path file = cacheDir.resolve("orders-cache.txt");
            Files.writeString(file, Instant.now() + " " + orderService.findAll().size() + " orders\n");
            log.info("Cache written to {}", file.toAbsolutePath());
        } catch (IOException e) {
            throw new UncheckedIOException("Cannot write cache to " + cacheDir.toAbsolutePath(), e);
        }
    }

    public boolean isWritable() {
        return Files.isWritable(cacheDir);
    }

    public Path getCacheDir() {
        return cacheDir.toAbsolutePath();
    }
}
