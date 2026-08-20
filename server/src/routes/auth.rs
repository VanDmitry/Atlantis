use axum::{extract::State, http::HeaderMap, Json};
use bcrypt::{hash, verify, DEFAULT_COST};

use crate::auth::{create_token, extract_user_id};
use crate::errors::{ApiError, ApiResult};
use crate::models::*;
use crate::state::AppState;

const USERNAME_MIN: usize = 3;
const USERNAME_MAX: usize = 32;
const PASSWORD_MIN: usize = 4;
/// bcrypt учитывает только первые 72 байта пароля — длиннее принимать нечестно.
const PASSWORD_MAX_BYTES: usize = 72;

/// Логин приводится к нижнему регистру, чтобы `Ivan` и `ivan` были одним человеком.
fn normalize_username(raw: &str) -> ApiResult<String> {
    let name = raw.trim().to_lowercase();

    if name.chars().count() < USERNAME_MIN {
        return Err(ApiError::bad_request(format!(
            "Имя пользователя короче {} символов",
            USERNAME_MIN
        )));
    }
    if name.chars().count() > USERNAME_MAX {
        return Err(ApiError::bad_request(format!(
            "Имя пользователя длиннее {} символов",
            USERNAME_MAX
        )));
    }
    if !name
        .chars()
        .all(|c| c.is_alphanumeric() || c == '_' || c == '-' || c == '.')
    {
        return Err(ApiError::bad_request(
            "Имя пользователя может содержать только буквы, цифры и знаки _ - .",
        ));
    }

    Ok(name)
}

fn validate_password(password: &str) -> ApiResult<()> {
    if password.chars().count() < PASSWORD_MIN {
        return Err(ApiError::bad_request(format!(
            "Пароль короче {} символов",
            PASSWORD_MIN
        )));
    }
    if password.len() > PASSWORD_MAX_BYTES {
        return Err(ApiError::bad_request("Пароль слишком длинный"));
    }
    Ok(())
}

pub async fn register(
    State(state): State<AppState>,
    Json(req): Json<RegisterRequest>,
) -> ApiResult<Json<AuthResponse>> {
    let username = normalize_username(&req.username)?;
    validate_password(&req.password)?;

    let taken: bool = sqlx::query_scalar("SELECT EXISTS(SELECT 1 FROM users WHERE username = ?)")
        .bind(&username)
        .fetch_one(&state.pool)
        .await?;

    if taken {
        return Err(ApiError::conflict("Это имя уже занято"));
    }

    let password_hash = hash(&req.password, DEFAULT_COST)?;
    let created_at = now_iso();

    let result = sqlx::query(
        "INSERT INTO users (username, password_hash, created_at) VALUES (?, ?, ?)",
    )
    .bind(&username)
    .bind(&password_hash)
    .bind(&created_at)
    .execute(&state.pool)
    .await
    .map_err(|e| {
        // Гонка между проверкой выше и вставкой: полагаемся на UNIQUE в схеме.
        if let sqlx::Error::Database(db) = &e {
            if db.is_unique_violation() {
                return ApiError::conflict("Это имя уже занято");
            }
        }
        ApiError::from(e)
    })?;

    let user = User {
        id: result.last_insert_rowid(),
        username: username.clone(),
        created_at,
    };

    let token = create_token(
        user.id,
        &username,
        &state.config.jwt_secret,
        state.config.token_ttl_days,
    )?;

    Ok(Json(AuthResponse { token, user }))
}

pub async fn login(
    State(state): State<AppState>,
    Json(req): Json<LoginRequest>,
) -> ApiResult<Json<AuthResponse>> {
    let username = req.username.trim().to_lowercase();

    let row: Option<(i64, String, String, String)> = sqlx::query_as(
        "SELECT id, username, password_hash, created_at FROM users WHERE username = ?",
    )
    .bind(&username)
    .fetch_optional(&state.pool)
    .await?;

    // Один и тот же ответ на «нет такого пользователя» и «неверный пароль»,
    // чтобы нельзя было перебором выяснить, какие логины существуют.
    let (id, username, password_hash, created_at) =
        row.ok_or_else(|| ApiError::unauthorized("Неверное имя пользователя или пароль"))?;

    if !verify(&req.password, &password_hash)? {
        return Err(ApiError::unauthorized(
            "Неверное имя пользователя или пароль",
        ));
    }

    let token = create_token(
        id,
        &username,
        &state.config.jwt_secret,
        state.config.token_ttl_days,
    )?;

    Ok(Json(AuthResponse {
        token,
        user: User {
            id,
            username,
            created_at,
        },
    }))
}

/// Список пользователей — только для авторизованных.
pub async fn list_users(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> ApiResult<Json<Vec<User>>> {
    extract_user_id(&headers, &state.config.jwt_secret)?;

    let users: Vec<User> =
        sqlx::query_as("SELECT id, username, created_at FROM users ORDER BY username")
            .fetch_all(&state.pool)
            .await?;

    Ok(Json(users))
}

/// Кто я. Клиент вызывает это при старте, чтобы проверить сохранённый токен.
pub async fn me(State(state): State<AppState>, headers: HeaderMap) -> ApiResult<Json<User>> {
    let user_id = extract_user_id(&headers, &state.config.jwt_secret)?;

    let user: Option<User> =
        sqlx::query_as("SELECT id, username, created_at FROM users WHERE id = ?")
            .bind(user_id)
            .fetch_optional(&state.pool)
            .await?;

    user.map(Json)
        .ok_or_else(|| ApiError::unauthorized("Пользователь не найден"))
}
