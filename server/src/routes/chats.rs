use axum::{
    extract::{Path, Query, State},
    http::HeaderMap,
    Json,
};

use crate::auth::extract_user_id;
use crate::errors::{ApiError, ApiResult};
use crate::models::*;
use crate::state::AppState;

const DEFAULT_PAGE: i64 = 50;
const MAX_PAGE: i64 = 100;

/// Строка списка чатов: чат + собеседник + последнее сообщение одним запросом.
#[derive(sqlx::FromRow)]
struct ChatListRow {
    chat_id: i64,
    chat_created_at: String,
    other_id: i64,
    other_username: String,
    other_created_at: String,
    msg_id: Option<i64>,
    msg_chat_id: Option<i64>,
    msg_sender_id: Option<i64>,
    msg_content: Option<String>,
    msg_file_id: Option<String>,
    msg_file_type: Option<String>,
    msg_created_at: Option<String>,
}

impl ChatListRow {
    fn into_chat_info(self) -> ChatInfo {
        let last_message = match (
            self.msg_id,
            self.msg_chat_id,
            self.msg_sender_id,
            self.msg_file_type,
            self.msg_created_at,
        ) {
            (Some(id), Some(chat_id), Some(sender_id), Some(file_type), Some(created_at)) => {
                Some(Message {
                    id,
                    chat_id,
                    sender_id,
                    content: self.msg_content,
                    file_id: self.msg_file_id,
                    file_type,
                    created_at,
                })
            }
            _ => None,
        };

        ChatInfo {
            chat: Chat {
                id: self.chat_id,
                created_at: self.chat_created_at,
            },
            other_user: User {
                id: self.other_id,
                username: self.other_username,
                created_at: self.other_created_at,
            },
            last_message,
        }
    }
}

pub async fn list_chats(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> ApiResult<Json<Vec<ChatInfo>>> {
    let user_id = extract_user_id(&headers, &state.config.jwt_secret)?;

    // Один запрос вместо N+1: чат, собеседник и последнее сообщение сразу.
    // Чаты без второго участника просто не попадут в выборку и больше
    // не роняют весь список.
    let rows: Vec<ChatListRow> = sqlx::query_as(
        r#"
        SELECT
            c.id          AS chat_id,
            c.created_at  AS chat_created_at,
            u.id          AS other_id,
            u.username    AS other_username,
            u.created_at  AS other_created_at,
            m.id          AS msg_id,
            m.chat_id     AS msg_chat_id,
            m.sender_id   AS msg_sender_id,
            m.content     AS msg_content,
            m.file_id     AS msg_file_id,
            m.file_type   AS msg_file_type,
            m.created_at  AS msg_created_at
        FROM chats c
        JOIN chat_members me   ON me.chat_id = c.id AND me.user_id = ?
        JOIN chat_members peer ON peer.chat_id = c.id AND peer.user_id <> me.user_id
        JOIN users u ON u.id = peer.user_id
        LEFT JOIN messages m ON m.id = (
            SELECT id FROM messages WHERE chat_id = c.id ORDER BY id DESC LIMIT 1
        )
        ORDER BY COALESCE(m.id, 0) DESC, c.id DESC
        "#,
    )
    .bind(user_id)
    .fetch_all(&state.pool)
    .await?;

    Ok(Json(rows.into_iter().map(ChatListRow::into_chat_info).collect()))
}

pub async fn create_chat(
    State(state): State<AppState>,
    headers: HeaderMap,
    Json(req): Json<CreateChatRequest>,
) -> ApiResult<Json<ChatInfo>> {
    let user_id = extract_user_id(&headers, &state.config.jwt_secret)?;

    if user_id == req.user_id {
        return Err(ApiError::bad_request("Нельзя создать чат с самим собой"));
    }

    let other: Option<User> =
        sqlx::query_as("SELECT id, username, created_at FROM users WHERE id = ?")
            .bind(req.user_id)
            .fetch_optional(&state.pool)
            .await?;
    let other = other.ok_or_else(|| ApiError::not_found("Пользователь не найден"))?;

    // Личный чат между двумя людьми должен быть один. Ищем существующий
    // именно парный чат, а не любой, где оба состоят.
    let existing: Option<(i64, String)> = sqlx::query_as(
        r#"
        SELECT c.id, c.created_at
        FROM chats c
        JOIN chat_members a ON a.chat_id = c.id AND a.user_id = ?
        JOIN chat_members b ON b.chat_id = c.id AND b.user_id = ?
        WHERE (SELECT COUNT(*) FROM chat_members cm WHERE cm.chat_id = c.id) = 2
        LIMIT 1
        "#,
    )
    .bind(user_id)
    .bind(req.user_id)
    .fetch_optional(&state.pool)
    .await?;

    let (chat_id, chat_created_at) = match existing {
        Some(found) => found,
        None => {
            let created_at = now_iso();

            // Чат и оба участника создаются в одной транзакции: чат без
            // участников — это ровно тот мусор, который потом ломает выборки.
            let mut tx = state.pool.begin().await?;

            let result = sqlx::query("INSERT INTO chats (created_at) VALUES (?)")
                .bind(&created_at)
                .execute(&mut *tx)
                .await?;
            let new_id = result.last_insert_rowid();

            sqlx::query("INSERT INTO chat_members (chat_id, user_id) VALUES (?, ?), (?, ?)")
                .bind(new_id)
                .bind(user_id)
                .bind(new_id)
                .bind(req.user_id)
                .execute(&mut *tx)
                .await?;

            tx.commit().await?;

            (new_id, created_at)
        }
    };

    let last_message: Option<Message> = sqlx::query_as(
        "SELECT id, chat_id, sender_id, content, file_id, file_type, created_at \
         FROM messages WHERE chat_id = ? ORDER BY id DESC LIMIT 1",
    )
    .bind(chat_id)
    .fetch_optional(&state.pool)
    .await?;

    Ok(Json(ChatInfo {
        chat: Chat {
            id: chat_id,
            created_at: chat_created_at,
        },
        other_user: other,
        last_message,
    }))
}

pub async fn get_chat_messages(
    State(state): State<AppState>,
    Path(chat_id): Path<i64>,
    Query(params): Query<PaginationParams>,
    headers: HeaderMap,
) -> ApiResult<Json<Vec<Message>>> {
    let user_id = extract_user_id(&headers, &state.config.jwt_secret)?;

    let is_member: bool = sqlx::query_scalar(
        "SELECT EXISTS(SELECT 1 FROM chat_members WHERE chat_id = ? AND user_id = ?)",
    )
    .bind(chat_id)
    .bind(user_id)
    .fetch_one(&state.pool)
    .await?;

    if !is_member {
        return Err(ApiError::forbidden("Нет доступа к этому чату"));
    }

    let limit = params.limit.unwrap_or(DEFAULT_PAGE).clamp(1, MAX_PAGE);

    // Сортировка по id, а не по времени: время имеет миллисекундную точность,
    // но только id даёт стабильный порядок при одновременной отправке.
    let mut messages: Vec<Message> = match params.before {
        Some(before) => {
            sqlx::query_as(
                "SELECT id, chat_id, sender_id, content, file_id, file_type, created_at \
                 FROM messages WHERE chat_id = ? AND id < ? ORDER BY id DESC LIMIT ?",
            )
            .bind(chat_id)
            .bind(before)
            .bind(limit)
            .fetch_all(&state.pool)
            .await?
        }
        None => {
            sqlx::query_as(
                "SELECT id, chat_id, sender_id, content, file_id, file_type, created_at \
                 FROM messages WHERE chat_id = ? ORDER BY id DESC LIMIT ?",
            )
            .bind(chat_id)
            .bind(limit)
            .fetch_all(&state.pool)
            .await?
        }
    };

    // Клиенту отдаём в хронологическом порядке.
    messages.reverse();

    Ok(Json(messages))
}
