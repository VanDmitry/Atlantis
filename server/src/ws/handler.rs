//! WebSocket: реестр соединений, аутентификация, доставка сообщений.
//!
//! Ключевые решения:
//! * реестр адресуется по id соединения, а не по пользователю, — один человек
//!   может быть подключён с нескольких устройств одновременно;
//! * очередь на отправку — `mpsc` с `try_send`: медленный клиент не тормозит
//!   остальных и не рвёт себе соединение при всплеске трафика;
//! * ни одна операция с реестром не вызывает другую, удерживая guard, —
//!   поэтому взаимных блокировок здесь возникнуть не может.

use std::collections::{HashMap, HashSet};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;
use std::time::Duration;

use axum::extract::ws::{Message as WsMsg, WebSocket, WebSocketUpgrade};
use axum::extract::State;
use axum::response::IntoResponse;
use futures_util::{SinkExt, StreamExt};
use tokio::sync::{mpsc, RwLock};
use tracing::{debug, info, warn};

use crate::auth::verify_token;
use crate::models::{now_iso, Message, WsIncoming, WsOutgoing};
use crate::state::AppState;

/// Сколько ждём сообщение `auth` перед тем, как закрыть соединение.
const AUTH_TIMEOUT: Duration = Duration::from_secs(15);
/// Период серверного keepalive.
const PING_INTERVAL: Duration = Duration::from_secs(30);
/// Глубина очереди исходящих сообщений на одно соединение.
const SEND_QUEUE: usize = 256;
/// Предел длины текстового сообщения в символах.
const MAX_CONTENT_CHARS: usize = 8000;

pub type ConnId = u64;

#[derive(Clone)]
pub struct WsState {
    inner: Arc<RwLock<Registry>>,
    next_id: Arc<AtomicU64>,
}

#[derive(Default)]
struct Registry {
    conns: HashMap<ConnId, Conn>,
    by_user: HashMap<i64, HashSet<ConnId>>,
}

struct Conn {
    user_id: i64,
    tx: mpsc::Sender<String>,
}

impl Default for WsState {
    fn default() -> Self {
        Self::new()
    }
}

impl WsState {
    pub fn new() -> Self {
        Self {
            inner: Arc::new(RwLock::new(Registry::default())),
            next_id: Arc::new(AtomicU64::new(1)),
        }
    }

    fn next_conn_id(&self) -> ConnId {
        self.next_id.fetch_add(1, Ordering::Relaxed)
    }

    /// Регистрирует соединение. `true`, если это первое соединение пользователя
    /// (то есть он только что появился в сети).
    async fn register(&self, conn_id: ConnId, user_id: i64, tx: mpsc::Sender<String>) -> bool {
        let mut reg = self.inner.write().await;
        reg.conns.insert(conn_id, Conn { user_id, tx });
        let conns = reg.by_user.entry(user_id).or_default();
        conns.insert(conn_id);
        conns.len() == 1
    }

    /// Снимает соединение с учёта. `true`, если это было последнее соединение
    /// пользователя (то есть он ушёл в офлайн).
    async fn unregister(&self, conn_id: ConnId) -> bool {
        let mut reg = self.inner.write().await;
        let Some(conn) = reg.conns.remove(&conn_id) else {
            return false;
        };
        let user_id = conn.user_id;
        let mut went_offline = false;
        if let Some(conns) = reg.by_user.get_mut(&user_id) {
            conns.remove(&conn_id);
            if conns.is_empty() {
                went_offline = true;
            }
        }
        if went_offline {
            reg.by_user.remove(&user_id);
        }
        went_offline
    }

    pub async fn online_users(&self) -> Vec<i64> {
        let reg = self.inner.read().await;
        reg.by_user.keys().copied().collect()
    }

    pub async fn is_online(&self, user_id: i64) -> bool {
        let reg = self.inner.read().await;
        reg.by_user.contains_key(&user_id)
    }

    /// Доставляет payload всем соединениям указанных пользователей, кроме
    /// `exclude` — соединения, из которого сообщение пришло.
    async fn send_to_users(&self, users: &[i64], exclude: Option<ConnId>, payload: &str) {
        let reg = self.inner.read().await;
        for user_id in users {
            let Some(conns) = reg.by_user.get(user_id) else {
                continue;
            };
            for conn_id in conns {
                if Some(*conn_id) == exclude {
                    continue;
                }
                if let Some(conn) = reg.conns.get(conn_id) {
                    // try_send не ждёт: переполненная очередь означает
                    // зависшего клиента, и терять сообщение лучше,
                    // чем блокировать всех остальных.
                    if let Err(e) = conn.tx.try_send(payload.to_string()) {
                        debug!("соединение {}: сообщение не доставлено ({})", conn_id, e);
                    }
                }
            }
        }
    }

    async fn send_to_conn(&self, conn_id: ConnId, payload: &str) {
        let reg = self.inner.read().await;
        if let Some(conn) = reg.conns.get(&conn_id) {
            let _ = conn.tx.try_send(payload.to_string());
        }
    }
}

pub async fn ws_handler(ws: WebSocketUpgrade, State(state): State<AppState>) -> impl IntoResponse {
    ws.on_upgrade(move |socket| handle_socket(socket, state))
}

async fn handle_socket(socket: WebSocket, state: AppState) {
    let (mut sender, mut receiver) = socket.split();

    // ---- 1. Аутентификация. Без неё соединение не живёт дольше AUTH_TIMEOUT.
    let auth = tokio::time::timeout(AUTH_TIMEOUT, async {
        while let Some(Ok(msg)) = receiver.next().await {
            match msg {
                WsMsg::Text(text) => match serde_json::from_str::<WsIncoming>(text.as_str()) {
                    Ok(WsIncoming::Auth { token }) => return Some(token),
                    _ => continue,
                },
                WsMsg::Close(_) => return None,
                _ => continue,
            }
        }
        None
    })
    .await;

    let token = match auth {
        Ok(Some(token)) => token,
        Ok(None) => return,
        Err(_) => {
            let payload = WsOutgoing::AuthError {
                message: "Authentication timeout".into(),
            }
            .to_json();
            let _ = sender.send(WsMsg::Text(payload.into())).await;
            return;
        }
    };

    let user_id = match verify_token(&token, &state.config.jwt_secret) {
        Ok(claims) => claims.sub,
        Err(e) => {
            warn!("ws: аутентификация не прошла: {}", e);
            let payload = WsOutgoing::AuthError {
                message: "Invalid or expired token".into(),
            }
            .to_json();
            let _ = sender.send(WsMsg::Text(payload.into())).await;
            return;
        }
    };

    let payload = WsOutgoing::AuthOk { user_id }.to_json();
    if sender.send(WsMsg::Text(payload.into())).await.is_err() {
        return;
    }

    // ---- 2. Регистрация соединения.
    let conn_id = state.ws.next_conn_id();
    let (tx, mut rx) = mpsc::channel::<String>(SEND_QUEUE);
    let came_online = state.ws.register(conn_id, user_id, tx.clone()).await;
    info!("ws: пользователь {} подключился (соединение {})", user_id, conn_id);

    // Снимок «кто сейчас в сети» — новому соединению.
    let others: Vec<i64> = state
        .ws
        .online_users()
        .await
        .into_iter()
        .filter(|id| *id != user_id)
        .collect();
    let _ = tx.try_send(WsOutgoing::OnlineList { users: others.clone() }.to_json());

    // Остальным — что пользователь появился (только если это его первое соединение).
    if came_online {
        let payload = WsOutgoing::Online {
            user_id,
            is_online: true,
        }
        .to_json();
        state.ws.send_to_users(&others, None, &payload).await;
    }

    // ---- 3. Отправка: единственное место, которое пишет в сокет.
    let mut send_task = tokio::spawn(async move {
        while let Some(payload) = rx.recv().await {
            if sender.send(WsMsg::Text(payload.into())).await.is_err() {
                break;
            }
        }
        let _ = sender.close().await;
    });

    // ---- 4. Keepalive: чтобы NAT не рвал простаивающее соединение.
    let ping_tx = tx.clone();
    let ping_task = tokio::spawn(async move {
        let mut ticker = tokio::time::interval(PING_INTERVAL);
        ticker.tick().await; // первый тик срабатывает сразу — пропускаем
        loop {
            ticker.tick().await;
            if ping_tx.try_send(WsOutgoing::Ping.to_json()).is_err() {
                break;
            }
        }
    });

    // ---- 5. Приём.
    let mut recv_task = {
        let state = state.clone();
        tokio::spawn(async move {
            while let Some(Ok(msg)) = receiver.next().await {
                match msg {
                    WsMsg::Text(text) => {
                        if let Err(err) = handle_incoming(conn_id, user_id, text.as_str(), &state).await
                        {
                            warn!("ws: пользователь {}: {}", user_id, err);
                            let payload = WsOutgoing::Error { message: err }.to_json();
                            state.ws.send_to_conn(conn_id, &payload).await;
                        }
                    }
                    WsMsg::Close(_) => break,
                    _ => {}
                }
            }
        })
    };

    tokio::select! {
        _ = &mut send_task => recv_task.abort(),
        _ = &mut recv_task => send_task.abort(),
    }
    ping_task.abort();

    // ---- 6. Разбор соединения.
    let went_offline = state.ws.unregister(conn_id).await;
    if went_offline {
        let payload = WsOutgoing::Online {
            user_id,
            is_online: false,
        }
        .to_json();
        let remaining = state.ws.online_users().await;
        state.ws.send_to_users(&remaining, None, &payload).await;
    }
    info!("ws: пользователь {} отключился (соединение {})", user_id, conn_id);
}

/// Обработка одного входящего сообщения.
///
/// `Err(...)` — текст, который будет отправлен клиенту как `{"type":"error"}`.
async fn handle_incoming(
    conn_id: ConnId,
    user_id: i64,
    raw: &str,
    state: &AppState,
) -> Result<(), String> {
    let incoming: WsIncoming = match serde_json::from_str(raw) {
        Ok(value) => value,
        Err(e) => {
            // Неизвестный или битый тип — не повод шуметь в логах на уровне warn.
            debug!("ws: сообщение не разобрано ({})", e);
            return Ok(());
        }
    };

    match incoming {
        // Повторная аутентификация в рамках живого соединения не требуется.
        WsIncoming::Auth { .. } => Ok(()),

        WsIncoming::Ping => {
            state
                .ws
                .send_to_conn(conn_id, &WsOutgoing::Pong.to_json())
                .await;
            Ok(())
        }

        WsIncoming::Pong => Ok(()),

        WsIncoming::Typing { chat_id } => {
            let members = chat_members(chat_id, state).await?;
            ensure_member(&members, user_id)?;
            let payload = WsOutgoing::Typing { chat_id, user_id }.to_json();
            state
                .ws
                .send_to_users(&members, Some(conn_id), &payload)
                .await;
            Ok(())
        }

        WsIncoming::Text {
            chat_id,
            content,
            client_id,
        } => {
            let content = content.trim().to_string();
            if content.is_empty() {
                return Err("Empty message".into());
            }
            if content.chars().count() > MAX_CONTENT_CHARS {
                return Err("Message is too long".into());
            }

            let members = chat_members(chat_id, state).await?;
            ensure_member(&members, user_id)?;

            let message =
                insert_message(state, chat_id, user_id, Some(content), None, "text").await?;

            let payload = WsOutgoing::Text(message.clone()).to_json();
            state
                .ws
                .send_to_users(&members, Some(conn_id), &payload)
                .await;

            let ack = WsOutgoing::Ack {
                client_id,
                id: message.id,
                chat_id,
                created_at: message.created_at.clone(),
                status: "saved".into(),
            }
            .to_json();
            state.ws.send_to_conn(conn_id, &ack).await;
            Ok(())
        }

        WsIncoming::File {
            chat_id,
            file_id,
            file_type,
            content,
            client_id,
        } => {
            if !crate::routes::files::is_valid_file_id(&file_id) {
                return Err("Invalid file id".into());
            }

            let members = chat_members(chat_id, state).await?;
            ensure_member(&members, user_id)?;

            let file_type = match file_type.as_deref() {
                Some("image") => "image",
                Some("voice") => "voice",
                _ => "file",
            };

            let message = insert_message(
                state,
                chat_id,
                user_id,
                content,
                Some(file_id),
                file_type,
            )
            .await?;

            let payload = WsOutgoing::File(message.clone()).to_json();
            state
                .ws
                .send_to_users(&members, Some(conn_id), &payload)
                .await;

            let ack = WsOutgoing::Ack {
                client_id,
                id: message.id,
                chat_id,
                created_at: message.created_at.clone(),
                status: "saved".into(),
            }
            .to_json();
            state.ws.send_to_conn(conn_id, &ack).await;
            Ok(())
        }
    }
}

fn ensure_member(members: &[i64], user_id: i64) -> Result<(), String> {
    if members.contains(&user_id) {
        Ok(())
    } else {
        Err("Not a member of this chat".into())
    }
}

async fn chat_members(chat_id: i64, state: &AppState) -> Result<Vec<i64>, String> {
    let rows: Vec<(i64,)> = sqlx::query_as("SELECT user_id FROM chat_members WHERE chat_id = ?")
        .bind(chat_id)
        .fetch_all(&state.pool)
        .await
        .map_err(|e| {
            tracing::error!("ws: не удалось прочитать участников чата: {}", e);
            "Internal error".to_string()
        })?;
    Ok(rows.into_iter().map(|(id,)| id).collect())
}

async fn insert_message(
    state: &AppState,
    chat_id: i64,
    sender_id: i64,
    content: Option<String>,
    file_id: Option<String>,
    file_type: &str,
) -> Result<Message, String> {
    let created_at = now_iso();

    let result = sqlx::query(
        "INSERT INTO messages (chat_id, sender_id, content, file_id, file_type, created_at) \
         VALUES (?, ?, ?, ?, ?, ?)",
    )
    .bind(chat_id)
    .bind(sender_id)
    .bind(content.as_deref())
    .bind(file_id.as_deref())
    .bind(file_type)
    .bind(created_at.as_str())
    .execute(&state.pool)
    .await
    .map_err(|e| {
        tracing::error!("ws: не удалось сохранить сообщение: {}", e);
        "Failed to save message".to_string()
    })?;

    Ok(Message {
        id: result.last_insert_rowid(),
        chat_id,
        sender_id,
        content,
        file_id,
        file_type: file_type.to_string(),
        created_at,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn tracks_several_devices_of_one_user() {
        let state = WsState::new();
        let (tx1, _rx1) = mpsc::channel::<String>(4);
        let (tx2, _rx2) = mpsc::channel::<String>(4);

        let first = state.next_conn_id();
        let second = state.next_conn_id();

        // Первое соединение переводит пользователя в онлайн, второе — уже нет.
        assert!(state.register(first, 7, tx1).await);
        assert!(!state.register(second, 7, tx2).await);
        assert_eq!(state.online_users().await, vec![7]);

        // Разрыв одного соединения не должен выбивать второе устройство.
        assert!(!state.unregister(first).await);
        assert!(state.is_online(7).await);

        assert!(state.unregister(second).await);
        assert!(!state.is_online(7).await);
        assert!(state.online_users().await.is_empty());
    }

    #[tokio::test]
    async fn delivers_to_everyone_except_the_sending_connection() {
        let state = WsState::new();
        let (tx1, mut rx1) = mpsc::channel::<String>(4);
        let (tx2, mut rx2) = mpsc::channel::<String>(4);
        let (tx3, mut rx3) = mpsc::channel::<String>(4);

        let sender_conn = state.next_conn_id();
        let same_user_other_device = state.next_conn_id();
        let peer_conn = state.next_conn_id();

        state.register(sender_conn, 1, tx1).await;
        state.register(same_user_other_device, 1, tx2).await;
        state.register(peer_conn, 2, tx3).await;

        state
            .send_to_users(&[1, 2], Some(sender_conn), "payload")
            .await;

        // Отправителю дубликат не нужен — он получит ack.
        assert!(rx1.try_recv().is_err());
        // А вот его второе устройство и собеседник получают сообщение.
        assert_eq!(rx2.try_recv().unwrap(), "payload");
        assert_eq!(rx3.try_recv().unwrap(), "payload");
    }

    #[tokio::test]
    async fn online_broadcast_does_not_deadlock() {
        // Регистрация и рассылка статуса идут подряд: если бы какая-то из
        // операций держала guard во время вызова другой, тест бы завис.
        let state = WsState::new();
        let (tx, mut rx) = mpsc::channel::<String>(4);
        let conn = state.next_conn_id();

        state.register(conn, 42, tx).await;
        let online = state.online_users().await;
        state.send_to_users(&online, None, "hello").await;

        assert_eq!(rx.try_recv().unwrap(), "hello");
    }
}
