//! Сквозные проверки HTTP-слоя: регистрация, вход, чаты, доступ к файлам.
//!
//! База поднимается в памяти, сеть не нужна — тесты гоняются через
//! `tower::ServiceExt::oneshot` прямо по роутеру.

use std::sync::Arc;

use axum::body::Body;
use axum::http::{Request, StatusCode};
use axum::Router;
use serde_json::{json, Value};
use tower::ServiceExt;
use uuid::Uuid;

use atlantis_server::{
    build_router,
    config::Config,
    db::{init_pool, run_migrations},
    state::AppState,
    ws::handler::WsState,
};

async fn setup() -> Router {
    let upload_dir = std::env::temp_dir().join(format!("atlantis-test-{}", Uuid::new_v4()));
    std::fs::create_dir_all(&upload_dir).expect("не удалось создать временный каталог");

    let config = Config::for_tests(upload_dir.to_string_lossy().to_string());
    let pool = init_pool(&config.database_url)
        .await
        .expect("не удалось поднять БД в памяти");
    run_migrations(&pool).await.expect("миграции не применились");

    build_router(AppState {
        pool,
        config: Arc::new(config),
        ws: WsState::new(),
    })
}

async fn call(
    app: &Router,
    method: &str,
    uri: &str,
    body: Option<Value>,
    token: Option<&str>,
) -> (StatusCode, Value) {
    let mut builder = Request::builder().method(method).uri(uri);

    if body.is_some() {
        builder = builder.header("content-type", "application/json");
    }
    if let Some(token) = token {
        builder = builder.header("authorization", format!("Bearer {}", token));
    }

    let request = builder
        .body(match &body {
            Some(value) => Body::from(value.to_string()),
            None => Body::empty(),
        })
        .expect("не удалось собрать запрос");

    let response = app.clone().oneshot(request).await.expect("роутер не ответил");
    let status = response.status();
    let bytes = axum::body::to_bytes(response.into_body(), usize::MAX)
        .await
        .expect("не удалось прочитать тело");

    let parsed = if bytes.is_empty() {
        Value::Null
    } else {
        serde_json::from_slice(&bytes).unwrap_or(Value::Null)
    };

    (status, parsed)
}

async fn register(app: &Router, username: &str) -> String {
    let (status, body) = call(
        app,
        "POST",
        "/api/auth/register",
        Some(json!({"username": username, "password": "secret"})),
        None,
    )
    .await;
    assert_eq!(status, StatusCode::OK, "регистрация не прошла: {}", body);
    body["token"].as_str().expect("нет токена").to_string()
}

#[tokio::test]
async fn health_is_public() {
    let app = setup().await;
    let (status, body) = call(&app, "GET", "/api/health", None, None).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(body["status"], "ok");
}

#[tokio::test]
async fn register_login_and_duplicate() {
    let app = setup().await;

    let token = register(&app, "alice").await;
    assert!(!token.is_empty());

    // Повторная регистрация того же имени — конфликт, а не 500.
    let (status, body) = call(
        &app,
        "POST",
        "/api/auth/register",
        Some(json!({"username": "alice", "password": "secret"})),
        None,
    )
    .await;
    assert_eq!(status, StatusCode::CONFLICT);
    assert!(body["error"].is_string(), "ошибка должна быть JSON-ом");

    // Регистр имени значения не имеет.
    let (status, _) = call(
        &app,
        "POST",
        "/api/auth/login",
        Some(json!({"username": "ALICE", "password": "secret"})),
        None,
    )
    .await;
    assert_eq!(status, StatusCode::OK);

    let (status, _) = call(
        &app,
        "POST",
        "/api/auth/login",
        Some(json!({"username": "alice", "password": "wrong"})),
        None,
    )
    .await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);
}

#[tokio::test]
async fn short_password_is_rejected() {
    let app = setup().await;
    let (status, _) = call(
        &app,
        "POST",
        "/api/auth/register",
        Some(json!({"username": "bob", "password": "1"})),
        None,
    )
    .await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
}

#[tokio::test]
async fn user_list_requires_token() {
    let app = setup().await;
    let token = register(&app, "alice").await;

    let (status, _) = call(&app, "GET", "/api/users", None, None).await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);

    let (status, body) = call(&app, "GET", "/api/users", None, Some(&token)).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(body.as_array().map(|a| a.len()), Some(1));
}

#[tokio::test]
async fn chat_creation_is_idempotent_and_listed() {
    let app = setup().await;

    let alice = register(&app, "alice").await;
    let bob = register(&app, "bob").await;

    let (_, users) = call(&app, "GET", "/api/users", None, Some(&alice)).await;
    let bob_id = users
        .as_array()
        .unwrap()
        .iter()
        .find(|u| u["username"] == "bob")
        .map(|u| u["id"].as_i64().unwrap())
        .expect("bob не найден");

    let (status, chat) = call(
        &app,
        "POST",
        "/api/chats",
        Some(json!({"user_id": bob_id})),
        Some(&alice),
    )
    .await;
    assert_eq!(status, StatusCode::OK, "чат не создался: {}", chat);
    let chat_id = chat["chat"]["id"].as_i64().expect("нет id чата");
    assert_eq!(chat["other_user"]["username"], "bob");
    assert!(chat["last_message"].is_null());

    // Повторный запрос отдаёт тот же чат, а не создаёт второй.
    let (_, again) = call(
        &app,
        "POST",
        "/api/chats",
        Some(json!({"user_id": bob_id})),
        Some(&alice),
    )
    .await;
    assert_eq!(again["chat"]["id"].as_i64(), Some(chat_id));

    // Чат виден обоим участникам — в том виде, который разбирает клиент.
    for token in [&alice, &bob] {
        let (status, list) = call(&app, "GET", "/api/chats", None, Some(token)).await;
        assert_eq!(status, StatusCode::OK);
        let items = list.as_array().expect("ожидался список");
        assert_eq!(items.len(), 1);
        assert!(items[0]["chat"]["id"].is_i64());
        assert!(items[0]["other_user"]["username"].is_string());
    }

    // История пустого чата — пустой список, а не ошибка.
    let (status, messages) = call(
        &app,
        "GET",
        &format!("/api/chats/{}/messages", chat_id),
        None,
        Some(&alice),
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(messages.as_array().map(|a| a.len()), Some(0));
}

#[tokio::test]
async fn cannot_chat_with_yourself() {
    let app = setup().await;
    let alice = register(&app, "alice").await;
    let (_, me) = call(&app, "GET", "/api/auth/me", None, Some(&alice)).await;
    let my_id = me["id"].as_i64().unwrap();

    let (status, _) = call(
        &app,
        "POST",
        "/api/chats",
        Some(json!({"user_id": my_id})),
        Some(&alice),
    )
    .await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
}

#[tokio::test]
async fn foreign_chat_history_is_forbidden() {
    let app = setup().await;
    let alice = register(&app, "alice").await;
    let bob = register(&app, "bob").await;
    let carol = register(&app, "carol").await;

    let (_, users) = call(&app, "GET", "/api/users", None, Some(&alice)).await;
    let bob_id = users
        .as_array()
        .unwrap()
        .iter()
        .find(|u| u["username"] == "bob")
        .map(|u| u["id"].as_i64().unwrap())
        .unwrap();

    let (_, chat) = call(
        &app,
        "POST",
        "/api/chats",
        Some(json!({"user_id": bob_id})),
        Some(&alice),
    )
    .await;
    let chat_id = chat["chat"]["id"].as_i64().unwrap();

    let (status, _) = call(
        &app,
        "GET",
        &format!("/api/chats/{}/messages", chat_id),
        None,
        Some(&carol),
    )
    .await;
    assert_eq!(status, StatusCode::FORBIDDEN);

    let _ = bob;
}

#[tokio::test]
async fn file_download_requires_auth_and_rejects_traversal() {
    let app = setup().await;
    let alice = register(&app, "alice").await;

    // Без токена — 401.
    let (status, _) = call(&app, "GET", "/api/files/whatever.txt", None, None).await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);

    // Попытка выбраться из каталога загрузок отбивается до обращения к диску.
    for probe in [
        "/api/files/..%2F..%2Fdb%2Fatlantis.db",
        "/api/files/atlantis.db",
        "/api/files/..%2Fatlantis.db",
    ] {
        let (status, _) = call(&app, "GET", probe, None, Some(&alice)).await;
        // 400 — отбили валидацией, 404 — роутер вообще не сопоставил путь.
        // Важно одно: файл наружу не ушёл.
        assert!(
            status == StatusCode::BAD_REQUEST || status == StatusCode::NOT_FOUND,
            "путь {} не должен обслуживаться (получено {})",
            probe,
            status
        );
    }

    // Корректный по форме, но чужой файл — 404 без подробностей.
    let (status, _) = call(
        &app,
        "GET",
        &format!("/api/files/{}.jpg", Uuid::new_v4()),
        None,
        Some(&alice),
    )
    .await;
    assert_eq!(status, StatusCode::NOT_FOUND);
}
