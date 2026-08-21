# ---------- сборка ----------
# Тег 1-slim-bookworm — это последняя стабильная 1.x: не приходится
# гадать с точным номером версии при обновлении Rust.
FROM rust:1-slim-bookworm AS builder

RUN apt-get update \
    && apt-get install -y --no-install-recommends build-essential pkg-config \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

# Сначала только манифесты и пустые исходники: слой с зависимостями
# кэшируется и не пересобирается при каждой правке кода.
COPY Cargo.toml Cargo.lock ./
RUN mkdir -p src \
    && echo "fn main() {}" > src/main.rs \
    && echo "" > src/lib.rs \
    && cargo build --release \
    && rm -rf src

# Теперь настоящий код.
COPY src ./src
COPY migrations ./migrations
RUN touch src/main.rs src/lib.rs && cargo build --release

# ---------- запуск ----------
FROM debian:bookworm-slim

RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates \
    && rm -rf /var/lib/apt/lists/*

# Сервер работает не от root.
RUN useradd --system --uid 10001 --create-home --home-dir /home/atlantis atlantis

WORKDIR /app

COPY --from=builder /app/target/release/atlantis-server /usr/local/bin/atlantis-server
COPY migrations ./migrations

RUN mkdir -p /app/data/uploads /app/data/db && chown -R atlantis:atlantis /app

ENV DATABASE_URL=sqlite:/app/data/db/atlantis.db \
    UPLOAD_DIR=/app/data/uploads \
    ADDR=0.0.0.0:3300

# JWT_SECRET намеренно не задан в образе — он приходит из окружения.

USER atlantis
EXPOSE 3300

CMD ["atlantis-server"]
