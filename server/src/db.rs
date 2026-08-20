use std::path::Path;
use std::str::FromStr;

use sqlx::sqlite::{SqliteConnectOptions, SqlitePoolOptions};
use sqlx::SqlitePool;
use tracing::info;

/// Пул соединений к SQLite. Файл БД и его каталог создаются при отсутствии.
pub async fn init_pool(database_url: &str) -> Result<SqlitePool, sqlx::Error> {
    init_pool_with(database_url, 5).await
}

pub async fn init_pool_with(
    database_url: &str,
    max_connections: u32,
) -> Result<SqlitePool, sqlx::Error> {
    let in_memory = database_url.contains(":memory:");

    if !in_memory {
        if let Some(parent) = sqlite_file_path(database_url).and_then(|p| p.parent().map(Path::to_path_buf)) {
            if !parent.as_os_str().is_empty() {
                if let Err(e) = std::fs::create_dir_all(&parent) {
                    tracing::warn!("не удалось создать каталог для БД {:?}: {}", parent, e);
                }
            }
        }
    }

    let mut options = SqliteConnectOptions::from_str(database_url)?.create_if_missing(true);

    if !in_memory {
        // WAL заметно улучшает параллельное чтение при записи.
        options = options.journal_mode(sqlx::sqlite::SqliteJournalMode::Wal);
    }

    options = options
        .foreign_keys(true)
        .busy_timeout(std::time::Duration::from_secs(5));

    let pool = SqlitePoolOptions::new()
        // Для in-memory БД несколько соединений означали бы несколько разных
        // баз, поэтому в тестах пул всегда из одного соединения.
        .max_connections(if in_memory { 1 } else { max_connections })
        .connect_with(options)
        .await?;

    info!("пул соединений к БД создан");
    Ok(pool)
}

/// Версионированные миграции из каталога `migrations/`.
pub async fn run_migrations(pool: &SqlitePool) -> Result<(), sqlx::migrate::MigrateError> {
    sqlx::migrate!("./migrations").run(pool).await?;
    info!("миграции применены");
    Ok(())
}

/// Извлекает путь к файлу из строки вида `sqlite:/data/db/atlantis.db`.
fn sqlite_file_path(database_url: &str) -> Option<std::path::PathBuf> {
    let rest = database_url
        .strip_prefix("sqlite://")
        .or_else(|| database_url.strip_prefix("sqlite:"))?;
    let rest = rest.split('?').next().unwrap_or(rest);
    if rest.is_empty() {
        return None;
    }
    Some(std::path::PathBuf::from(rest))
}
