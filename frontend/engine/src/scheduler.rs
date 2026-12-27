// Scheduled tasks module: persisted cron-like tasks, run history, and a background runner.
use crate::models::{new_id, now};
use crate::state::AppState;
use axum::extract::{Path, Query, State};
use axum::http::StatusCode;
use axum::response::{IntoResponse, Response};
use axum::routing::{get, post};
use axum::{Json, Router};
use chrono::{DateTime, Datelike, Duration as ChronoDuration, Local, SecondsFormat, TimeZone, Utc, Weekday};
use rusqlite::{params, OptionalExtension};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::time::Instant;

// ---------------------------------------------------------------------------
// Errors
// ---------------------------------------------------------------------------

struct ApiError {
    status: StatusCode,
    message: String,
}

impl ApiError {
    fn new(status: StatusCode, message: impl Into<String>) -> Self {
        Self { status, message: message.into() }
    }
    fn bad(message: impl Into<String>) -> Self {
        Self::new(StatusCode::BAD_REQUEST, message)
    }
    fn not_found(message: impl Into<String>) -> Self {
        Self::new(StatusCode::NOT_FOUND, message)
    }
    fn conflict(message: impl Into<String>) -> Self {
        Self::new(StatusCode::CONFLICT, message)
    }
}

impl From<anyhow::Error> for ApiError {
    fn from(e: anyhow::Error) -> Self {
        Self::new(StatusCode::INTERNAL_SERVER_ERROR, format!("{e:#}"))
    }
}

impl IntoResponse for ApiError {
    fn into_response(self) -> Response {
        (self.status, Json(json!({ "error": self.message }))).into_response()
    }
}

type ApiResult<T> = std::result::Result<T, ApiError>;

// ---------------------------------------------------------------------------
// Models
// ---------------------------------------------------------------------------

const TASK_COLS: &str = "id, name, prompt, schedule, enabled, project_id, endpoint_id, model, mode, workspace_path, permission_mode, next_run_at, last_run_at, last_status, last_error, run_count, created_at, updated_at";
const RUN_COLS: &str = "id, task_id, status, started_at, finished_at, conversation_id, output, error, duration_ms";

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ScheduledTask {
    pub id: String,
    pub name: String,
    pub prompt: String,
    pub schedule: String,
    pub enabled: bool,
    pub project_id: Option<String>,
    pub endpoint_id: Option<String>,
    pub model: Option<String>,
    pub mode: String,
    pub workspace_path: String,
    pub permission_mode: String,
    pub next_run_at: Option<String>,
    pub last_run_at: Option<String>,
    pub last_status: Option<String>,
    pub last_error: Option<String>,
    pub run_count: i64,
    pub created_at: String,
    pub updated_at: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ScheduledRun {
    pub id: String,
    pub task_id: String,
    pub status: String,
    pub started_at: String,
    pub finished_at: Option<String>,
    pub conversation_id: Option<String>,
    pub output: Option<String>,
    pub error: Option<String>,
    pub duration_ms: Option<i64>,
}

fn task_from_row(row: &rusqlite::Row<'_>) -> rusqlite::Result<ScheduledTask> {
    Ok(ScheduledTask {
        id: row.get(0)?,
        name: row.get(1)?,
        prompt: row.get(2)?,
        schedule: row.get(3)?,
        enabled: row.get::<_, i64>(4)? != 0,
        project_id: row.get(5)?,
        endpoint_id: row.get(6)?,
        model: row.get(7)?,
        mode: row.get(8)?,
        workspace_path: row.get(9)?,
        permission_mode: row.get(10)?,
        next_run_at: row.get(11)?,
        last_run_at: row.get(12)?,
        last_status: row.get(13)?,
        last_error: row.get(14)?,
        run_count: row.get(15)?,
        created_at: row.get(16)?,
        updated_at: row.get(17)?,
    })
}

fn run_from_row(row: &rusqlite::Row<'_>) -> rusqlite::Result<ScheduledRun> {
    Ok(ScheduledRun {
        id: row.get(0)?,
        task_id: row.get(1)?,
        status: row.get(2)?,
        started_at: row.get(3)?,
        finished_at: row.get(4)?,
        conversation_id: row.get(5)?,
        output: row.get(6)?,
        error: row.get(7)?,
        duration_ms: row.get(8)?,
    })
}

// ---------------------------------------------------------------------------
// Lazy schema
// ---------------------------------------------------------------------------

fn ensure_schema(state: &AppState) -> anyhow::Result<()> {
    state.db.with_conn(|conn| {
        conn.execute_batch(
            r#"
            CREATE TABLE IF NOT EXISTS scheduled_tasks (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                prompt TEXT NOT NULL,
                schedule TEXT NOT NULL,
                enabled INTEGER NOT NULL DEFAULT 1,
                project_id TEXT,
                endpoint_id TEXT,
                model TEXT,
                mode TEXT NOT NULL DEFAULT 'chat',
                workspace_path TEXT NOT NULL DEFAULT '',
                permission_mode TEXT NOT NULL DEFAULT 'ask',
                next_run_at TEXT,
                last_run_at TEXT,
                last_status TEXT,
                last_error TEXT,
                run_count INTEGER NOT NULL DEFAULT 0,
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_scheduled_tasks_due
                ON scheduled_tasks(enabled, next_run_at);
            CREATE TABLE IF NOT EXISTS scheduled_runs (
                id TEXT PRIMARY KEY,
                task_id TEXT NOT NULL,
                status TEXT NOT NULL,
                started_at TEXT NOT NULL,
                finished_at TEXT,
                conversation_id TEXT,
                output TEXT,
                error TEXT,
                duration_ms INTEGER
            );
            CREATE INDEX IF NOT EXISTS idx_scheduled_runs_task
                ON scheduled_runs(task_id, started_at DESC);
            CREATE TABLE IF NOT EXISTS notifications (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                body TEXT NOT NULL DEFAULT '',
                kind TEXT NOT NULL DEFAULT 'info',
                read INTEGER NOT NULL DEFAULT 0,
                created_at TEXT NOT NULL
            );
            "#,
        )?;
        Ok(())
    })
}

// ---------------------------------------------------------------------------
// Schedule parsing
// ---------------------------------------------------------------------------

const SCHEDULE_HELP: &str = "Invalid schedule. Supported formats: \"every:<N>s|m|h\" (minimum 10 seconds), \"daily:HH:MM\", \"weekly:Mon,HH:MM\", \"once:YYYY-MM-DDTHH:MM:SSZ\" (RFC3339), or a plain integer number of minutes.";

fn utc_rfc3339(dt: DateTime<Utc>) -> String {
    dt.to_rfc3339_opts(SecondsFormat::Millis, true)
}

fn parse_hhmm(s: &str) -> Option<(u32, u32)> {
    let s = s.trim();
    let (h, m) = s.split_once(':')?;
    if h.is_empty() || m.is_empty() || h.len() > 2 || m.len() > 2 {
        return None;
    }
    if !h.chars().all(|c| c.is_ascii_digit()) || !m.chars().all(|c| c.is_ascii_digit()) {
        return None;
    }
    let h: u32 = h.parse().ok()?;
    let m: u32 = m.parse().ok()?;
    if h > 23 || m > 59 {
        return None;
    }
    Some((h, m))
}

fn parse_weekday(s: &str) -> Option<Weekday> {
    match s.trim().to_lowercase().as_str() {
        "mon" | "monday" => Some(Weekday::Mon),
        "tue" | "tues" | "tuesday" => Some(Weekday::Tue),
        "wed" | "wednesday" => Some(Weekday::Wed),
        "thu" | "thur" | "thurs" | "thursday" => Some(Weekday::Thu),
        "fri" | "friday" => Some(Weekday::Fri),
        "sat" | "saturday" => Some(Weekday::Sat),
        "sun" | "sunday" => Some(Weekday::Sun),
        _ => None,
    }
}

fn local_at(date: chrono::NaiveDate, h: u32, m: u32) -> Option<DateTime<Local>> {
    let ndt = date.and_hms_opt(h, m, 0)?;
    Local.from_local_datetime(&ndt).earliest()
}

/// Compute the next run time (UTC RFC3339 with millis) for a schedule string,
/// relative to `from` in local time. Returns `None` if the schedule is invalid.
pub fn compute_next_run(schedule: &str, from: DateTime<Local>) -> Option<String> {
    let s = schedule.trim();
    if s.is_empty() {
        return None;
    }
    let base_utc = from.with_timezone(&Utc);

    if let Some((kind, rest)) = s.split_once(':') {
        let kind_lower = kind.trim().to_lowercase();
        match kind_lower.as_str() {
            "every" => {
                let rest = rest.trim().to_lowercase();
                let unit = rest.chars().last()?;
                let num_part = &rest[..rest.len() - unit.len_utf8()];
                if !num_part.chars().all(|c| c.is_ascii_digit()) || num_part.is_empty() {
                    return None;
                }
                let n: i64 = num_part.parse().ok()?;
                if n <= 0 {
                    return None;
                }
                let secs = match unit {
                    's' => n,
                    'm' => n.checked_mul(60)?,
                    'h' => n.checked_mul(3600)?,
                    _ => return None,
                };
                if secs < 10 {
                    return None;
                }
                let next = base_utc.checked_add_signed(ChronoDuration::seconds(secs))?;
                return Some(utc_rfc3339(next));
            }
            "daily" => {
                let (h, m) = parse_hhmm(rest)?;
                let today = from.date_naive();
                for offset in 0..=2 {
                    let date = today.checked_add_signed(ChronoDuration::days(offset))?;
                    if let Some(ct) = local_at(date, h, m) {
                        if ct > from {
                            return Some(utc_rfc3339(ct.with_timezone(&Utc)));
                        }
                    }
                }
                return None;
            }
            "weekly" => {
                let (day_str, time_str) = rest.split_once(',')?;
                let wd = parse_weekday(day_str)?;
                let (h, m) = parse_hhmm(time_str)?;
                let today = from.date_naive();
                let cur = from.weekday().num_days_from_monday() as i64;
                let target = wd.num_days_from_monday() as i64;
                let delta = (target - cur).rem_euclid(7);
                for k in 0..=2 {
                    let date = today.checked_add_signed(ChronoDuration::days(delta + 7 * k))?;
                    if let Some(ct) = local_at(date, h, m) {
                        if ct > from {
                            return Some(utc_rfc3339(ct.with_timezone(&Utc)));
                        }
                    }
                }
                return None;
            }
            "once" => {
                let dt = DateTime::parse_from_rfc3339(rest.trim()).ok()?;
                return Some(utc_rfc3339(dt.with_timezone(&Utc)));
            }
            _ => return None,
        }
    }

    // Plain integer minutes.
    if s.chars().all(|c| c.is_ascii_digit()) {
        let mins: i64 = s.parse().ok()?;
        if mins <= 0 {
            return None;
        }
        let secs = mins.checked_mul(60)?;
        let next = base_utc.checked_add_signed(ChronoDuration::seconds(secs))?;
        return Some(utc_rfc3339(next));
    }

    None
}

fn is_once_schedule(schedule: &str) -> bool {
    schedule
        .trim()
        .split_once(':')
        .map(|(k, _)| k.trim().eq_ignore_ascii_case("once"))
        .unwrap_or(false)
}

// ---------------------------------------------------------------------------
// Data helpers
// ---------------------------------------------------------------------------

fn clean_opt(v: Option<String>) -> Option<String> {
    v.map(|s| s.trim().to_string()).filter(|s| !s.is_empty())
}

fn truncate_chars(s: &str, max: usize) -> String {
    if s.chars().count() <= max {
        s.to_string()
    } else {
        s.chars().take(max).collect()
    }
}

fn fetch_task(state: &AppState, id: &str) -> anyhow::Result<Option<ScheduledTask>> {
    state.db.with_conn(|conn| {
        let sql = format!("SELECT {TASK_COLS} FROM scheduled_tasks WHERE id=?1");
        let task = conn.query_row(&sql, params![id], task_from_row).optional()?;
        Ok(task)
    })
}

fn insert_running_run(state: &AppState, task_id: &str) -> anyhow::Result<ScheduledRun> {
    let run = ScheduledRun {
        id: new_id("srun"),
        task_id: task_id.to_string(),
        status: "running".into(),
        started_at: now(),
        finished_at: None,
        conversation_id: None,
        output: None,
        error: None,
        duration_ms: None,
    };
    state.db.with_conn(|conn| {
        conn.execute(
            "INSERT INTO scheduled_runs (id,task_id,status,started_at,finished_at,conversation_id,output,error,duration_ms) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9)",
            params![
                run.id,
                run.task_id,
                run.status,
                run.started_at,
                run.finished_at,
                run.conversation_id,
                run.output,
                run.error,
                run.duration_ms
            ],
        )?;
        Ok(())
    })?;
    Ok(run)
}

fn has_running_run(state: &AppState, task_id: &str) -> bool {
    state
        .db
        .with_conn(|conn| {
            let c: i64 = conn.query_row(
                "SELECT COUNT(*) FROM scheduled_runs WHERE task_id=?1 AND status='running'",
                params![task_id],
                |r| r.get(0),
            )?;
            Ok(c > 0)
        })
        .unwrap_or(false)
}

fn notify(state: &AppState, title: &str, body: &str, kind: &str) {
    let id = new_id("notif");
    let created_at = now();
    let res = state.db.with_conn(|conn| {
        conn.execute(
            "INSERT OR IGNORE INTO notifications (id,title,body,kind,read,created_at) VALUES (?1,?2,?3,?4,0,?5)",
            params![id, title, body, kind, created_at],
        )?;
        Ok(())
    });
    if let Err(e) = res {
        tracing::debug!("scheduler: notification insert skipped: {e:#}");
    }
}

fn finish_run(
    state: &AppState,
    task_id: &str,
    run_id: &str,
    ok: bool,
    conversation_id: Option<String>,
    output: Option<String>,
    error: Option<String>,
    duration_ms: i64,
    finished_at: &str,
) -> anyhow::Result<()> {
    let status = if ok { "completed" } else { "failed" };
    state.db.with_conn(|conn| {
        conn.execute(
            "UPDATE scheduled_runs SET status=?1, finished_at=?2, conversation_id=?3, output=?4, error=?5, duration_ms=?6 WHERE id=?7",
            params![
                status,
                finished_at,
                conversation_id.as_deref(),
                output.as_deref(),
                error.as_deref(),
                duration_ms,
                run_id
            ],
        )?;
        conn.execute(
            "UPDATE scheduled_tasks SET last_run_at=?1, last_status=?2, last_error=?3, run_count=run_count+1, updated_at=?4 WHERE id=?5",
            params![
                finished_at,
                status,
                if ok { None } else { error.as_deref() },
                finished_at,
                task_id
            ],
        )?;
        Ok(())
    })
}

async fn execute_run(state: AppState, task: ScheduledTask, run: ScheduledRun) {
    if let Err(e) = ensure_schema(&state) {
        tracing::warn!("scheduler: schema ensure failed during run: {e:#}");
    }
    let started = Instant::now();
    let result = crate::agent::run_scheduled_prompt(
        state.clone(),
        &task.prompt,
        clean_opt(task.project_id.clone()),
        clean_opt(task.endpoint_id.clone()),
        clean_opt(task.model.clone()),
        Some(task.mode.clone()),
        clean_opt(Some(task.workspace_path.clone())),
        Some(task.permission_mode.clone()),
    )
    .await;
    let elapsed_ms = started.elapsed().as_millis().min(i64::MAX as u128) as i64;
    let finished_at = now();

    match result {
        Ok((conversation_id, text)) => {
            let conv = if conversation_id.trim().is_empty() {
                None
            } else {
                Some(conversation_id)
            };
            let output = truncate_chars(&text, 20_000);
            if let Err(e) = finish_run(
                &state,
                &task.id,
                &run.id,
                true,
                conv,
                Some(output.clone()),
                None,
                elapsed_ms,
                &finished_at,
            ) {
                tracing::error!("scheduler: failed to record completed run {}: {e:#}", run.id);
            }
            let body = if output.trim().is_empty() {
                "Completed with no output.".to_string()
            } else {
                truncate_chars(output.trim(), 300)
            };
            notify(
                &state,
                &format!("Scheduled task completed: {}", task.name),
                &body,
                "scheduled_task",
            );
        }
        Err(e) => {
            let err = format!("{e:#}");
            if let Err(e2) = finish_run(
                &state,
                &task.id,
                &run.id,
                false,
                None,
                None,
                Some(err.clone()),
                elapsed_ms,
                &finished_at,
            ) {
                tracing::error!("scheduler: failed to record failed run {}: {e2:#}", run.id);
            }
            notify(
                &state,
                &format!("Scheduled task failed: {}", task.name),
                &truncate_chars(&err, 300),
                "scheduled_task_error",
            );
        }
    }
}

fn spawn_run(state: AppState, task: ScheduledTask, run: ScheduledRun) {
    tokio::spawn(async move {
        execute_run(state, task, run).await;
    });
}

// ---------------------------------------------------------------------------
// Background scheduler
// ---------------------------------------------------------------------------

async fn tick(state: &AppState) {
    if let Err(e) = ensure_schema(state) {
        tracing::warn!("scheduler: schema init failed: {e:#}");
        return;
    }
    let now_iso = now();
    let due: Vec<ScheduledTask> = match state.db.with_conn(|conn| {
        let sql = format!(
            "SELECT {TASK_COLS} FROM scheduled_tasks WHERE enabled=1 AND next_run_at IS NOT NULL AND next_run_at <= ?1 ORDER BY next_run_at ASC"
        );
        let mut stmt = conn.prepare(&sql)?;
        let rows = stmt.query_map(params![now_iso], task_from_row)?;
        let mut out = Vec::new();
        for r in rows {
            out.push(r?);
        }
        Ok(out)
    }) {
        Ok(v) => v,
        Err(e) => {
            tracing::warn!("scheduler: due query failed: {e:#}");
            return;
        }
    };

    for task in due {
        if has_running_run(state, &task.id) {
            // A previous run is still in progress; leave it due and retry next tick.
            continue;
        }
        let schedule = task.schedule.clone();
        let once = is_once_schedule(&schedule);
        let mut enabled = task.enabled;
        let next = if once {
            enabled = false;
            None
        } else {
            match compute_next_run(&schedule, Local::now()) {
                Some(n) => Some(n),
                None => {
                    tracing::warn!(
                        "scheduler: invalid schedule '{}' on task {}; disabling",
                        schedule,
                        task.id
                    );
                    enabled = false;
                    None
                }
            }
        };
        let ts = now();
        let upd = state.db.with_conn(|conn| {
            conn.execute(
                "UPDATE scheduled_tasks SET next_run_at=?1, enabled=?2, updated_at=?3 WHERE id=?4",
                params![next, enabled as i64, ts, task.id],
            )?;
            Ok(())
        });
        if let Err(e) = upd {
            tracing::warn!("scheduler: failed to advance task {}: {e:#}", task.id);
            continue;
        }
        match insert_running_run(state, &task.id) {
            Ok(run) => spawn_run(state.clone(), task, run),
            Err(e) => {
                tracing::warn!("scheduler: failed to create run for task {}: {e:#}", task.id);
            }
        }
    }
}

/// Infinite background loop that checks for due scheduled tasks every 10 seconds.
/// Spawn this once at startup: `tokio::spawn(scheduler::run_scheduler(state.clone()))`.
pub async fn run_scheduler(state: AppState) {
    if let Err(e) = ensure_schema(&state) {
        tracing::warn!("scheduler: schema init failed: {e:#}");
    }
    // On startup, mark any runs left in "running" by a previous process as failed.
    let _ = state.db.with_conn(|conn| {
        let ts = now();
        conn.execute(
            "UPDATE scheduled_runs SET status='failed', error=COALESCE(error, 'Interrupted by server restart'), finished_at=?1 WHERE status='running'",
            params![ts],
        )?;
        Ok(())
    });

    loop {
        let s = state.clone();
        match tokio::spawn(async move { tick(&s).await }).await {
            Ok(()) => {}
            Err(e) => tracing::error!("scheduler: tick task failed: {e}"),
        }
        tokio::time::sleep(std::time::Duration::from_secs(10)).await;
    }
}

// ---------------------------------------------------------------------------
// HTTP handlers
// ---------------------------------------------------------------------------

#[derive(Debug, Deserialize)]
struct CreateTaskReq {
    name: String,
    prompt: String,
    schedule: String,
    enabled: Option<bool>,
    project_id: Option<String>,
    endpoint_id: Option<String>,
    model: Option<String>,
    mode: Option<String>,
    workspace_path: Option<String>,
    permission_mode: Option<String>,
}

#[derive(Debug, Deserialize, Default)]
struct UpdateTaskReq {
    name: Option<String>,
    prompt: Option<String>,
    schedule: Option<String>,
    enabled: Option<bool>,
    project_id: Option<String>,
    endpoint_id: Option<String>,
    model: Option<String>,
    mode: Option<String>,
    workspace_path: Option<String>,
    permission_mode: Option<String>,
}

#[derive(Debug, Deserialize, Default)]
struct RunsQuery {
    limit: Option<usize>,
}

async fn list_tasks(State(state): State<AppState>) -> ApiResult<Json<Vec<ScheduledTask>>> {
    ensure_schema(&state)?;
    let tasks: Vec<ScheduledTask> = state.db.with_conn(|conn| {
        let sql = format!("SELECT {TASK_COLS} FROM scheduled_tasks ORDER BY created_at DESC");
        let mut stmt = conn.prepare(&sql)?;
        let rows = stmt.query_map([], task_from_row)?;
        let mut out = Vec::new();
        for r in rows {
            out.push(r?);
        }
        Ok(out)
    })?;
    Ok(Json(tasks))
}

async fn create_task(
    State(state): State<AppState>,
    Json(input): Json<CreateTaskReq>,
) -> ApiResult<Json<ScheduledTask>> {
    ensure_schema(&state)?;
    let name = input.name.trim().to_string();
    if name.is_empty() {
        return Err(ApiError::bad("Task name is required"));
    }
    let prompt = input.prompt.trim().to_string();
    if prompt.is_empty() {
        return Err(ApiError::bad("Task prompt is required"));
    }
    let schedule = input.schedule.trim().to_string();
    let next_run_at = compute_next_run(&schedule, Local::now())
        .ok_or_else(|| ApiError::bad(SCHEDULE_HELP))?;

    let ts = now();
    let task = ScheduledTask {
        id: new_id("task"),
        name,
        prompt,
        schedule,
        enabled: input.enabled.unwrap_or(true),
        project_id: clean_opt(input.project_id),
        endpoint_id: clean_opt(input.endpoint_id),
        model: clean_opt(input.model),
        mode: clean_opt(input.mode)
            .map(|m| m.to_lowercase())
            .unwrap_or_else(|| "chat".into()),
        workspace_path: input.workspace_path.unwrap_or_default().trim().to_string(),
        permission_mode: clean_opt(input.permission_mode)
            .map(|m| m.to_lowercase())
            .unwrap_or_else(|| "ask".into()),
        next_run_at: Some(next_run_at),
        last_run_at: None,
        last_status: None,
        last_error: None,
        run_count: 0,
        created_at: ts.clone(),
        updated_at: ts,
    };

    state.db.with_conn(|conn| {
        conn.execute(
            "INSERT INTO scheduled_tasks (id,name,prompt,schedule,enabled,project_id,endpoint_id,model,mode,workspace_path,permission_mode,next_run_at,last_run_at,last_status,last_error,run_count,created_at,updated_at) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,?15,?16,?17,?18)",
            params![
                task.id,
                task.name,
                task.prompt,
                task.schedule,
                task.enabled as i64,
                task.project_id,
                task.endpoint_id,
                task.model,
                task.mode,
                task.workspace_path,
                task.permission_mode,
                task.next_run_at,
                task.last_run_at,
                task.last_status,
                task.last_error,
                task.run_count,
                task.created_at,
                task.updated_at
            ],
        )?;
        Ok(())
    })?;

    Ok(Json(task))
}

async fn get_task(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> ApiResult<Json<ScheduledTask>> {
    ensure_schema(&state)?;
    let task = fetch_task(&state, &id)?.ok_or_else(|| ApiError::not_found("Scheduled task not found"))?;
    Ok(Json(task))
}

async fn update_task(
    State(state): State<AppState>,
    Path(id): Path<String>,
    Json(input): Json<UpdateTaskReq>,
) -> ApiResult<Json<ScheduledTask>> {
    ensure_schema(&state)?;
    let mut task = fetch_task(&state, &id)?
        .ok_or_else(|| ApiError::not_found("Scheduled task not found"))?;

    if let Some(name) = input.name {
        let name = name.trim().to_string();
        if name.is_empty() {
            return Err(ApiError::bad("Task name cannot be empty"));
        }
        task.name = name;
    }
    if let Some(prompt) = input.prompt {
        let prompt = prompt.trim().to_string();
        if prompt.is_empty() {
            return Err(ApiError::bad("Task prompt cannot be empty"));
        }
        task.prompt = prompt;
    }
    let mut schedule_changed = false;
    if let Some(schedule) = input.schedule {
        let schedule = schedule.trim().to_string();
        if schedule != task.schedule {
            schedule_changed = true;
        }
        task.schedule = schedule;
    }
    let was_enabled = task.enabled;
    if let Some(enabled) = input.enabled {
        task.enabled = enabled;
    }
    if let Some(project_id) = input.project_id {
        task.project_id = clean_opt(Some(project_id));
    }
    if let Some(endpoint_id) = input.endpoint_id {
        task.endpoint_id = clean_opt(Some(endpoint_id));
    }
    if let Some(model) = input.model {
        task.model = clean_opt(Some(model));
    }
    if let Some(mode) = input.mode {
        if let Some(m) = clean_opt(Some(mode)) {
            task.mode = m.to_lowercase();
        }
    }
    if let Some(workspace_path) = input.workspace_path {
        task.workspace_path = workspace_path.trim().to_string();
    }
    if let Some(permission_mode) = input.permission_mode {
        if let Some(p) = clean_opt(Some(permission_mode)) {
            task.permission_mode = p.to_lowercase();
        }
    }

    if schedule_changed {
        let next = compute_next_run(&task.schedule, Local::now())
            .ok_or_else(|| ApiError::bad(SCHEDULE_HELP))?;
        task.next_run_at = Some(next);
    } else if !was_enabled && task.enabled {
        let next = compute_next_run(&task.schedule, Local::now())
            .ok_or_else(|| ApiError::bad(SCHEDULE_HELP))?;
        task.next_run_at = Some(next);
    }
    task.updated_at = now();

    state.db.with_conn(|conn| {
        conn.execute(
            "UPDATE scheduled_tasks SET name=?1, prompt=?2, schedule=?3, enabled=?4, project_id=?5, endpoint_id=?6, model=?7, mode=?8, workspace_path=?9, permission_mode=?10, next_run_at=?11, updated_at=?12 WHERE id=?13",
            params![
                task.name,
                task.prompt,
                task.schedule,
                task.enabled as i64,
                task.project_id,
                task.endpoint_id,
                task.model,
                task.mode,
                task.workspace_path,
                task.permission_mode,
                task.next_run_at,
                task.updated_at,
                task.id
            ],
        )?;
        Ok(())
    })?;

    Ok(Json(task))
}

async fn delete_task(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> ApiResult<Json<Value>> {
    ensure_schema(&state)?;
    if fetch_task(&state, &id)?.is_none() {
        return Err(ApiError::not_found("Scheduled task not found"));
    }
    state.db.with_conn(|conn| {
        conn.execute("DELETE FROM scheduled_runs WHERE task_id=?1", params![id])?;
        conn.execute("DELETE FROM scheduled_tasks WHERE id=?1", params![id])?;
        Ok(())
    })?;
    Ok(Json(json!({ "ok": true })))
}

async fn toggle_task(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> ApiResult<Json<ScheduledTask>> {
    ensure_schema(&state)?;
    let mut task = fetch_task(&state, &id)?
        .ok_or_else(|| ApiError::not_found("Scheduled task not found"))?;
    task.enabled = !task.enabled;
    if task.enabled {
        let next = compute_next_run(&task.schedule, Local::now())
            .ok_or_else(|| ApiError::bad(SCHEDULE_HELP))?;
        task.next_run_at = Some(next);
    }
    task.updated_at = now();
    state.db.with_conn(|conn| {
        conn.execute(
            "UPDATE scheduled_tasks SET enabled=?1, next_run_at=?2, updated_at=?3 WHERE id=?4",
            params![task.enabled as i64, task.next_run_at, task.updated_at, task.id],
        )?;
        Ok(())
    })?;
    Ok(Json(task))
}

async fn run_task_now(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> ApiResult<Json<ScheduledRun>> {
    ensure_schema(&state)?;
    let task = fetch_task(&state, &id)?
        .ok_or_else(|| ApiError::not_found("Scheduled task not found"))?;
    if has_running_run(&state, &task.id) {
        return Err(ApiError::conflict("This task is already running"));
    }
    let run = insert_running_run(&state, &task.id)?;
    spawn_run(state.clone(), task, run.clone());
    Ok(Json(run))
}

async fn list_task_runs(
    State(state): State<AppState>,
    Path(id): Path<String>,
    Query(q): Query<RunsQuery>,
) -> ApiResult<Json<Vec<ScheduledRun>>> {
    ensure_schema(&state)?;
    if fetch_task(&state, &id)?.is_none() {
        return Err(ApiError::not_found("Scheduled task not found"));
    }
    let limit = q.limit.unwrap_or(20).clamp(1, 200) as i64;
    let runs: Vec<ScheduledRun> = state.db.with_conn(|conn| {
        let sql = format!(
            "SELECT {RUN_COLS} FROM scheduled_runs WHERE task_id=?1 ORDER BY started_at DESC LIMIT ?2"
        );
        let mut stmt = conn.prepare(&sql)?;
        let rows = stmt.query_map(params![id, limit], run_from_row)?;
        let mut out = Vec::new();
        for r in rows {
            out.push(r?);
        }
        Ok(out)
    })?;
    Ok(Json(runs))
}

async fn list_all_runs(
    State(state): State<AppState>,
    Query(q): Query<RunsQuery>,
) -> ApiResult<Json<Vec<ScheduledRun>>> {
    ensure_schema(&state)?;
    let limit = q.limit.unwrap_or(50).clamp(1, 200) as i64;
    let runs: Vec<ScheduledRun> = state.db.with_conn(|conn| {
        let sql = format!("SELECT {RUN_COLS} FROM scheduled_runs ORDER BY started_at DESC LIMIT ?1");
        let mut stmt = conn.prepare(&sql)?;
        let rows = stmt.query_map(params![limit], run_from_row)?;
        let mut out = Vec::new();
        for r in rows {
            out.push(r?);
        }
        Ok(out)
    })?;
    Ok(Json(runs))
}

async fn cancel_task(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> ApiResult<Json<Value>> {
    ensure_schema(&state)?;
    if fetch_task(&state, &id)?.is_none() {
        return Err(ApiError::not_found("Scheduled task not found"));
    }
    let running: Option<ScheduledRun> = state.db.with_conn(|conn| {
        let sql = format!(
            "SELECT {RUN_COLS} FROM scheduled_runs WHERE task_id=?1 AND status='running' ORDER BY started_at DESC LIMIT 1"
        );
        let run = conn.query_row(&sql, params![id], run_from_row).optional()?;
        Ok(run)
    })?;
    let Some(run) = running else {
        return Err(ApiError::bad("No running run to cancel"));
    };
    let ts = now();
    state.db.with_conn(|conn| {
        conn.execute(
            "UPDATE scheduled_runs SET status='failed', finished_at=?1, error='Cancelled by user' WHERE id=?2 AND status='running'",
            params![ts, run.id],
        )?;
        conn.execute(
            "UPDATE scheduled_tasks SET last_status='failed', last_error='Cancelled by user', updated_at=?1 WHERE id=?2",
            params![ts, id],
        )?;
        Ok(())
    })?;
    Ok(Json(json!({ "ok": true, "run_id": run.id })))
}

// ---------------------------------------------------------------------------
// Router
// ---------------------------------------------------------------------------

pub fn routes() -> Router<AppState> {
    Router::new()
        .route("/scheduled-tasks", get(list_tasks).post(create_task))
        .route(
            "/scheduled-tasks/{id}",
            get(get_task).put(update_task).delete(delete_task),
        )
        .route("/scheduled-tasks/{id}/toggle", post(toggle_task))
        .route("/scheduled-tasks/{id}/run", post(run_task_now))
        .route("/scheduled-tasks/{id}/cancel", post(cancel_task))
        .route("/scheduled-tasks/{id}/runs", get(list_task_runs))
        .route("/scheduled-runs", get(list_all_runs))
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

#[cfg(test)]
mod tests {
    use super::*;

    fn local(y: i32, mo: u32, d: u32, h: u32, mi: u32, s: u32) -> DateTime<Local> {
        Local.with_ymd_and_hms(y, mo, d, h, mi, s).single().unwrap()
    }

    fn parse_utc(s: &str) -> DateTime<Utc> {
        DateTime::parse_from_rfc3339(s).unwrap().with_timezone(&Utc)
    }

    #[test]
    fn every_and_plain_minutes() {
        let from = local(2026, 1, 5, 10, 0, 0);
        let out = compute_next_run("every:30m", from).unwrap();
        assert_eq!(parse_utc(&out) - from.with_timezone(&Utc), ChronoDuration::minutes(30));
        let out = compute_next_run("every:10s", from).unwrap();
        assert_eq!(parse_utc(&out) - from.with_timezone(&Utc), ChronoDuration::seconds(10));
        let out = compute_next_run("every:2h", from).unwrap();
        assert_eq!(parse_utc(&out) - from.with_timezone(&Utc), ChronoDuration::hours(2));
        assert!(compute_next_run("every:5s", from).is_none());
        assert!(compute_next_run("every:0m", from).is_none());
        let out = compute_next_run("15", from).unwrap();
        assert_eq!(parse_utc(&out) - from.with_timezone(&Utc), ChronoDuration::minutes(15));
        assert!(compute_next_run("0", from).is_none());
    }

    #[test]
    fn daily_next_occurrence() {
        let from = local(2026, 1, 5, 10, 0, 0);
        let out = compute_next_run("daily:09:30", from).unwrap();
        let dt = parse_utc(&out).with_timezone(&Local);
        assert_eq!(dt.date_naive(), chrono::NaiveDate::from_ymd_opt(2026, 1, 6).unwrap());
        assert_eq!(dt.format("%H:%M").to_string(), "09:30");
        let out = compute_next_run("daily:11:00", from).unwrap();
        let dt = parse_utc(&out).with_timezone(&Local);
        assert_eq!(dt.date_naive(), from.date_naive());
        assert_eq!(dt.format("%H:%M").to_string(), "11:00");
        assert!(compute_next_run("daily:25:00", from).is_none());
    }

    #[test]
    fn weekly_next_occurrence() {
        // 2026-01-05 is a Monday.
        let from = local(2026, 1, 5, 10, 0, 0);
        let out = compute_next_run("weekly:Mon,09:00", from).unwrap();
        let dt = parse_utc(&out).with_timezone(&Local);
        assert_eq!(dt.date_naive(), chrono::NaiveDate::from_ymd_opt(2026, 1, 12).unwrap());
        let out = compute_next_run("weekly:Wed,08:15", from).unwrap();
        let dt = parse_utc(&out).with_timezone(&Local);
        assert_eq!(dt.date_naive(), chrono::NaiveDate::from_ymd_opt(2026, 1, 7).unwrap());
        assert_eq!(dt.format("%H:%M").to_string(), "08:15");
        assert!(compute_next_run("weekly:Foo,09:00", from).is_none());
    }

    #[test]
    fn once_and_invalid() {
        let from = local(2026, 1, 5, 10, 0, 0);
        let out = compute_next_run("once:2026-02-01T12:30:00Z", from).unwrap();
        assert_eq!(parse_utc(&out), parse_utc("2026-02-01T12:30:00Z"));
        assert!(compute_next_run("once:not-a-date", from).is_none());
        assert!(compute_next_run("", from).is_none());
        assert!(compute_next_run("hourly", from).is_none());
        assert!(compute_next_run("every:10", from).is_none());
    }
}
