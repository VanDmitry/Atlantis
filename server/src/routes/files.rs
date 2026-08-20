use axum::{
    extract::{Multipart, Path, State},
    http::{header, HeaderMap},
    response::IntoResponse,
    Json,
};
use uuid::Uuid;

use crate::auth::extract_user_id;
use crate::errors::{ApiError, ApiResult};
use crate::models::UploadResponse;
use crate::state::AppState;

const MAX_EXT_LEN: usize = 10;
/// Длина UUID в каноническом виде с дефисами.
const UUID_LEN: usize = 36;

/// Идентификатор файла — это ровно `<uuid>.<ext>` и ничего больше.
///
/// Проверка нужна не для красоты: значение приходит из URL и подставляется
/// в путь на диске. Без неё запрос вида `..%2F..%2Fdb%2Fatlantis.db`
/// декодируется в `../../db/atlantis.db` и отдаёт файл базы данных.
pub fn is_valid_file_id(file_id: &str) -> bool {
    if file_id.is_empty() || file_id.len() > 64 {
        return false;
    }
    if file_id.contains('/') || file_id.contains('\\') || file_id.contains("..") {
        return false;
    }

    let mut parts = file_id.split('.');
    let name = match parts.next() {
        Some(value) => value,
        None => return false,
    };
    let ext = match parts.next() {
        Some(value) => value,
        None => return false,
    };
    if parts.next().is_some() {
        return false;
    }

    if name.len() != UUID_LEN || !name.chars().all(|c| c.is_ascii_hexdigit() || c == '-') {
        return false;
    }
    if ext.is_empty() || ext.len() > MAX_EXT_LEN || !ext.chars().all(|c| c.is_ascii_alphanumeric())
    {
        return false;
    }

    true
}

/// Расширение из имени, присланного клиентом: только ASCII-буквы и цифры.
fn sanitize_extension(file_name: &str) -> String {
    let ext = std::path::Path::new(file_name)
        .extension()
        .and_then(|e| e.to_str())
        .unwrap_or("")
        .to_lowercase();

    let cleaned: String = ext
        .chars()
        .filter(|c| c.is_ascii_alphanumeric())
        .take(MAX_EXT_LEN)
        .collect();

    if cleaned.is_empty() {
        "bin".to_string()
    } else {
        cleaned
    }
}

fn mime_for(file_id: &str) -> &'static str {
    match std::path::Path::new(file_id)
        .extension()
        .and_then(|e| e.to_str())
        .unwrap_or("")
    {
        "jpg" | "jpeg" => "image/jpeg",
        "png" => "image/png",
        "gif" => "image/gif",
        "webp" => "image/webp",
        "heic" => "image/heic",
        "mp4" => "video/mp4",
        "ogg" | "opus" => "audio/ogg",
        "m4a" | "aac" => "audio/mp4",
        "mp3" => "audio/mpeg",
        "wav" => "audio/wav",
        "pdf" => "application/pdf",
        "txt" => "text/plain; charset=utf-8",
        _ => "application/octet-stream",
    }
}

pub async fn upload_file(
    State(state): State<AppState>,
    headers: HeaderMap,
    mut multipart: Multipart,
) -> ApiResult<Json<UploadResponse>> {
    extract_user_id(&headers, &state.config.jwt_secret)?;

    let mut original_name = String::from("file");
    let mut content_type = String::from("application/octet-stream");
    let mut data: Option<Vec<u8>> = None;

    while let Some(field) = multipart.next_field().await? {
        let field_name = field.name().unwrap_or_default().to_string();
        if field_name != "file" {
            continue;
        }

        if let Some(name) = field.file_name() {
            if !name.trim().is_empty() {
                original_name = name.to_string();
            }
        }
        if let Some(ct) = field.content_type() {
            content_type = ct.to_string();
        }

        let bytes = field.bytes().await?;
        if bytes.len() > state.config.max_upload_bytes {
            return Err(ApiError::too_large(format!(
                "Файл больше {} МБ",
                state.config.max_upload_bytes / (1024 * 1024)
            )));
        }
        data = Some(bytes.to_vec());
    }

    let data = data.ok_or_else(|| ApiError::bad_request("Файл не передан"))?;
    if data.is_empty() {
        return Err(ApiError::bad_request("Файл пустой"));
    }

    let stored_name = format!("{}.{}", Uuid::new_v4(), sanitize_extension(&original_name));
    let path = std::path::Path::new(&state.config.upload_dir).join(&stored_name);

    tokio::fs::create_dir_all(&state.config.upload_dir).await?;
    tokio::fs::write(&path, &data).await?;

    Ok(Json(UploadResponse {
        file_id: stored_name,
        original_name,
        content_type,
        size: data.len(),
    }))
}

pub async fn download_file(
    State(state): State<AppState>,
    Path(file_id): Path<String>,
    headers: HeaderMap,
) -> ApiResult<impl IntoResponse> {
    let user_id = extract_user_id(&headers, &state.config.jwt_secret)?;

    if !is_valid_file_id(&file_id) {
        return Err(ApiError::bad_request("Некорректный идентификатор файла"));
    }

    // Файл виден только тем, кто состоит в чате, куда он был отправлен.
    // «Нет доступа» и «нет файла» отвечают одинаково — чтобы перебором
    // нельзя было выяснить, какие файлы существуют.
    let allowed: bool = sqlx::query_scalar(
        "SELECT EXISTS(
            SELECT 1 FROM messages m
            JOIN chat_members cm ON cm.chat_id = m.chat_id
            WHERE m.file_id = ? AND cm.user_id = ?
        )",
    )
    .bind(&file_id)
    .bind(user_id)
    .fetch_one(&state.pool)
    .await?;

    if !allowed {
        return Err(ApiError::not_found("Файл не найден"));
    }

    let path = std::path::Path::new(&state.config.upload_dir).join(&file_id);
    let data = tokio::fs::read(&path)
        .await
        .map_err(|_| ApiError::not_found("Файл не найден"))?;

    Ok((
        [
            (header::CONTENT_TYPE, mime_for(&file_id)),
            (header::X_CONTENT_TYPE_OPTIONS, "nosniff"),
            (header::CONTENT_DISPOSITION, "inline"),
        ],
        data,
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn accepts_generated_file_ids() {
        let id = format!("{}.jpg", Uuid::new_v4());
        assert!(is_valid_file_id(&id));
    }

    #[test]
    fn rejects_path_traversal() {
        assert!(!is_valid_file_id("../../db/atlantis.db"));
        assert!(!is_valid_file_id("..%2F..%2Fdb"));
        assert!(!is_valid_file_id("/etc/passwd"));
        assert!(!is_valid_file_id("..\\db\\atlantis.db"));
        assert!(!is_valid_file_id("atlantis.db"));
        assert!(!is_valid_file_id(""));
    }

    #[test]
    fn sanitizes_extensions() {
        assert_eq!(sanitize_extension("photo.JPG"), "jpg");
        assert_eq!(sanitize_extension("no-extension"), "bin");
        assert_eq!(sanitize_extension("archive.tar.gz"), "gz");
        assert_eq!(sanitize_extension("file.p_n-g"), "png");
    }
}
