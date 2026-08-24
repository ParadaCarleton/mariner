//! Long-running operation registry: copy/move/delete/etc. run in a worker
//! thread and report progress through this registry. The UI polls
//! `GET /api/ops/{id}` and can cancel or resolve conflicts.

use std::collections::HashMap;
use std::sync::{Arc, Condvar, Mutex};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OpStatus {
    Running,
    Conflict,
    Done,
    Cancelled,
    Error,
}

impl OpStatus {
    #[allow(dead_code)]
    pub fn as_str(&self) -> &'static str {
        match self {
            OpStatus::Running => "running",
            OpStatus::Conflict => "conflict",
            OpStatus::Done => "done",
            OpStatus::Cancelled => "cancelled",
            OpStatus::Error => "error",
        }
    }
}

#[derive(Debug, Clone)]
pub struct ConflictItem {
    pub src: String,
    pub dest: String,
    pub is_dir: bool,
}

/// Conflict resolution policy for copy/move.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ConflictPolicy {
    Ask,
    Replace,
    Skip,
    KeepBoth,
}

impl ConflictPolicy {
    pub fn parse(s: &str) -> ConflictPolicy {
        match s {
            "replace" => ConflictPolicy::Replace,
            "skip" => ConflictPolicy::Skip,
            "keep-both" => ConflictPolicy::KeepBoth,
            _ => ConflictPolicy::Ask,
        }
    }
    #[allow(dead_code)]
    pub fn as_str(&self) -> &'static str {
        match self {
            ConflictPolicy::Ask => "ask",
            ConflictPolicy::Replace => "replace",
            ConflictPolicy::Skip => "skip",
            ConflictPolicy::KeepBoth => "keep-both",
        }
    }
}

pub struct Op {
    pub id: u64,
    pub kind: &'static str,
    pub status: OpStatus,
    pub total_items: u64,
    pub done_items: u64,
    pub total_bytes: u64,
    pub done_bytes: u64,
    pub message: String,
    pub error: Option<String>,
    pub conflicts: Vec<ConflictItem>,
    /// Policy chosen by the user for the pending conflict batch (via /resolve).
    pub resolved_policy: Option<ConflictPolicy>,
    pub apply_to_all: bool,
    /// Set while the worker waits for conflict resolution.
    pub pending: bool,
    pub created_at: u64,
    pub finished_at: Option<u64>,
    /// Optional structured payload for finished ops (search matches, etc.).
    pub result: Option<crate::json::Json>,
}

impl Op {
    pub fn to_json(&self) -> crate::json::Json {
        let mut fields: Vec<(String, crate::json::Json)> = vec![
            ("id".to_string(), crate::json::Json::from(self.id)),
            ("kind".to_string(), crate::json::Json::from(self.kind)),
            ("status".to_string(), crate::json::Json::from(self.status.as_str())),
            ("totalItems".to_string(), crate::json::Json::from(self.total_items)),
            ("doneItems".to_string(), crate::json::Json::from(self.done_items)),
            ("totalBytes".to_string(), crate::json::Json::from(self.total_bytes)),
            ("doneBytes".to_string(), crate::json::Json::from(self.done_bytes)),
            ("message".to_string(), crate::json::Json::from(self.message.clone())),
            ("createdAt".to_string(), crate::json::Json::from(self.created_at)),
        ];
        if let Some(e) = &self.error {
            fields.push(("error".to_string(), crate::json::Json::from(e.clone())));
        }
        if !self.conflicts.is_empty() {
            let conflicts: Vec<crate::json::Json> = self
                .conflicts
                .iter()
                .map(|c| {
                    crate::json::Json::Obj(vec![
                        ("src".to_string(), crate::json::Json::from(c.src.clone())),
                        ("dest".to_string(), crate::json::Json::from(c.dest.clone())),
                        ("isDir".to_string(), crate::json::Json::from(c.is_dir)),
                    ])
                })
                .collect();
            fields.push(("conflicts".to_string(), crate::json::Json::Arr(conflicts)));
        }
        if let Some(t) = self.finished_at {
            fields.push(("finishedAt".to_string(), crate::json::Json::from(t)));
        }
        if let Some(r) = &self.result {
            fields.push(("result".to_string(), r.clone()));
        }
        crate::json::Json::Obj(fields)
    }
}

pub struct Registry {
    inner: Mutex<HashMap<u64, Arc<Mutex<Op>>>>,
    cv: Condvar,
    next_id: Mutex<u64>,
}

impl Registry {
    pub fn new() -> Registry {
        Registry {
            inner: Mutex::new(HashMap::new()),
            cv: Condvar::new(),
            next_id: Mutex::new(1),
        }
    }

    pub fn next_id(&self) -> u64 {
        let mut n = self.next_id.lock().unwrap();
        let id = *n;
        *n += 1;
        id
    }

    /// Register a new running op and return its id.
    pub fn start(&self, kind: &'static str) -> u64 {
        let id = self.next_id();
        let op = Arc::new(Mutex::new(Op {
            id,
            kind,
            status: OpStatus::Running,
            total_items: 0,
            done_items: 0,
            total_bytes: 0,
            done_bytes: 0,
            message: String::new(),
            error: None,
            conflicts: Vec::new(),
            resolved_policy: None,
            apply_to_all: false,
            pending: false,
            created_at: now_secs(),
            finished_at: None,
            result: None,
        }));
        self.inner.lock().unwrap().insert(id, op);
        id
    }

    pub fn get(&self, id: u64) -> Option<Arc<Mutex<Op>>> {
        self.inner.lock().unwrap().get(&id).cloned()
    }

    pub fn all(&self) -> Vec<Arc<Mutex<Op>>> {
        let mut ops: Vec<Arc<Mutex<Op>>> = self.inner.lock().unwrap().values().cloned().collect();
        ops.sort_by_key(|o| std::cmp::Reverse(o.lock().unwrap().id));
        ops
    }

    /// Prune finished ops older than `keep_secs`.
    #[allow(dead_code)]
    pub fn prune(&self, keep_secs: u64) {
        let now = now_secs();
        let mut inner = self.inner.lock().unwrap();
        let expired: Vec<u64> = inner
            .iter()
            .filter(|(_, op_arc)| {
                let op = op_arc.lock().unwrap();
                op.finished_at
                    .map(|t| now.saturating_sub(t) > keep_secs)
                    .unwrap_or(false)
            })
            .map(|(id, _)| *id)
            .collect();
        for id in expired {
            inner.remove(&id);
        }
    }

    // -- progress helpers ----------------------------------------------------

    pub fn set_total(&self, id: u64, items: u64, bytes: u64) {
        if let Some(op) = self.get(id) {
            let mut op = op.lock().unwrap();
            op.total_items = items;
            op.total_bytes = bytes;
        }
    }

    pub fn progress(&self, id: u64, done_items: u64, done_bytes: u64) {
        if let Some(op) = self.get(id) {
            let mut op = op.lock().unwrap();
            op.done_items = done_items;
            op.done_bytes = done_bytes;
        }
    }

    pub fn set_message(&self, id: u64, msg: &str) {
        if let Some(op) = self.get(id) {
            op.lock().unwrap().message = msg.to_string();
        }
    }

    pub fn finish(&self, id: u64, status: OpStatus, error: Option<&str>) {
        if let Some(op) = self.get(id) {
            let mut op = op.lock().unwrap();
            op.status = status;
            op.error = error.map(|s| s.to_string());
            op.finished_at = Some(now_secs());
        }
    }

    pub fn set_result(&self, id: u64, result: crate::json::Json) {
        if let Some(op) = self.get(id) {
            op.lock().unwrap().result = Some(result);
        }
    }

    /// True if the op has been cancelled (checked by workers between chunks).
    pub fn is_cancelled(&self, id: u64) -> bool {
        match self.get(id) {
            Some(op) => op.lock().unwrap().status == OpStatus::Cancelled,
            None => true,
        }
    }

    pub fn cancel(&self, id: u64) {
        if let Some(op) = self.get(id) {
            let mut op = op.lock().unwrap();
            if op.status == OpStatus::Running || op.status == OpStatus::Conflict {
                op.status = OpStatus::Cancelled;
                op.pending = false;
                self.cv.notify_all();
            }
        }
    }

    // -- conflict handling ----------------------------------------------------

    /// Pause the op and ask the user to resolve `conflicts`. Blocks the worker
    /// thread until `/resolve` is called (or the op is cancelled).
    pub fn ask_conflicts(&self, id: u64, conflicts: Vec<ConflictItem>) -> ConflictPolicy {
        {
            let op = match self.get(id) {
                Some(op) => op,
                None => return ConflictPolicy::Skip,
            };
            let mut op = op.lock().unwrap();
            if conflicts.is_empty() {
                return ConflictPolicy::Ask;
            }
            op.status = OpStatus::Conflict;
            op.conflicts = conflicts;
            op.pending = true;
            op.resolved_policy = None;
        }
        // Wait for resolution or cancellation (re-check `pending` on wake).
        let (guard, _) = self
            .cv
            .wait_timeout_while(
                self.inner.lock().unwrap(),
                std::time::Duration::from_secs(24 * 3600),
                |inner| {
                    inner
                        .get(&id)
                        .map(|o| o.lock().unwrap().pending)
                        .unwrap_or(false)
                },
            )
            .unwrap();
        drop(guard);
        match self.get(id) {
            Some(op) => {
                let op = op.lock().unwrap();
                if op.status == OpStatus::Cancelled {
                    ConflictPolicy::Skip
                } else {
                    op.resolved_policy.unwrap_or(ConflictPolicy::Skip)
                }
            }
            None => ConflictPolicy::Skip,
        }
    }

    /// Called by POST /api/ops/{id}/resolve.
    pub fn resolve(&self, id: u64, policy: ConflictPolicy, apply_to_all: bool) -> bool {
        let found = match self.get(id) {
            Some(op) => {
                let mut op = op.lock().unwrap();
                op.resolved_policy = Some(policy);
                op.apply_to_all = apply_to_all;
                op.pending = false;
                true
            }
            None => false,
        };
        self.cv.notify_all();
        found
    }
}

fn now_secs() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}
