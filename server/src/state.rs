use std::sync::Arc;

use sqlx::SqlitePool;

use crate::config::Config;
use crate::ws::handler::WsState;

#[derive(Clone)]
pub struct AppState {
    pub pool: SqlitePool,
    pub config: Arc<Config>,
    pub ws: WsState,
}
