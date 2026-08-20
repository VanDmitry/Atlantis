//! Работа с JWT: выпуск, проверка, извлечение пользователя из заголовков.
//!
//! Обработчики регистрации и логина живут в `routes::auth` — здесь только токены.

use axum::http::HeaderMap;
use jsonwebtoken::{encode, EncodingKey, Header};

use crate::errors::{ApiError, ApiResult};
use crate::models::Claims;

pub fn create_token(
    user_id: i64,
    username: &str,
    secret: &str,
    ttl_days: i64,
) -> Result<String, jsonwebtoken::errors::Error> {
    let exp = chrono::Utc::now()
        .checked_add_signed(chrono::Duration::days(ttl_days))
        .unwrap_or_else(|| chrono::Utc::now() + chrono::Duration::days(1))
        .timestamp() as usize;

    let claims = Claims {
        sub: user_id,
        username: username.to_string(),
        exp,
    };

    encode(
        &Header::default(),
        &claims,
        &EncodingKey::from_secret(secret.as_bytes()),
    )
}

pub fn verify_token(token: &str, secret: &str) -> Result<Claims, jsonwebtoken::errors::Error> {
    use jsonwebtoken::{decode, DecodingKey, Validation};
    let token_data = decode::<Claims>(
        token,
        &DecodingKey::from_secret(secret.as_bytes()),
        &Validation::default(),
    )?;
    Ok(token_data.claims)
}

/// Достаёт id пользователя из заголовка `Authorization: Bearer <token>`.
pub fn extract_user_id(headers: &HeaderMap, secret: &str) -> ApiResult<i64> {
    let header = headers
        .get(axum::http::header::AUTHORIZATION)
        .and_then(|v| v.to_str().ok())
        .ok_or_else(|| ApiError::unauthorized("Missing token"))?;

    let token = header
        .strip_prefix("Bearer ")
        .or_else(|| header.strip_prefix("bearer "))
        .ok_or_else(|| ApiError::unauthorized("Malformed Authorization header"))?;

    let claims = verify_token(token.trim(), secret)
        .map_err(|_| ApiError::unauthorized("Invalid or expired token"))?;

    Ok(claims.sub)
}
