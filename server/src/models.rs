use serde::{Deserialize, Serialize};

// ---------------------------------------------------------------- сущности

#[derive(Debug, Serialize, Deserialize, Clone, sqlx::FromRow)]
pub struct User {
    pub id: i64,
    pub username: String,
    pub created_at: String,
}

#[derive(Debug, Serialize, Deserialize, Clone)]
pub struct Chat {
    pub id: i64,
    pub created_at: String,
}

/// Сообщение. `created_at` всегда в ISO-8601 UTC (`2026-08-20T18:30:00.123Z`),
/// одинаково и в истории из БД, и в реальном времени по WebSocket.
#[derive(Debug, Serialize, Deserialize, Clone, sqlx::FromRow)]
pub struct Message {
    pub id: i64,
    pub chat_id: i64,
    pub sender_id: i64,
    /// Для текстовых сообщений — текст, для файловых — исходное имя файла.
    pub content: Option<String>,
    pub file_id: Option<String>,
    /// `text` | `image` | `voice` | `file`
    pub file_type: String,
    pub created_at: String,
}

/// Элемент списка чатов: сам чат, собеседник и последнее сообщение.
#[derive(Debug, Serialize, Deserialize, Clone)]
pub struct ChatInfo {
    pub chat: Chat,
    pub other_user: User,
    pub last_message: Option<Message>,
}

// ------------------------------------------------------------ запросы HTTP

#[derive(Debug, Deserialize)]
pub struct RegisterRequest {
    pub username: String,
    pub password: String,
}

#[derive(Debug, Deserialize)]
pub struct LoginRequest {
    pub username: String,
    pub password: String,
}

#[derive(Debug, Serialize, Deserialize)]
pub struct AuthResponse {
    pub token: String,
    pub user: User,
}

#[derive(Debug, Deserialize)]
pub struct CreateChatRequest {
    pub user_id: i64,
}

#[derive(Debug, Deserialize)]
pub struct PaginationParams {
    /// Вернуть сообщения строго старше этого id.
    pub before: Option<i64>,
    pub limit: Option<i64>,
}

#[derive(Debug, Serialize, Deserialize)]
pub struct UploadResponse {
    pub file_id: String,
    pub original_name: String,
    pub content_type: String,
    pub size: usize,
}

#[derive(Debug, Serialize, Deserialize)]
pub struct Claims {
    pub sub: i64,
    pub username: String,
    pub exp: usize,
}

// ---------------------------------------------------- протокол WebSocket

/// Сообщения клиент → сервер.
#[derive(Debug, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum WsIncoming {
    Auth {
        token: String,
    },
    Text {
        chat_id: i64,
        content: String,
        /// Идентификатор, назначенный клиентом, — вернётся в `ack`,
        /// чтобы клиент заменил своё «отправляется…» на подтверждённое.
        #[serde(default)]
        client_id: Option<String>,
    },
    File {
        chat_id: i64,
        file_id: String,
        #[serde(default)]
        file_type: Option<String>,
        /// Исходное имя файла для показа в ленте.
        #[serde(default)]
        content: Option<String>,
        #[serde(default)]
        client_id: Option<String>,
    },
    Typing {
        chat_id: i64,
    },
    Ping,
    Pong,
}

/// Сообщения сервер → клиент.
#[derive(Debug, Serialize, Deserialize, Clone)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum WsOutgoing {
    AuthOk { user_id: i64 },
    AuthError { message: String },
    Text(Message),
    File(Message),
    Typing { chat_id: i64, user_id: i64 },
    Online { user_id: i64, is_online: bool },
    /// Снимок списка тех, кто сейчас в сети, — отправляется сразу после входа.
    OnlineList { users: Vec<i64> },
    Ack {
        client_id: Option<String>,
        id: i64,
        chat_id: i64,
        created_at: String,
        status: String,
    },
    Error { message: String },
    Ping,
    Pong,
}

impl WsOutgoing {
    /// Сериализация в строку. Ошибка сериализации здесь невозможна для
    /// собственных типов, но паниковать в обработчике сокета мы не хотим.
    pub fn to_json(&self) -> String {
        serde_json::to_string(self).unwrap_or_else(|e| {
            tracing::error!("failed to serialize ws message: {}", e);
            r#"{"type":"error","message":"Internal serialization error"}"#.to_string()
        })
    }
}

/// Текущее время в ISO-8601 UTC с миллисекундами: `2026-08-20T18:30:00.123Z`.
///
/// Один и тот же формат используется и при вставке в БД, и в WebSocket-сообщениях,
/// поэтому история и реальное время на клиенте разбираются одинаково.
pub fn now_iso() -> String {
    chrono::Utc::now().to_rfc3339_opts(chrono::SecondsFormat::Millis, true)
}
