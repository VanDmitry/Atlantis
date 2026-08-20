pub mod auth;
pub mod config;
pub mod db;
pub mod errors;
pub mod models;
pub mod routes;
pub mod state;
pub mod ws;

use axum::extract::DefaultBodyLimit;
use axum::routing::{get, post};
use axum::{Json, Router};
use serde_json::json;
use tower_http::cors::{Any, CorsLayer};

use crate::state::AppState;

/// Сборка роутера. Вынесена из `main`, чтобы её могли использовать тесты.
pub fn build_router(state: AppState) -> Router {
    // Запас поверх лимита файла — на служебные части multipart-запроса.
    let body_limit = state.config.max_upload_bytes + 1024 * 1024;

    let cors = CorsLayer::new()
        .allow_origin(Any)
        .allow_methods(Any)
        .allow_headers(Any);

    Router::new()
        .route("/api/health", get(health))
        .route("/api/auth/register", post(routes::auth::register))
        .route("/api/auth/login", post(routes::auth::login))
        .route("/api/auth/me", get(routes::auth::me))
        .route("/api/users", get(routes::auth::list_users))
        .route(
            "/api/chats",
            get(routes::chats::list_chats).post(routes::chats::create_chat),
        )
        .route(
            "/api/chats/{chat_id}/messages",
            get(routes::chats::get_chat_messages),
        )
        .route(
            "/api/upload",
            // Явный лимит вместо умолчания axum в 2 МБ — иначе обычное фото
            // с телефона не загрузится.
            post(routes::files::upload_file).layer(DefaultBodyLimit::max(body_limit)),
        )
        .route("/api/files/{file_id}", get(routes::files::download_file))
        .route("/ws", get(ws::handler::ws_handler))
        .with_state(state)
        .layer(cors)
}

/// Проверка доступности сервера — этим пользуется экран настроек в клиенте.
async fn health() -> Json<serde_json::Value> {
    Json(json!({
        "status": "ok",
        "service": "atlantis",
        "version": env!("CARGO_PKG_VERSION"),
    }))
}
