use std::env;

#[derive(Clone, Debug)]
pub struct Config {
    pub database_url: String,
    pub jwt_secret: String,
    pub upload_dir: String,
    pub addr: String,
    /// Максимальный размер загружаемого файла в байтах.
    pub max_upload_bytes: usize,
    /// Срок жизни JWT в днях.
    pub token_ttl_days: i64,
}

impl Config {
    pub fn from_env() -> Self {
        dotenvy::dotenv().ok();

        // Секрет никогда не хардкодится. Если он не задан — генерируем случайный
        // на время работы процесса и громко предупреждаем: все выданные токены
        // станут недействительными после перезапуска.
        let jwt_secret = match env::var("JWT_SECRET") {
            Ok(secret) if !secret.trim().is_empty() => secret,
            _ => {
                let generated = uuid::Uuid::new_v4().to_string();
                tracing::warn!(
                    "JWT_SECRET не задан — сгенерирован временный секрет. \
                     Все токены станут недействительными после перезапуска. \
                     Задайте JWT_SECRET в .env"
                );
                generated
            }
        };

        let max_upload_mb: usize = env::var("MAX_UPLOAD_MB")
            .ok()
            .and_then(|v| v.parse().ok())
            .unwrap_or(25);

        let token_ttl_days: i64 = env::var("TOKEN_TTL_DAYS")
            .ok()
            .and_then(|v| v.parse().ok())
            .unwrap_or(30);

        Self {
            database_url: env::var("DATABASE_URL")
                .unwrap_or_else(|_| "sqlite:data/db/atlantis.db".into()),
            jwt_secret,
            upload_dir: env::var("UPLOAD_DIR").unwrap_or_else(|_| "data/uploads".into()),
            addr: env::var("ADDR").unwrap_or_else(|_| "0.0.0.0:3000".into()),
            max_upload_bytes: max_upload_mb * 1024 * 1024,
            token_ttl_days,
        }
    }

    /// Конфигурация для тестов: БД в памяти, фиксированный секрет.
    pub fn for_tests(upload_dir: String) -> Self {
        Self {
            database_url: "sqlite::memory:".into(),
            jwt_secret: "test_secret".into(),
            upload_dir,
            addr: "127.0.0.1:0".into(),
            max_upload_bytes: 5 * 1024 * 1024,
            token_ttl_days: 1,
        }
    }
}
