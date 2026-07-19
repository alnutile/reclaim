// Vitals — desktop UI for the Large File Mover.
//
// The heavy lifting still lives in move-large-files.sh; this backend just:
//   * reports disk / drive / schedule status
//   * parses the move-log CSVs into a history
//   * runs the script and streams its output to the UI via events
use std::io::{BufRead, BufReader};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use tauri::{AppHandle, Emitter};

// --- Paths (match move-large-files.sh) --------------------------------------
const SCRIPT_PATH: &str = "/Users/alfrednutile/Apps/large-file-mover/move-large-files.sh";
const DATA_VOLUME: &str = "/System/Volumes/Data";
const DRIVE_MOUNT: &str = "/Volumes/ExternalDrive";
const LOG_DIR: &str = "/Volumes/ExternalDrive/OffloadedFromMac/_move-logs";
const LAUNCHD_LABEL: &str = "com.alfred.large-file-mover";
const LAUNCHD_PLIST: &str =
    "/Users/alfrednutile/Library/LaunchAgents/com.alfred.large-file-mover.plist";

// Only one script run at a time.
static RUNNING: AtomicBool = AtomicBool::new(false);

#[derive(serde::Serialize)]
struct DiskInfo {
    total_gb: f64,
    used_gb: f64,
    free_gb: f64,
    used_pct: f64,
}

#[derive(serde::Serialize)]
struct Status {
    disk: DiskInfo,
    drive_connected: bool,
    drive_free_gb: f64,
    schedule_enabled: bool,
    script_present: bool,
    running: bool,
}

#[derive(serde::Serialize)]
struct Move {
    name: String,
    folder: String, // top-level source folder, e.g. "Downloads"
    size_bytes: u64,
    moved_at: String,
    dest: String,
}

#[derive(serde::Serialize)]
struct History {
    total_files: u64,
    total_bytes: u64,
    moves: Vec<Move>, // most recent first, capped
}

/// Parse `df -k <path>` and return (total_kb, used_kb, avail_kb).
fn df_kb(path: &str) -> Option<(u64, u64, u64)> {
    let out = Command::new("df").arg("-k").arg(path).output().ok()?;
    let text = String::from_utf8_lossy(&out.stdout);
    let line = text.lines().nth(1)?; // skip header
    let cols: Vec<&str> = line.split_whitespace().collect();
    // Filesystem 1024-blocks Used Avail Capacity ...
    let total = cols.get(1)?.parse().ok()?;
    let used = cols.get(2)?.parse().ok()?;
    let avail = cols.get(3)?.parse().ok()?;
    Some((total, used, avail))
}

fn kb_to_gb(kb: u64) -> f64 {
    (kb as f64) / 1024.0 / 1024.0
}

#[tauri::command]
fn get_status() -> Status {
    let (total, used, avail) = df_kb(DATA_VOLUME).unwrap_or((0, 0, 0));
    let used_pct = if total > 0 {
        (used as f64 / total as f64) * 100.0
    } else {
        0.0
    };

    let drive_connected = std::path::Path::new(DRIVE_MOUNT).exists();
    let drive_free_gb = if drive_connected {
        df_kb(DRIVE_MOUNT).map(|(_, _, a)| kb_to_gb(a)).unwrap_or(0.0)
    } else {
        0.0
    };

    // launchd job loaded?
    let schedule_enabled = Command::new("launchctl")
        .arg("list")
        .arg(LAUNCHD_LABEL)
        .output()
        .map(|o| o.status.success())
        .unwrap_or(false)
        || std::path::Path::new(LAUNCHD_PLIST).exists();

    Status {
        disk: DiskInfo {
            total_gb: kb_to_gb(total),
            used_gb: kb_to_gb(used),
            free_gb: kb_to_gb(avail),
            used_pct,
        },
        drive_connected,
        drive_free_gb,
        schedule_enabled,
        script_present: std::path::Path::new(SCRIPT_PATH).exists(),
        running: RUNNING.load(Ordering::SeqCst),
    }
}

/// Split a CSV log line into (source, dest, size, moved_at).
/// Robust against commas in filenames: peel size + time from the right, then
/// split the remaining "source,dest" at the destination-root prefix.
fn parse_line(line: &str) -> Option<(String, String, u64, String)> {
    let (rest, moved_at) = line.rsplit_once(',')?;
    let (rest2, size_str) = rest.rsplit_once(',')?;
    let size: u64 = size_str.trim().parse().ok()?;
    let marker = format!(",{}", "/Volumes/ExternalDrive");
    let idx = rest2.find(&marker)?;
    let source = rest2[..idx].to_string();
    let dest = rest2[idx + 1..].to_string();
    Some((source, dest, size, moved_at.to_string()))
}

#[tauri::command]
fn get_history() -> History {
    let mut moves: Vec<Move> = Vec::new();
    let mut total_bytes: u64 = 0;

    if let Ok(entries) = std::fs::read_dir(LOG_DIR) {
        for entry in entries.flatten() {
            let path = entry.path();
            if path.extension().and_then(|e| e.to_str()) != Some("csv") {
                continue;
            }
            let Ok(content) = std::fs::read_to_string(&path) else {
                continue;
            };
            for line in content.lines() {
                if line.starts_with("source_path") || line.trim().is_empty() {
                    continue; // header / blank
                }
                if let Some((source, dest, size, moved_at)) = parse_line(line) {
                    total_bytes += size;
                    let name = dest.rsplit('/').next().unwrap_or(&dest).to_string();
                    // top-level folder under home: source is /Users/x/<Folder>/...
                    let folder = source
                        .strip_prefix("/Users/")
                        .and_then(|s| s.split_once('/').map(|(_, rest)| rest))
                        .and_then(|s| s.split('/').next())
                        .unwrap_or("")
                        .to_string();
                    moves.push(Move {
                        name,
                        folder,
                        size_bytes: size,
                        moved_at,
                        dest,
                    });
                }
            }
        }
    }

    let total_files = moves.len() as u64;
    // Most recent first (ISO timestamps sort lexically).
    moves.sort_by(|a, b| b.moved_at.cmp(&a.moved_at));
    moves.truncate(100);

    History {
        total_files,
        total_bytes,
        moves,
    }
}

/// Run the mover script. `mode` is one of:
///   "dry"    — preview only (no flags)
///   "go"     — move files (--go), leaving symlinks behind
///   "relink" — recreate symlinks for already-moved files (--relink)
/// Streams each output line to the frontend as a `mover-log` event, and emits
/// `mover-done` with the exit code when finished.
#[tauri::command]
fn run_mover(app: AppHandle, mode: String) -> Result<(), String> {
    if RUNNING
        .compare_exchange(false, true, Ordering::SeqCst, Ordering::SeqCst)
        .is_err()
    {
        return Err("A run is already in progress.".into());
    }

    std::thread::spawn(move || {
        let flag = match mode.as_str() {
            "go" => "--go",
            "relink" => "--relink",
            _ => "",
        };
        // Merge stderr into stdout so we stream one ordered log.
        let script = format!("'{}' {} 2>&1", SCRIPT_PATH, flag);

        let child = Command::new("/bin/bash")
            .arg("-lc")
            .arg(&script)
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn();

        let mut child = match child {
            Ok(c) => c,
            Err(e) => {
                let _ = app.emit("mover-log", format!("❌ failed to start: {e}"));
                let _ = app.emit("mover-done", -1);
                RUNNING.store(false, Ordering::SeqCst);
                return;
            }
        };

        if let Some(stdout) = child.stdout.take() {
            let reader = BufReader::new(stdout);
            for line in reader.lines().map_while(Result::ok) {
                let _ = app.emit("mover-log", line);
            }
        }

        let code = child.wait().ok().and_then(|s| s.code()).unwrap_or(-1);
        RUNNING.store(false, Ordering::SeqCst);
        let _ = app.emit("mover-done", code);
    });

    Ok(())
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_opener::init())
        .invoke_handler(tauri::generate_handler![
            get_status,
            get_history,
            run_mover
        ])
        .run(tauri::generate_context!())
        .expect("error while running tauri application");
}
