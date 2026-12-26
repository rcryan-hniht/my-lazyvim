#!/usr/bin/env bash
set -euo pipefail

# Google Colab Monitor & Controller for tmux (Vi-modal fzf popup + status badge + watcher)
# Tracks sessions, Compute Units (balance/rate/ETA), history logs, on-demand VM probe,
# local supervisor jobs, and low-CU / unexpected-drop alerts.

export PATH="$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin:$PATH"

CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/tmux-colab"
STATE_FILE="${CACHE_DIR}/state.json"
ALERT_FILE="${CACHE_DIR}/alert.json"
PID_FILE="${CACHE_DIR}/watch.pid"
LOCK_DIR="${CACHE_DIR}/refresh.lock"
ACTION_LOCK="${CACHE_DIR}/action.lock"
COLAB_CFG_DIR="${COLAB_CLI_CONFIG_DIR:-$HOME/.config/colab-cli}"
COLAB_BIN="${COLAB_BIN:-$(command -v colab 2>/dev/null || printf '')}"
LOW_CU_THRESH="${COLAB_LOW_CU:-5.0}"
LOW_ETA_H="${COLAB_LOW_ETA_H:-1.0}"
ALERT_COOLDOWN="${COLAB_ALERT_COOLDOWN:-900}"
REFRESH_TTL="${COLAB_REFRESH_TTL:-15}"

mkdir -p "$CACHE_DIR"
chmod 700 "$CACHE_DIR" 2>/dev/null || true

shell_quote() {
	printf "'%s'" "${1//\'/\'\\\'\'}"
}

clean_lock() {
	rmdir "$LOCK_DIR" 2>/dev/null || rm -rf "$LOCK_DIR" 2>/dev/null || true
}

acquire_lock() {
	local now lock_mt
	if mkdir "$LOCK_DIR" 2>/dev/null; then
		return 0
	fi
	if [ -d "$LOCK_DIR" ]; then
		now="$(date +%s)"
		lock_mt="$(stat -c %Y "$LOCK_DIR" 2>/dev/null || printf '%s' "$now")"
		if ((now - lock_mt > 60)); then
			clean_lock
			mkdir "$LOCK_DIR" 2>/dev/null && return 0
		fi
	fi
	return 1
}

clean_action_lock() {
	rmdir "$ACTION_LOCK" 2>/dev/null || rm -rf "$ACTION_LOCK" 2>/dev/null || true
}

acquire_action_lock() {
	local now lock_mt
	if mkdir "$ACTION_LOCK" 2>/dev/null; then
		return 0
	fi
	if [ -d "$ACTION_LOCK" ]; then
		now="$(date +%s)"
		lock_mt="$(stat -c %Y "$ACTION_LOCK" 2>/dev/null || printf '%s' "$now")"
		if ((now - lock_mt > 60)); then
			clean_action_lock
			mkdir "$ACTION_LOCK" 2>/dev/null && return 0
		fi
	fi
	return 1
}

push_fzf_action() {
	local sock="${1:-}"
	local act="${2:-}"
	if [ -n "$sock" ] && [ -S "$sock" ] && [ -n "$act" ] && command -v curl >/dev/null 2>&1; then
		curl -fsS --max-time 1 --unix-socket "$sock" "http://localhost" -d "$act" >/dev/null 2>&1 || true
	fi
}

python_core() {
	python3 - "$CACHE_DIR" "$STATE_FILE" "$ALERT_FILE" "$COLAB_CFG_DIR" "$COLAB_BIN" "$LOW_CU_THRESH" "$LOW_ETA_H" "$ALERT_COOLDOWN" "$REFRESH_TTL" "$@" <<'PY'
import concurrent.futures, glob, json, os, re, shutil, subprocess, sys, time
from datetime import datetime, timezone

(
    CACHE_DIR,
    STATE_FILE,
    ALERT_FILE,
    COLAB_CFG_DIR,
    COLAB_BIN,
    LOW_CU_S,
    LOW_ETA_S,
    COOLDOWN_S,
    TTL_S,
    OP,
    *ARGS,
) = sys.argv[1:]

LOW_CU = float(LOW_CU_S or 5.0)
LOW_ETA_H = float(LOW_ETA_S or 1.0)
COOLDOWN = int(float(COOLDOWN_S or 900))
REFRESH_TTL = int(float(TTL_S or 15))
NOW = time.time()

os.makedirs(CACHE_DIR, mode=0o700, exist_ok=True)

SECRET_RE = re.compile(
    r"(?i)\b([A-Z0-9_]*(?:KEY|TOKEN|SECRET|PASS(?:WORD)?|AUTH|COOKIE|BEARER)[A-Z0-9_]*)\s*=\s*([^\s\"']+|\"[^\"]*\"|'[^']*')"
)
RAW_SECRET_RE = re.compile(r"\b(hf_[A-Za-z0-9]{10,}|sk-[A-Za-z0-9_-]{12,}|ya29\.[A-Za-z0-9._-]{12,}|ghp_[A-Za-z0-9]{12,})\b")


def redact_cmd(s):
    if not s:
        return ""
    s = SECRET_RE.sub(r"\1=[REDACTED]", s)
    s = RAW_SECRET_RE.sub("[REDACTED]", s)
    return s


def trunc(s, n):
    s = (s or "").replace("\r", " ").replace("\n", " ").strip()
    if n <= 0:
        return ""
    if len(s) <= n:
        return s
    return (s[: max(1, n - 2)] + "..") if n > 2 else s[:n]


def fmt_age(sec):
    if sec is None:
        return "never"
    sec = max(0, int(sec))
    if sec < 15:
        return "now"
    if sec < 60:
        return f"{sec}s"
    if sec < 3600:
        return f"{sec // 60}m"
    if sec < 86400:
        return f"{sec // 3600}h"
    return f"{sec // 86400}d"


def fmt_eta(hours):
    if hours is None or hours < 0:
        return "—"
    mins = int(round(hours * 60))
    if mins < 60:
        return f"{max(1, mins)}m"
    h, m = divmod(mins, 60)
    if h < 48:
        return f"{h}h{m:02d}m" if m else f"{h}h"
    d, rh = divmod(h, 24)
    return f"{d}d{rh}h"


def safe_name(name):
    return re.sub(r"[^A-Za-z0-9._-]", "_", name or "unknown")


def load_json(path, default=None):
    if not path or not os.path.isfile(path):
        return default
    try:
        with open(path, "r", encoding="utf-8") as fh:
            return json.load(fh)
    except Exception:
        return default


def save_json(path, data):
    os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
    tmp = f"{path}.tmp.{os.getpid()}"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            json.dump(data, fh, indent=2)
            fh.write("\n")
        os.chmod(tmp, 0o600)
        os.replace(tmp, path)
    except Exception:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def run_cmd(cmd, timeout=15):
    try:
        res = subprocess.run(
            cmd,
            capture_output=True,
            text=True,
            timeout=timeout,
            stdin=subprocess.DEVNULL,
        )
        return res.returncode, (res.stdout or "").strip(), (res.stderr or "").strip()
    except subprocess.TimeoutExpired:
        return 124, "", f"timeout after {timeout}s"
    except Exception as exc:
        return 1, "", str(exc)


def parse_usage(out):
    bal = None
    rate = None
    assigns = None
    for ln in (out or "").splitlines():
        m = re.search(r"Current balance:\s*([0-9]+(?:\.[0-9]+)?)", ln)
        if m:
            bal = float(m.group(1))
        m = re.search(r"Usage rate:\s*([0-9]+(?:\.[0-9]+)?)/hr", ln)
        if m:
            rate = float(m.group(1))
        m = re.search(r"Active assignments:\s*(\d+)", ln)
        if m:
            assigns = int(m.group(1))
    if bal is None and rate is None and assigns is None:
        return None
    eta_h = (bal / rate) if (bal is not None and rate and rate > 0) else None
    return {
        "balance": bal,
        "rate": rate,
        "assignments": assigns,
        "eta_hours": eta_h,
    }


def parse_session_line(ln):
    # Format: [name] endpoint | Hardware: X | Shape: Y | Variant: Z[ | Status: W]
    m = re.match(r"^\[([^\]]+)\]\s+(\S+)\s+\|\s+(.+)$", ln.strip())
    if not m:
        return None
    name, endpoint, rest = m.group(1), m.group(2), m.group(3)
    rec = {
        "name": name,
        "endpoint": endpoint,
        "hardware": "?",
        "shape": "STANDARD",
        "variant": "DEFAULT",
        "status": "ACTIVE",
        "busy": False,
        "running_file": None,
        "last_execution": None,
        "id": endpoint if name == "?" else name,
    }
    for part in [p.strip() for p in rest.split("|")]:
        k, sep, v = part.partition(":")
        if not sep:
            continue
        k = k.strip().lower()
        v = v.strip()
        if k == "hardware":
            rec["hardware"] = v
        elif k == "shape":
            rec["shape"] = v
        elif k == "variant":
            rec["variant"] = v
        elif k == "status":
            rec["status"] = v
            rec["busy"] = v.upper().startswith("BUSY")
            bm = re.match(r"BUSY\s*\((.+)\)", v)
            if bm:
                rec["running_file"] = bm.group(1)
    return rec


def parse_sessions_and_status(sess_out, stat_out, local_meta):
    by_ep = {}
    for ln in (sess_out or "").splitlines():
        rec = parse_session_line(ln)
        if rec:
            by_ep[rec["endpoint"]] = rec

    cur_rec = None
    for ln in (stat_out or "").splitlines():
        if ln.startswith("["):
            rec = parse_session_line(ln)
            if rec:
                prev = by_ep.get(rec["endpoint"])
                if prev:
                    prev.update({k: v for k, v in rec.items() if v not in (None, "?", "")})
                    cur_rec = prev
                else:
                    by_ep[rec["endpoint"]] = rec
                    cur_rec = rec
        elif cur_rec is not None and "Last Execution:" in ln:
            cur_rec["last_execution"] = ln.split("Last Execution:", 1)[1].strip()

    # Enrich non-secret fields from colab-cli/sessions.json if available
    for name, info in (local_meta or {}).items():
        ep = info.get("endpoint")
        if ep and ep in by_ep:
            rec = by_ep[ep]
            if rec["name"] == "?":
                rec["name"] = name
                rec["id"] = name
            if not rec.get("last_execution") and info.get("last_execution"):
                le = info["last_execution"]
                if isinstance(le, list) and len(le) >= 3:
                    cell = f" | Cell: {le[1]}" if le[1] else ""
                    rec["last_execution"] = f"{le[0]}{cell} at {le[2]}"
            if info.get("running"):
                rec["busy"] = True
                rec["running_file"] = info["running"]
                if rec["status"] == "ACTIVE":
                    rec["status"] = f"BUSY ({info['running']})"

    out = list(by_ep.values())
    out.sort(key=lambda r: (0 if r["busy"] else 1, r["name"], r["endpoint"]))
    return out


def read_local_sessions_meta():
    # SECURITY: Never extract or return the "token" field from sessions.json.
    p = os.path.join(COLAB_CFG_DIR, "sessions.json")
    raw = load_json(p, default={})
    if not isinstance(raw, dict):
        return {}
    meta = {}
    for k, v in raw.items():
        if not isinstance(v, dict):
            continue
        meta[k] = {
            "name": v.get("name") or k,
            "endpoint": v.get("endpoint") or "",
            "variant": v.get("variant") or "DEFAULT",
            "accelerator": v.get("accelerator") or "NONE",
            "machine_shape": v.get("machine_shape") or "STANDARD",
            "running": v.get("running"),
            "last_execution": v.get("last_execution"),
        }
    return meta


def scan_supervisors():
    rc, out, _ = run_cmd(["ps", "-eo", "pid=,ppid=,pcpu=,pmem=,etime=,args="], timeout=3)
    if rc != 0 or not out:
        return []
    sup_re = re.compile(r"(?:^|[\s/])(supervise_colab\.sh|colab\s+(?:new|exec|upload|download|run|ssh|repl|install)\b)")
    my_pid = str(os.getpid())
    found = []
    for ln in out.splitlines():
        parts = ln.strip().split(None, 5)
        if len(parts) < 6:
            continue
        pid, ppid, pcpu, pmem, etime, args = parts
        if pid == my_pid or "tmux-colab.sh" in args:
            continue
        if re.match(r"^(?:grep|pgrep|rg|ps)\b", args):
            continue
        if not sup_re.search(args):
            continue
        sess = ""
        m = re.search(r"(?:-s|--session)\s+([^\s]+)", args)
        if m:
            sess = m.group(1)
        cwd = ""
        try:
            cwd = os.readlink(f"/proc/{pid}/cwd")
        except Exception:
            pass
        found.append({
            "pid": pid,
            "ppid": ppid,
            "pcpu": pcpu,
            "pmem": pmem,
            "etime": etime,
            "session": sess,
            "cwd": cwd,
            "cmd": redact_cmd(args),
        })
    return found


def tail_bytes(path, max_bytes=262144):
    try:
        sz = os.path.getsize(path)
        with open(path, "rb") as fh:
            if sz > max_bytes:
                fh.seek(sz - max_bytes)
                fh.readline()
            return fh.read().decode("utf-8", errors="replace").splitlines()
    except Exception:
        return []


def index_history(active_names):
    hdir = os.path.join(COLAB_CFG_DIR, "history")
    if not os.path.isdir(hdir):
        return []
    items = []
    for path in glob.glob(os.path.join(hdir, "*.jsonl")):
        name = os.path.basename(path)[:-6]
        try:
            st = os.stat(path)
        except Exception:
            continue
        lines = tail_bytes(path, 65536)
        last_ev = {}
        for ln in reversed(lines):
            ln = ln.strip()
            if not ln.startswith("{"):
                continue
            try:
                last_ev = json.loads(ln)
                break
            except Exception:
                continue
        items.append({
            "name": name,
            "path": path,
            "size": st.st_size,
            "mtime": st.st_mtime,
            "active": name in active_names,
            "last_ts": last_ev.get("timestamp") or "",
            "last_type": last_ev.get("event_type") or "",
            "reason": last_ev.get("reason") or "",
        })
    items.sort(key=lambda x: x["mtime"], reverse=True)
    return items


def read_colab_log_tail(max_lines=12):
    p = os.path.join(COLAB_CFG_DIR, "colab.log")
    if not os.path.isfile(p):
        return []
    lines = tail_bytes(p, 131072)
    picked = []
    for ln in reversed(lines):
        if any(tag in ln for tag in ("WARNING", "ERROR", "CRITICAL")):
            picked.append(redact_cmd(ln.strip()))
            if len(picked) >= max_lines:
                break
    picked.reverse()
    return picked


def parse_history_events(name, limit=12):
    p = os.path.join(COLAB_CFG_DIR, "history", f"{name}.jsonl")
    if not os.path.isfile(p):
        return [], {}
    try:
        st = os.stat(p)
        meta = {"path": p, "size": st.st_size, "mtime": st.st_mtime}
    except Exception:
        meta = {"path": p, "size": 0, "mtime": 0}
    events = []
    for ln in tail_bytes(p, 262144):
        ln = ln.strip()
        if not ln.startswith("{"):
            continue
        try:
            events.append(json.loads(ln))
        except Exception:
            continue
    return events[-limit:], meta


def fmt_iso_short(ts_str):
    if not ts_str:
        return "—"
    try:
        dt = datetime.fromisoformat(ts_str.replace("Z", "+00:00")).astimezone()
        return dt.strftime("%d/%m %H:%M:%S")
    except Exception:
        return ts_str[:19]


def compute_badge_and_alerts(state, notify=True):
    alert_state = load_json(ALERT_FILE, default={})
    if not isinstance(alert_state, dict):
        alert_state = {}
    prev_names = set(alert_state.get("prev_active_names") or [])
    intentional = set(alert_state.get("intentional_stops") or [])
    last_cu_ts = float(alert_state.get("last_cu_alert_ts") or 0)
    last_drop_ts = float(alert_state.get("last_drop_alert_ts") or 0)
    last_err_ts = float(alert_state.get("last_err_alert_ts") or 0)

    sessions = state.get("sessions") or []
    supervisors = state.get("supervisors") or []
    usage = state.get("usage")
    consec_err = int(state.get("consecutive_errors") or 0)

    cur_names = {s.get("id") or s.get("name") for s in sessions if s.get("id") or s.get("name")}
    # Clear intentional stop markers once session is actually gone
    remaining_intentional = {n for n in intentional if n in cur_names}
    dropped = sorted(n for n in (prev_names - cur_names) if n not in intentional)

    bal = usage.get("balance") if isinstance(usage, dict) else None
    rate = usage.get("rate") if isinstance(usage, dict) else None
    eta_h = usage.get("eta_hours") if isinstance(usage, dict) else None

    has_vm = len(sessions) > 0
    has_sup = len(supervisors) > 0
    has_drop = bool(dropped)

    cu_low = False
    if bal is not None:
        if bal <= LOW_CU and (has_vm or has_sup):
            cu_low = True
        elif eta_h is not None and eta_h <= LOW_ETA_H and has_vm:
            cu_low = True

    is_active = 1 if has_vm else 0
    err_alert = (consec_err >= 3) and (has_vm or has_sup)
    is_alert = 1 if (cu_low or has_drop or err_alert) else 0

    if not COLAB_BIN or not os.path.exists(COLAB_BIN) or (not has_vm and not has_sup and not has_drop):
        state_tag = ""
        left = ""
        right = ""
        badge = ""
    else:
        cu_str = f"{bal:.2f} CU" if bal is not None else "— CU"
        right = f"{cu_str} · {fmt_eta(eta_h)}" if (has_vm and eta_h is not None) else cu_str
        if is_alert:
            state_tag = "alert"
            if has_drop and not has_vm:
                left = "󰢮 ! DROP"
            elif has_vm:
                hw = sessions[0].get("hardware") or "VM"
                left = f"󰢮 ! {hw}" if len(sessions) == 1 else f"󰢮 ! {len(sessions)}VM"
            else:
                left = "󰢮 ! ERR"
        elif has_vm:
            any_busy = any(s.get("busy") for s in sessions)
            state_tag = "busy" if any_busy else "idle_vm"
            hw = sessions[0].get("hardware") or "VM"
            left = f"󰢮 {hw}" if len(sessions) == 1 else f"󰢮 {len(sessions)}VM"
        else:
            state_tag = "wait"
            sup_name = next((sp.get("session") for sp in supervisors if sp.get("session")), "") or "colab"
            left = f"󰢮 ⟳ {trunc(sup_name, 12)}"
        badge = f"{left} · {right}"

    alert_msgs = []
    if has_drop and (NOW - last_drop_ts >= COOLDOWN):
        alert_msgs.append(f"󰢮 Colab session dropped: {', '.join(dropped)}")
        last_drop_ts = NOW
    if cu_low and (NOW - last_cu_ts >= COOLDOWN):
        eta_s = f" (~{fmt_eta(eta_h)} left)" if eta_h is not None else ""
        alert_msgs.append(f"󰢮 Colab CU low: {bal:.2f} CU{eta_s}")
        last_cu_ts = NOW
    if err_alert and (NOW - last_err_ts >= COOLDOWN):
        err_msg = trunc(state.get("last_error") or "API unreachable", 60)
        alert_msgs.append(f"󰢮 Colab sync error: {err_msg}")
        last_err_ts = NOW

    alert_state.update({
        "prev_active_names": sorted(cur_names),
        "intentional_stops": sorted(remaining_intentional),
        "last_cu_alert_ts": last_cu_ts,
        "last_drop_alert_ts": last_drop_ts,
        "last_err_alert_ts": last_err_ts,
    })
    save_json(ALERT_FILE, alert_state)

    if os.environ.get("TMUX"):
        run_cmd(["tmux", "set", "-gq", "@colab_state", state_tag], timeout=2)
        run_cmd(["tmux", "set", "-gq", "@colab_left", left], timeout=2)
        run_cmd(["tmux", "set", "-gq", "@colab_right", right], timeout=2)
        run_cmd(["tmux", "set", "-gq", "@colab_badge", badge], timeout=2)
        run_cmd(["tmux", "set", "-gq", "@colab_active", str(is_active)], timeout=2)
        run_cmd(["tmux", "set", "-gq", "@colab_alert", str(is_alert)], timeout=2)
        run_cmd(["tmux", "refresh-client", "-S"], timeout=2)
        if notify and alert_msgs:
            run_cmd(["tmux", "display-message", " | ".join(alert_msgs)], timeout=2)

    return badge, is_active, is_alert, alert_msgs


def refresh_state(force=False, notify=True):
    prev = load_json(STATE_FILE, default={})
    if not isinstance(prev, dict):
        prev = {}
    upd = prev.get("updated_at")
    if not force and isinstance(upd, (int, float)) and (NOW - upd) < REFRESH_TTL:
        # Still keep fast local supervisor/history view fresh
        prev["supervisors"] = scan_supervisors()
        active_names = {s.get("name") for s in (prev.get("sessions") or []) if s.get("name")}
        prev["history_index"] = index_history(active_names)
        save_json(STATE_FILE, prev)
        compute_badge_and_alerts(prev, notify=notify)
        return prev

    local_meta = read_local_sessions_meta()
    supervisors = scan_supervisors()
    log_tail = read_colab_log_tail()

    if not COLAB_BIN or not os.path.exists(COLAB_BIN):
        state = {
            "updated_at": NOW,
            "usage": prev.get("usage"),
            "sessions": prev.get("sessions") or [],
            "supervisors": supervisors,
            "history_index": index_history(set()),
            "colab_log_tail": log_tail,
            "consecutive_errors": int(prev.get("consecutive_errors") or 0) + 1,
            "last_error": "colab CLI not found",
        }
        save_json(STATE_FILE, state)
        compute_badge_and_alerts(state, notify=notify)
        return state

    with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
        fut_u = pool.submit(run_cmd, [COLAB_BIN, "usage"], 15)
        fut_s = pool.submit(run_cmd, [COLAB_BIN, "sessions"], 15)
        fut_st = pool.submit(run_cmd, [COLAB_BIN, "status"], 15)
        rc_u, out_u, err_u = fut_u.result()
        rc_s, out_s, err_s = fut_s.result()
        rc_st, out_st, err_st = fut_st.result()

    usage = parse_usage(out_u) if rc_u == 0 else prev.get("usage")
    if rc_s == 0 or rc_st == 0:
        sessions = parse_sessions_and_status(out_s if rc_s == 0 else "", out_st if rc_st == 0 else "", local_meta)
    else:
        sessions = prev.get("sessions") or []

    errs = []
    if rc_u != 0:
        errs.append(f"usage: {err_u or out_u or f'rc={rc_u}'}")
    if rc_s != 0 and rc_st != 0:
        errs.append(f"sessions: {err_s or out_s or f'rc={rc_s}'}")

    consec_err = 0 if not errs else (int(prev.get("consecutive_errors") or 0) + 1)
    active_names = {s.get("name") for s in sessions if s.get("name")}
    hist = index_history(active_names)

    state = {
        "updated_at": NOW,
        "usage": usage,
        "sessions": sessions,
        "supervisors": supervisors,
        "history_index": hist,
        "colab_log_tail": log_tail,
        "consecutive_errors": consec_err,
        "last_error": "; ".join(errs) if errs else "",
    }
    save_json(STATE_FILE, state)
    compute_badge_and_alerts(state, notify=notify)
    return state


def cmd_list():
    state = load_json(STATE_FILE, default={})
    if not isinstance(state, dict) or not state:
        state = {
            "updated_at": None,
            "usage": None,
            "sessions": [],
            "supervisors": scan_supervisors(),
            "history_index": index_history(set()),
            "colab_log_tail": read_colab_log_tail(),
            "consecutive_errors": 0,
            "last_error": "",
        }
    else:
        # Refresh fast local sources on every --list call
        state["supervisors"] = scan_supervisors()
        active_names = {s.get("name") for s in (state.get("sessions") or []) if s.get("name")}
        state["history_index"] = index_history(active_names)

    usage = state.get("usage")
    sessions = state.get("sessions") or []
    sups = state.get("supervisors") or []
    hist = state.get("history_index") or []
    upd = state.get("updated_at")
    err = state.get("last_error") or ""

    bal_s = f"{usage['balance']:.2f} CU" if isinstance(usage, dict) and usage.get("balance") is not None else "— CU"
    rate_s = f"{usage['rate']:.2f}/hr" if isinstance(usage, dict) and usage.get("rate") is not None else "0.00/hr"
    eta_s = f" · ETA {fmt_eta(usage.get('eta_hours'))}" if isinstance(usage, dict) and usage.get("eta_hours") else ""
    err_tag = f" \033[33m!\033[0m" if err else ""
    ov_disp = (
        f"\033[1;36m󰢮 Overview\033[0m  "
        f"\033[1m{bal_s}\033[0m \033[2m({rate_s}{eta_s}) · {len(sessions)} VM · {len(sups)} job · {fmt_age(NOW - upd if upd else None)}\033[0m{err_tag}"
    )
    print(f"overview|__overview__\t{ov_disp}")

    for s in sessions:
        sid = s.get("id") or s.get("name") or s.get("endpoint")
        name = s.get("name") or sid
        hw = s.get("hardware") or "?"
        shape = "HR" if "high" in (s.get("shape") or "").lower() else "STD"
        if s.get("busy"):
            dot = "\033[33m●\033[0m"
            st_lbl = f"\033[33mBUSY\033[0m"
        else:
            dot = "\033[32m●\033[0m"
            st_lbl = f"\033[32mIDLE\033[0m"
        ep_s = trunc(s.get("endpoint") or "", 12)
        disp = f"{dot} \033[1m{trunc(name, 16):<16}\033[0m  \033[36m{hw:<4}\033[0m \033[2m{shape:<3}\033[0m  {st_lbl}  \033[2m{ep_s}\033[0m"
        print(f"session|{sid}\t{disp}")

    for sp in sups:
        pid = sp["pid"]
        sess_tag = sp.get("session") or "supervisor"
        disp = (
            f"\033[35m⚙\033[0m \033[1m{trunc(sess_tag, 16):<16}\033[0m  "
            f"\033[2mpid:{pid:<7} {sp.get('etime',''):<9} {trunc(sp.get('cmd',''), 24)}\033[0m"
        )
        print(f"supervisor|{pid}\t{disp}")

    inactive_hist = [h for h in hist if not h.get("active")]
    if inactive_hist:
        for h in inactive_hist:
            nm = h["name"]
            age_s = fmt_age(NOW - h["mtime"])
            lt = h.get("last_type") or "log"
            lt_short = "term" if lt == "session_terminated" else ("exec" if lt == "execution" else trunc(lt, 8))
            disp = f"\033[2m○\033[0m {trunc(nm, 18):<18}  \033[2mhist · {age_s:<4} · {lt_short}\033[0m"
            print(f"history|{nm}\t{disp}")


def render_vm_block(name, max_w):
    vp = os.path.join(CACHE_DIR, f"vm-{safe_name(name)}.json")
    vm = load_json(vp)
    print(f"\033[1;34mVM Resources\033[0m")
    if not isinstance(vm, dict):
        print(f"  \033[2mNot probed yet — press [g] to probe live GPU/RAM/Disk via colab ssh\033[0m")
        return
    age_s = fmt_age(NOW - vm.get("probed_at", NOW))
    if vm.get("error"):
        print(f"  \033[33mProbe error ({age_s} ago): {trunc(vm['error'], max_w - 22)}\033[0m")
        return
    gpus = vm.get("gpus") or []
    if gpus:
        for g in gpus:
            print(f"  \033[1;32mGPU:\033[0m  {trunc(g, max_w - 8)}")
    else:
        print(f"  \033[2mGPU:  none (CPU runtime)\033[0m")
    if vm.get("ram"):
        print(f"  \033[1mRAM:\033[0m  {trunc(vm['ram'], max_w - 8)}")
    if vm.get("disk"):
        print(f"  \033[1mDisk:\033[0m {trunc(vm['disk'], max_w - 8)}")
    if vm.get("uptime"):
        print(f"  \033[1mHost:\033[0m {trunc(vm['uptime'], max_w - 8)} \033[2m(probed {age_s} ago)\033[0m")
    procs = vm.get("procs") or []
    if procs:
        print(f"  \033[2mTop processes:\033[0m")
        for pr in procs[:5]:
            print(f"    \033[2m{trunc(pr, max_w - 4)}\033[0m")


def render_history_events(name, max_w, limit=10, tail_lines=16):
    events, meta = parse_history_events(name, limit=limit)
    print(f"\033[1;35mHistory Log\033[0m  \033[2m({name}.jsonl · {meta.get('size', 0) // 1024} KB)\033[0m")
    if not events:
        print("  \033[2mNo recorded events in ~/.config/colab-cli/history/\033[0m")
        return
    last_exec_out = []
    for ev in events:
        ts_s = fmt_iso_short(ev.get("timestamp") or "")
        etype = ev.get("event_type") or "?"
        if etype == "execution":
            code_line = ""
            for ln in (ev.get("code") or "").splitlines():
                s = ln.strip()
                if s and not s.startswith(("#", "\"\"\"", "import ", "from ", "os.environ")):
                    code_line = s
                    break
            if not code_line:
                code_line = (ev.get("code") or "").splitlines()[0] if ev.get("code") else ""
            outs = ev.get("outputs") or []
            err_n = sum(1 for o in outs if o.get("output_type") == "error" and str(o.get("evalue")) != "0")
            tag = "\033[31mERR\033[0m" if err_n else "\033[32mOK \033[0m"
            print(f"  {tag} \033[2m{ts_s}\033[0m  {trunc(code_line, max(12, max_w - 28))}")
            # Capture outputs from latest execution
            cur_lines = []
            for o in outs:
                txt = o.get("text") or ""
                if isinstance(txt, list):
                    txt = "".join(txt)
                if txt:
                    cur_lines.extend(txt.splitlines())
                elif o.get("output_type") == "error" and str(o.get("evalue")) != "0":
                    cur_lines.append(f"{o.get('ename')}: {o.get('evalue')}")
            if cur_lines:
                last_exec_out = cur_lines
        else:
            rsn = ev.get("reason") or ev.get("detail") or ""
            print(f"  \033[36m•  \033[0m \033[2m{ts_s}\033[0m  {etype}" + (f" \033[2m({trunc(str(rsn), max_w - 36)})\033[0m" if rsn else ""))
    if last_exec_out:
        print()
        print(f"\033[1mLatest Execution Output\033[0m  \033[2m([L] full log)\033[0m")
        for ln in last_exec_out[-tail_lines:]:
            print(f"  \033[2m{trunc(redact_cmd(ln), max_w - 2)}\033[0m")


def cmd_preview(key):
    try:
        cols = max(44, int(os.environ.get("FZF_PREVIEW_COLUMNS") or 76))
    except Exception:
        cols = 76
    max_w = max(40, cols - 2)
    rule = "\033[2m" + ("─" * max_w) + "\033[0m"

    kind, _, target = (key or "").partition("|")
    state = load_json(STATE_FILE, default={})
    if not isinstance(state, dict):
        state = {}
    usage = state.get("usage")
    sessions = state.get("sessions") or []
    sups = scan_supervisors()
    log_tail = read_colab_log_tail(12)

    if kind == "overview" or not kind:
        upd = state.get("updated_at")
        print(f"\033[1;36m󰢮 Colab Account Overview\033[0m  \033[2m· updated {fmt_age(NOW - upd if upd else None)} · [Ctrl-r] sync\033[0m")
        print(rule)
        if isinstance(usage, dict):
            bal = usage.get("balance")
            rate = usage.get("rate")
            eta_h = usage.get("eta_hours")
            asgn = usage.get("assignments")
            bcol = "\033[31m" if (bal is not None and bal <= LOW_CU) else ("\033[33m" if (bal is not None and bal <= 15) else "\033[32m")
            bal_txt = f"{bal:.2f} CU" if bal is not None else "—"
            rate_txt = f"{rate:.2f} CU/hr" if rate is not None else "0.00 CU/hr"
            print(f"  Balance:     {bcol}\033[1m{bal_txt}\033[0m")
            print(f"  Burn rate:   {rate_txt}   \033[2m(ETA: {fmt_eta(eta_h)})\033[0m")
            print(f"  Assignments: {asgn if asgn is not None else len(sessions)} active")
        else:
            print("  \033[2mNo usage cache yet — syncing...\033[0m")
        if state.get("last_error"):
            print(f"  \033[33mLast error:  {trunc(state['last_error'], max_w - 15)}\033[0m")
        print(f"  \033[2mAlerts: low <= {LOW_CU:.1f} CU or <= {LOW_ETA_H:.1f}h ETA · unexpected VM drop\033[0m")
        print()
        print(f"\033[1;32mActive Sessions ({len(sessions)})\033[0m")
        if not sessions:
            print("  \033[2mNo active Colab runtimes\033[0m")
        else:
            for s in sessions:
                st = "\033[33mBUSY\033[0m" if s.get("busy") else "\033[32mIDLE\033[0m"
                print(f"  • \033[1m{s.get('name')}\033[0m  {s.get('hardware')}/{s.get('shape')}  {st}  \033[2m{s.get('endpoint')}\033[0m")
        print()
        print(f"\033[1;35mLocal Supervisors ({len(sups)})\033[0m")
        if not sups:
            print("  \033[2mNone running\033[0m")
        else:
            for sp in sups:
                print(f"  ⚙ \033[1mPID {sp['pid']}\033[0m \033[2m({sp['etime']})\033[0m {trunc(sp['cmd'], max_w - 22)}")
        print()
        print(f"\033[1;33mRecent colab.log Warnings / Errors\033[0m")
        if not log_tail:
            print("  \033[2mNo recent warnings or errors\033[0m")
        else:
            for ln in log_tail[-8:]:
                print(f"  \033[2m{trunc(ln, max_w - 2)}\033[0m")
        return

    if kind == "session":
        sess = next((s for s in sessions if (s.get("id") == target or s.get("name") == target or s.get("endpoint") == target)), None)
        print(f"\033[1;36m󰢮 Session: {target}\033[0m  \033[2m· [l] ssh · [g] gpu · [o] url · [R] kernel · [x] stop\033[0m")
        print(rule)
        if not sess:
            print("  \033[33mSession no longer active (press Ctrl-r to refresh)\033[0m")
        else:
            st_col = "\033[33m" if sess.get("busy") else "\033[32m"
            print(f"  Name:      \033[1m{sess.get('name')}\033[0m    Status: {st_col}{sess.get('status')}\033[0m")
            print(f"  Hardware:  {sess.get('hardware')}    Shape: {sess.get('shape')}    Variant: {sess.get('variant')}")
            print(f"  Endpoint:  \033[2m{sess.get('endpoint')}\033[0m")
            if sess.get("last_execution"):
                print(f"  Last Exec: \033[2m{trunc(sess['last_execution'], max_w - 13)}\033[0m")
        print()
        render_vm_block(target, max_w)
        print()
        render_history_events(sess.get("name", target) if sess else target, max_w, limit=8, tail_lines=14)
        return

    if kind == "supervisor":
        sp = next((p for p in sups if p["pid"] == target), None)
        print(f"\033[1;35m⚙ Local Supervisor PID {target}\033[0m")
        print(rule)
        if not sp:
            print("  \033[33mProcess exited\033[0m")
        else:
            print(f"  PID / PPID: {sp['pid']} / {sp['ppid']}    Elapsed: {sp['etime']}")
            print(f"  CPU / MEM:  {sp['pcpu']}% / {sp['pmem']}%")
            if sp.get("session"):
                print(f"  Session:    \033[1m{sp['session']}\033[0m")
            if sp.get("cwd"):
                print(f"  CWD:        \033[2m{trunc(sp['cwd'], max_w - 14)}\033[0m")
            print(f"  Command:")
            cmd_s = sp.get("cmd") or ""
            for i in range(0, len(cmd_s), max(20, max_w - 4)):
                print(f"    \033[2m{cmd_s[i:i + max(20, max_w - 4)]}\033[0m")
        print()
        print(f"\033[1;33mRecent colab.log Warnings / Errors\033[0m")
        if not log_tail:
            print("  \033[2mNo recent warnings or errors\033[0m")
        else:
            for ln in log_tail[-12:]:
                print(f"  \033[2m{trunc(ln, max_w - 2)}\033[0m")
        return

    if kind == "history":
        print(f"\033[1m○ Historical Session: {target}\033[0m  \033[2m· [L] full log in pager\033[0m")
        print(rule)
        render_history_events(target, max_w, limit=12, tail_lines=20)
        return

    print(f"\033[2mUnknown entry: {key}\033[0m")


def cmd_probe(key):
    kind, _, target = (key or "").partition("|")
    if kind != "session" or not target:
        if os.environ.get("TMUX"):
            run_cmd(["tmux", "display-message", "󰢮 Select an active session to probe GPU/RAM/Disk"], timeout=2)
        return
    if not COLAB_BIN or not os.path.exists(COLAB_BIN):
        return
    remote_cmd = (
        "echo '===GPU==='; "
        "(nvidia-smi --query-gpu=name,utilization.gpu,memory.used,memory.total,temperature.gpu,power.draw "
        "--format=csv,noheader 2>/dev/null || true); "
        "echo '===RAM==='; free -h | awk '/^Mem:/ {print $3 \" / \" $2 \" (avail \" $7 \")\"}'; "
        "echo '===DISK==='; df -h /content 2>/dev/null | awk 'NR==2 {print $3 \" / \" $2 \" (\" $5 \" used on \" $6 \")\"}'; "
        "echo '===HOST==='; printf '%s · %s cores · load %s\\n' \"$(uptime -p 2>/dev/null || uptime)\" \"$(nproc 2>/dev/null || echo ?)\" \"$(cut -d' ' -f1-3 /proc/loadavg 2>/dev/null || echo ?)\"; "
        "echo '===PROCS==='; ps -eo pid,pcpu,pmem,etime,args --sort=-pcpu | grep -iE 'python|torch|uv|ffmpeg|whisper' | grep -v grep | head -n 6"
    )
    rc, out, err = run_cmd([COLAB_BIN, "ssh", "-s", target, "--", "bash", "-lc", remote_cmd], timeout=20)
    vp = os.path.join(CACHE_DIR, f"vm-{safe_name(target)}.json")
    if rc != 0:
        save_json(vp, {"probed_at": NOW, "error": redact_cmd(err or out or f"rc={rc}")})
        if os.environ.get("TMUX"):
            run_cmd(["tmux", "display-message", f"󰢮 Probe failed ({target}): {trunc(err or out, 50)}"], timeout=2)
        return
    sec = ""
    parsed = {"probed_at": NOW, "gpus": [], "ram": "", "disk": "", "uptime": "", "procs": [], "error": ""}
    for ln in out.splitlines():
        s = ln.strip()
        if s in ("===GPU===", "===RAM===", "===DISK===", "===HOST===", "===PROCS==="):
            sec = s
            continue
        if not s:
            continue
        if sec == "===GPU===":
            parsed["gpus"].append(s)
        elif sec == "===RAM===":
            parsed["ram"] = s
        elif sec == "===DISK===":
            parsed["disk"] = s
        elif sec == "===HOST===":
            parsed["uptime"] = s
        elif sec == "===PROCS===":
            parsed["procs"].append(redact_cmd(s))
    save_json(vp, parsed)
    if os.environ.get("TMUX"):
        gsum = parsed["gpus"][0] if parsed["gpus"] else parsed["ram"] or "ok"
        run_cmd(["tmux", "display-message", f"󰢮 Probed {target}: {trunc(gsum, 60)}"], timeout=2)


def mark_intentional_stops(names):
    alert_state = load_json(ALERT_FILE, default={})
    if not isinstance(alert_state, dict):
        alert_state = {}
    cur = set(alert_state.get("intentional_stops") or [])
    cur.update(n for n in names if n)
    alert_state["intentional_stops"] = sorted(cur)
    save_json(ALERT_FILE, alert_state)


def cmd_action(act, key):
    kind, _, target = (key or "").partition("|")
    if act == "log":
        if kind not in ("session", "history") or not target:
            if os.environ.get("TMUX"):
                run_cmd(["tmux", "display-message", "󰢮 Select a session or history entry for [L]"], timeout=2)
            sys.exit(1)
        events, _ = parse_history_events(target, limit=80)
        if not events:
            print(f"No history log found for '{target}' in {COLAB_CFG_DIR}/history/")
            sys.exit(0)
        for ev in events:
            ts_s = fmt_iso_short(ev.get("timestamp") or "")
            etype = ev.get("event_type") or "?"
            print(f"\033[1;36m=== [{ts_s}] {etype} ===\033[0m")
            if etype == "execution":
                code = redact_cmd(ev.get("code") or "")
                for ln in code.splitlines()[:20]:
                    print(f"\033[33m> {ln}\033[0m")
                for o in (ev.get("outputs") or []):
                    txt = o.get("text") or ""
                    if isinstance(txt, list):
                        txt = "".join(txt)
                    if txt:
                        print(redact_cmd(txt.rstrip()))
                    elif o.get("output_type") == "error" and str(o.get("evalue")) != "0":
                        print(f"\033[31m{o.get('ename')}: {o.get('evalue')}\033[0m")
            else:
                print(json.dumps(ev, ensure_ascii=False))
            print()
        return

    if not COLAB_BIN or not os.path.exists(COLAB_BIN):
        if os.environ.get("TMUX"):
            run_cmd(["tmux", "display-message", "󰢮 colab CLI not found"], timeout=2)
        return

    if act == "stop-all":
        state = load_json(STATE_FILE, default={})
        names = [s.get("id") or s.get("name") for s in (state.get("sessions") or [])]
        mark_intentional_stops(names)
        rc, out, err = run_cmd([COLAB_BIN, "stop", "--all"], timeout=30)
        refresh_state(force=True, notify=False)
        if os.environ.get("TMUX"):
            msg = out or err or ("Stopped all sessions" if rc == 0 else f"stop --all rc={rc}")
            run_cmd(["tmux", "display-message", f"󰢮 {trunc(msg, 70)}"], timeout=2)
        return

    if kind != "session" or not target:
        if os.environ.get("TMUX"):
            run_cmd(["tmux", "display-message", f"󰢮 Select an active session first ({act})"], timeout=2)
        return

    if act == "stop":
        mark_intentional_stops([target])
        rc, out, err = run_cmd([COLAB_BIN, "stop", "-s", target], timeout=25)
        refresh_state(force=True, notify=False)
        if os.environ.get("TMUX"):
            msg = out or err or f"Stopped {target}"
            run_cmd(["tmux", "display-message", f"󰢮 {trunc(msg, 70)}"], timeout=2)
    elif act == "restart":
        rc, out, err = run_cmd([COLAB_BIN, "restart-kernel", "-s", target], timeout=25)
        refresh_state(force=True, notify=False)
        if os.environ.get("TMUX"):
            msg = out or err or (f"Kernel restarted: {target}" if rc == 0 else f"restart rc={rc}")
            run_cmd(["tmux", "display-message", f"󰢮 {trunc(msg, 70)}"], timeout=2)
    elif act == "url":
        rc, out, err = run_cmd([COLAB_BIN, "url", "-s", target], timeout=15)
        m = re.search(r"https://\S+", out or "")
        if rc == 0 and m:
            url = m.group(0)
            if shutil.which("wl-copy"):
                subprocess.run(["wl-copy"], input=url, text=True, stderr=subprocess.DEVNULL)
            if shutil.which("xdg-open"):
                subprocess.Popen(
                    ["xdg-open", url],
                    stdin=subprocess.DEVNULL,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    start_new_session=True,
                )
            if os.environ.get("TMUX"):
                run_cmd(["tmux", "display-message", f"󰢮 Opened & copied URL for {target}"], timeout=2)
        elif os.environ.get("TMUX"):
            run_cmd(["tmux", "display-message", f"󰢮 URL failed ({target}): {trunc(err or out, 50)}"], timeout=2)
    elif act == "ssh":
        if os.environ.get("TMUX"):
            wname = f"colab:{target[:18]}"
            q_bin = "'" + COLAB_BIN.replace("'", "'\\''") + "'"
            q_tgt = "'" + target.replace("'", "'\\''") + "'"
            run_cmd(["tmux", "new-window", "-n", wname, f"{q_bin} ssh -s {q_tgt}"], timeout=3)


if OP == "refresh":
    force = (ARGS[0] == "1") if ARGS else False
    sock = ARGS[1] if len(ARGS) > 1 else ""
    notify = (ARGS[2] != "0") if len(ARGS) > 2 else True
    state = refresh_state(force=force, notify=notify)
    if sock and os.path.exists(sock) and shutil.which("curl"):
        self_p = os.environ.get("TMUX_COLAB_SELF", "")
        if self_p:
            q_self = "'" + self_p.replace("'", "'\\''") + "'"
            run_cmd(
                ["curl", "-fsS", "--max-time", "1", "--unix-socket", sock, "http://localhost", "-d", f"reload-sync({q_self} --list)+refresh-preview"],
                timeout=2,
            )
elif OP == "next-interval":
    state = load_json(STATE_FILE, default={})
    sess = (state.get("sessions") or []) if isinstance(state, dict) else []
    sups = scan_supervisors()
    print("30" if (len(sess) > 0 or len(sups) > 0) else "180")
elif OP == "local-active":
    sups = scan_supervisors()
    meta = read_local_sessions_meta()
    print("1" if (len(sups) > 0 or len(meta) > 0) else "0")
elif OP == "list":
    cmd_list()
elif OP == "preview":
    cmd_preview(ARGS[0] if ARGS else "overview|__overview__")
elif OP == "probe":
    cmd_probe(ARGS[0] if ARGS else "")
elif OP == "action":
    cmd_action(ARGS[0] if ARGS else "", ARGS[1] if len(ARGS) > 1 else "")
PY
}

do_refresh() {
	local force="${1:-0}"
	local sock="${2:-}"
	local notify="${3:-1}"
	if acquire_lock; then
		trap clean_lock EXIT INT TERM
		TMUX_COLAB_SELF="$(realpath "${BASH_SOURCE[0]}")" python_core refresh "$force" "$sock" "$notify"
		clean_lock
		trap - EXIT INT TERM
	elif [ "$force" = "1" ]; then
		local i=0
		while ((i < 20)) && [ -d "$LOCK_DIR" ]; do
			sleep 0.15
			i=$((i + 1))
		done
		if acquire_lock; then
			trap clean_lock EXIT INT TERM
			TMUX_COLAB_SELF="$(realpath "${BASH_SOURCE[0]}")" python_core refresh "$force" "$sock" "$notify"
			clean_lock
			trap - EXIT INT TERM
		fi
	fi
}

spawn_bg_action() {
	local act="${1:-}"
	local key="${2:-}"
	local sock="${3:-}"
	local kind target self

	case "$act" in
		stop|restart|probe|url)
			kind="${key%%|*}"
			target="${key#*|}"
			if [ "$kind" != "session" ] || [ -z "$target" ]; then
				[ -n "${TMUX:-}" ] && tmux display-message "󰢮 Select an active session first (${act})" 2>/dev/null || true
				return 0
			fi
			;;
	esac

	if ! acquire_action_lock; then
		[ -n "${TMUX:-}" ] && tmux display-message "󰢮 Action already in progress..." 2>/dev/null || true
		return 0
	fi

	self="$(realpath "${BASH_SOURCE[0]}")"
	if command -v setsid >/dev/null 2>&1; then
		setsid "$self" --run-bg-action "$act" "$key" "$sock" </dev/null >/dev/null 2>&1 &
	else
		nohup "$self" --run-bg-action "$act" "$key" "$sock" </dev/null >/dev/null 2>&1 &
	fi
}

run_bg_action() {
	local act="${1:-}"
	local key="${2:-}"
	local sock="${3:-}"
	local self q_self target

	trap clean_action_lock EXIT INT TERM
	self="$(realpath "${BASH_SOURCE[0]}")"
	q_self="$(shell_quote "$self")"
	target="${key#*|}"

	if [ -n "${TMUX:-}" ]; then
		case "$act" in
			stop) tmux display-message "󰢮 Stopping ${target}..." 2>/dev/null || true ;;
			stop-all) tmux display-message "󰢮 Stopping all sessions..." 2>/dev/null || true ;;
			restart) tmux display-message "󰢮 Restarting kernel: ${target}..." 2>/dev/null || true ;;
			probe) tmux display-message "󰢮 Probing ${target}..." 2>/dev/null || true ;;
			url) tmux display-message "󰢮 Opening URL for ${target}..." 2>/dev/null || true ;;
			refresh) tmux display-message "󰢮 Syncing Colab..." 2>/dev/null || true ;;
		esac
	fi

	case "$act" in
		probe)
			python_core probe "$key" || true
			push_fzf_action "$sock" "refresh-preview"
			;;
		refresh)
			do_refresh 1 "$sock" 1 || true
			[ -n "${TMUX:-}" ] && tmux display-message "󰢮 Synced Colab" 2>/dev/null || true
			;;
		url)
			python_core action url "$key" || true
			;;
		stop|stop-all|restart)
			python_core action "$act" "$key" || true
			push_fzf_action "$sock" "reload-sync(${q_self} --list)+refresh-preview"
			;;
	esac
}

watch_loop() {
	if [ -f "$PID_FILE" ]; then
		local old_pid cmdline
		old_pid="$(cat "$PID_FILE" 2>/dev/null || true)"
		if [ -n "$old_pid" ] && kill -0 "$old_pid" 2>/dev/null; then
			cmdline="$(tr '\0' ' ' <"/proc/${old_pid}/cmdline" 2>/dev/null || true)"
			if [[ "$cmdline" == *tmux-colab.sh* ]]; then
				exit 0
			fi
		fi
	fi
	printf '%s\n' "$$" >"$PID_FILE"
	chmod 600 "$PID_FILE" 2>/dev/null || true
	trap 'rm -f "$PID_FILE"; clean_lock' EXIT INT TERM

	local idle_elapsed=0
	while tmux list-sessions >/dev/null 2>&1; do
		local wait_sec
		wait_sec="$(python_core next-interval 2>/dev/null || echo 60)"
		if [ "$wait_sec" = "180" ]; then
			sleep 10 || break
			tmux list-sessions >/dev/null 2>&1 || break
			idle_elapsed=$((idle_elapsed + 10))
			if [ "$(python_core local-active 2>/dev/null || echo 0)" = "1" ] || ((idle_elapsed >= 180)); then
				idle_elapsed=0
				do_refresh 1 "" 1 || true
			fi
		else
			idle_elapsed=0
			sleep "$wait_sec" || break
			tmux list-sessions >/dev/null 2>&1 || break
			do_refresh 1 "" 1 || true
		fi
	done
}

open_log_pager() {
	local key="${1:-}"
	local tmp_out
	tmp_out="$(mktemp)"
	if python_core action log "$key" >"$tmp_out"; then
		if [ -s "$tmp_out" ]; then
			less -R +G "$tmp_out" || true
		fi
	fi
	rm -f "$tmp_out"
}

list_keymaps() {
	cat <<'EOF' | awk -F '\t' '{
		scope = $1
		key = $2
		desc = $3
		color = "\033[36m"
		if (scope == "[State]") color = "\033[33m"
		else if (scope == "[tmux]") color = "\033[32m"
		printf "%s%-8s\033[0m  \033[1m%-18s\033[0m  %s\n", color, scope, key, desc
	}'
[Popup]	j / k	Move cursor down / up
[Popup]	l / Enter	SSH into selected VM / view log / sync overview
[Popup]	g	Probe VM hardware (GPU, VRAM, RAM, uptime via SSH)
[Popup]	o	Copy Colab runtime URL to clipboard
[Popup]	R	Restart selected VM (or local supervisor if attached)
[Popup]	x	Stop / delete selected VM
[Popup]	X	Stop all running VMs
[Popup]	L	Open full log in pager (less)
[Popup]	Ctrl-r	Force sync sessions, quota, and preview
[Popup]	Ctrl-u / Ctrl-d	Scroll preview half-page up / down
[Popup]	PgUp / PgDn	Scroll preview half-page up / down
[Popup]	/	Open search input (Esc returns to normal mode)
[Popup]	q / Esc	Close popup
[Popup]	? / F1	Open keybindings & state legend
[State]	busy	Running VM or active local Colab job (accent badge)
[State]	idle_vm	Running VM with no local Colab process (info badge)
[State]	wait	Local Colab process running, waiting for VM (muted badge)
[State]	alert	Low Compute Units / ETA or unexpected VM drop (red badge)
[State]	(hidden)	No running VM and no local Colab process
[tmux]	prefix + M	Open Colab Monitor popup
EOF
}

fzf_theme_args() {
	local vals bg surf fg muted acc
	vals="$(tmux display-message -p '#{E:@theme-bg} #{E:@theme-surface} #{E:@theme-fg} #{E:@theme-muted} #{E:@theme-accent}' 2>/dev/null || true)"
	read -r bg surf fg muted acc <<<"$vals"
	if [[ "$surf" =~ ^#[0-9a-fA-F]{6}$ ]] && [[ "$fg" =~ ^#[0-9a-fA-F]{6}$ ]] && [[ "$muted" =~ ^#[0-9a-fA-F]{6}$ ]] && [[ "$acc" =~ ^#[0-9a-fA-F]{6}$ ]]; then
		printf -- '--color=bg+:%s,fg+:%s,hl:%s,hl+:%s,info:%s,prompt:%s,pointer:%s,marker:%s,spinner:%s,header:%s,border:%s,gutter:-1' \
			"$surf" "$fg" "$acc" "$acc" "$muted" "$acc" "$acc" "$acc" "$acc" "$muted" "$surf"
	fi
}

run_keymaps_finder() {
	local color_arg
	color_arg="$(fzf_theme_args || true)"
	list_keymaps | SHELL=/bin/bash fzf \
		--ansi \
		${color_arg:+"$color_arg"} \
		--height=100% \
		--border=none \
		--margin=0 \
		--padding=0,1 \
		--layout=reverse \
		--no-scrollbar \
		--no-separator \
		--info=inline-right \
		--pointer='▌' \
		--prompt='/ ' \
		--header='j/k: move · /: find · q/l/Enter/Esc/?: back' \
		--bind='start:hide-input' \
		--bind='j:down,k:up,l:abort,q:abort,enter:abort,?:abort,f1:abort' \
		--bind='/:show-input+unbind(j,k,l,q,/,?)' \
		--bind='esc:transform:if [ "$FZF_INPUT_STATE" = hidden ]; then echo abort; else echo "hide-input+rebind(j,k,l,q,/,?)"; fi' || true
}

run_popup() {
	if ! command -v fzf >/dev/null 2>&1 || ! command -v python3 >/dev/null 2>&1; then
		tmux display-message "tmux-colab: requires fzf and python3" 2>/dev/null || printf 'tmux-colab: requires fzf and python3\n' >&2
		exit 1
	fi

	local self q_self run_dir sock_file q_sock
	self="$(realpath "${BASH_SOURCE[0]}")"
	q_self="$(shell_quote "$self")"
	run_dir="$(mktemp -d "${TMPDIR:-/tmp}/tmux-colab.XXXXXX")"
	sock_file="${run_dir}/fzf.sock"
	q_sock="$(shell_quote "$sock_file")"

	local bg_pid=""
	cleanup_popup() {
		[ -n "$bg_pid" ] && kill "$bg_pid" 2>/dev/null || true
		rm -rf "$run_dir" 2>/dev/null || true
	}
	trap cleanup_popup EXIT INT TERM

	(
		sleep 0.1
		TMUX_COLAB_SELF="$self" "$self" --refresh 0 "$sock_file" >/dev/null 2>&1 || true
	) &
	bg_pid=$!

	local selected
	selected="$(
		python_core list | SHELL=/bin/bash fzf \
			--ansi \
			--height=100% \
			--border=none \
			--margin=0 \
			--padding=0,1 \
			--layout=reverse \
			--no-scrollbar \
			--no-separator \
			--info=inline-right \
			--pointer='▌' \
			--listen-unsafe="$sock_file" \
			--delimiter=$'\t' \
			--with-nth=2 \
			--prompt='Colab > ' \
			--header='l:ssh · g:gpu · /:find · ^r:sync · ?:keys' \
			--bind='start:hide-input' \
			--bind='j:down,k:up,l:accept,q:abort' \
			--bind="g:execute-silent(${q_self} --bg-action probe {1} ${q_sock})" \
			--bind="o:execute-silent(${q_self} --bg-action url {1} ${q_sock})" \
			--bind="R:execute-silent(${q_self} --bg-action restart {1} ${q_sock})" \
			--bind="x:execute-silent(${q_self} --bg-action stop {1} ${q_sock})" \
			--bind="X:execute-silent(${q_self} --bg-action stop-all {1} ${q_sock})" \
			--bind="L:execute(${q_self} --pager {1})" \
			--bind="ctrl-r:execute-silent(${q_self} --bg-action refresh {1} ${q_sock})" \
			--bind='ctrl-d:preview-half-page-down,pgdn:preview-half-page-down' \
			--bind='ctrl-u:preview-half-page-up,pgup:preview-half-page-up' \
			--bind='/:show-input+unbind(j,k,l,q,g,o,R,x,X,L,/,?)' \
			--bind='esc:transform:if [ "$FZF_INPUT_STATE" = hidden ]; then echo abort; else echo "hide-input+rebind(j,k,l,q,g,o,R,x,X,L,/,?)"; fi' \
			--bind="?:execute(${q_self} --keymaps)" \
			--bind="f1:execute(${q_self} --keymaps)" \
			--preview="${q_self} --preview {1}" \
			--preview-window='right,58%,border-left,wrap' || true
	)"

	[ -n "$selected" ] || exit 0
	local chosen_key="${selected%%$'\t'*}"
	case "$chosen_key" in
		session\|*) python_core action ssh "$chosen_key" ;;
		history\|*) open_log_pager "$chosen_key" ;;
		overview\|*) do_refresh 1 "" 1 ;;
	esac
}

case "${1:-}" in
	--sync) do_refresh 1 "" 1 ;;
	--watch) watch_loop ;;
	--refresh) do_refresh "${2:-0}" "${3:-}" 1 ;;
	--list) python_core list ;;
	--preview) python_core preview "${2:-}" ;;
	--probe) python_core probe "${2:-}" ;;
	--action) python_core action "${2:-}" "${3:-}" ;;
	--bg-action) spawn_bg_action "${2:-}" "${3:-}" "${4:-}" ;;
	--run-bg-action) run_bg_action "${2:-}" "${3:-}" "${4:-}" ;;
	--pager) open_log_pager "${2:-}" ;;
	--keymaps) run_keymaps_finder ;;
	--list-keymaps) list_keymaps ;;
	*) run_popup ;;
esac
