use std::sync::Arc;

use tracing_subscriber::EnvFilter;

use atlantis_server::{
    build_router,
    config::Config,
    db::{init_pool, run_migrations},
    state::AppState,
    ws::handler::WsState,
};

#[tokio::main]
async fn main() {
    tracing_subscriber::fmt()
        .with_env_filter(
            EnvFilter::try_from_default_env()
                .unwrap_or_else(|_| EnvFilter::new("info,atlantis_server=debug")),
        )
        .init();

    let config = Config::from_env();

    if let Err(e) = std::fs::create_dir_all(&config.upload_dir) {
        tracing::warn!(
            "не удалось создать каталог загрузок {}: {}",
            config.upload_dir,
            e
        );
    }

    let pool = match init_pool(&config.database_url).await {
        Ok(pool) => pool,
        Err(e) => {
            tracing::error!("не удалось открыть базу данных: {}", e);
            std::process::exit(1);
        }
    };

    if let Err(e) = run_migrations(&pool).await {
        tracing::error!("миграции не применились: {}", e);
        std::process::exit(1);
    }

    let addr = config.addr.clone();

    let state = AppState {
        pool,
        config: Arc::new(config),
        ws: WsState::new(),
    };

    let app = build_router(state);

    let listener = match tokio::net::TcpListener::bind(&addr).await {
        Ok(listener) => listener,
        Err(e) => {
            tracing::error!("не удалось занять адрес {}: {}", addr, e);
            std::process::exit(1);
        }
    };

    tracing::info!("Atlantis слушает на {}", addr);

    if let Err(e) = axum::serve(listener, app).await {
        tracing::error!("сервер остановлен с ошибкой: {}", e);
        std::process::exit(1);
    }
}
