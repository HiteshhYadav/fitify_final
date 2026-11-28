"""
AI coach proxy. The Groq key stays on the server, so it never ships inside the
app (anyone can unpack an APK). The app sends the question plus a short brief
about the user; this adds the system prompt and calls Groq.

    POST /coach/chat  {"message", "history": [{"role", "text"}], "context"}
                      -> {"reply": "..."}, or 503 when Groq can't answer (the
                      app then falls back to its offline replies), or 429 after
                      20 messages in 10 minutes from one user

The key comes from GROQ_API_KEY, or GROQ_API_KEY= in assets/.env for a laptop.
"""
import json
import os
import threading
import time
import urllib.error
import urllib.request
from collections import deque

from flask import Blueprint, g, jsonify, request

from server_auth import allow_browser, require_user

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ENV_FILE = os.path.join(ROOT, "assets", ".env")
ENDPOINT = "https://api.groq.com/openai/v1/chat/completions"
# gpt-oss is a reasoning model: low effort keeps the thinking to a few tokens.
MODEL = os.environ.get("FITIFY_GROQ_MODEL", "openai/gpt-oss-120b")
MAX_MESSAGE_CHARS = 2000
MAX_CONTEXT_CHARS = 2000
MAX_HISTORY = 10
RATE_LIMIT = 20               # messages per user ...
RATE_WINDOW_S = 600           # ... per 10 minutes, so one account can't drain the Groq quota

SYSTEM_PROMPT = (
    'You are the in-app fitness coach for "Fitify". Talk like a real, warm '
    "human trainer: concise, encouraging, and plain-spoken. Keep most replies "
    "to 2 to 4 short sentences. When you give multiple tips, steps, or options, "
    'format them as short bullet points that each start with "- " instead of '
    "one long run-on paragraph. Never use the long dash character (Unicode "
    "U+2014); use a comma, a period, or a new sentence instead. No markdown "
    "headings and no emoji spam. Never sound like a generic AI assistant. Give "
    "specific, actionable advice and reference the user's plan and goals when "
    "relevant. For form checks, point them to the Analyze tab."
)

coach_bp = Blueprint("coach", __name__)
coach_bp.after_request(allow_browser)

_recent = {}   # caller -> deque of request times inside the window
_rate_lock = threading.Lock()


def _retry_after(caller):
    """Seconds until this caller may send again, or 0 (and the request is
    counted). The caller is the uid; with login off, the phone's address."""
    now = time.time()
    with _rate_lock:
        if len(_recent) > 1000:   # forget callers who have gone quiet
            for k in [k for k, q in _recent.items() if not q or q[-1] < now - RATE_WINDOW_S]:
                del _recent[k]
        q = _recent.setdefault(caller, deque())
        while q and q[0] < now - RATE_WINDOW_S:
            q.popleft()
        if len(q) >= RATE_LIMIT:
            return max(1, int(q[0] + RATE_WINDOW_S - now) + 1)
        q.append(now)
        return 0


def _groq_key():
    key = os.environ.get("GROQ_API_KEY", "").strip()
    if key:
        return key
    try:
        with open(ENV_FILE, encoding="utf-8") as f:
            for line in f:
                if line.startswith("GROQ_API_KEY="):
                    return line.split("=", 1)[1].strip()
    except OSError:
        pass
    return ""


@coach_bp.post("/coach/chat")
@require_user
def chat():
    j = request.get_json(silent=True) or {}
    message = str(j.get("message") or "").strip()[:MAX_MESSAGE_CHARS]
    if not message:
        return jsonify(error="empty message"), 400
    wait = _retry_after(g.uid or request.remote_addr or "local")
    if wait:
        resp = jsonify(error="You're sending messages fast. Take a short breather "
                             "and try again in a few minutes.",
                       error_code="rate_limited", retry_after_s=wait)
        resp.headers["Retry-After"] = str(wait)
        return resp, 429
    key = _groq_key()
    if not key:
        return jsonify(error="coach not configured"), 503

    system = SYSTEM_PROMPT
    context = str(j.get("context") or "").strip()[:MAX_CONTEXT_CHARS]
    if context:
        system = f"{system}\n\n{context}"
    messages = [{"role": "system", "content": system}]
    history = j.get("history")
    for m in (history if isinstance(history, list) else [])[-MAX_HISTORY:]:
        if isinstance(m, dict) and m.get("text"):
            role = "user" if m.get("role") == "user" else "assistant"
            messages.append({"role": role, "content": str(m["text"])[:MAX_MESSAGE_CHARS]})
    messages.append({"role": "user", "content": message})

    body = json.dumps({"model": MODEL, "messages": messages, "temperature": 0.7,
                       "max_tokens": 420, "reasoning_effort": "low"}).encode()
    req = urllib.request.Request(ENDPOINT, data=body, headers={
        "Authorization": f"Bearer {key}", "Content-Type": "application/json",
        "User-Agent": "fitify-server"})
    try:
        with urllib.request.urlopen(req, timeout=20) as r:
            reply = json.load(r)["choices"][0]["message"].get("content") or ""
    except (urllib.error.URLError, OSError, ValueError, KeyError, IndexError) as e:
        print(f"[coach] Groq call failed: {e}", flush=True)
        return jsonify(error="coach unavailable"), 503
    reply = reply.strip()
    if not reply:
        return jsonify(error="coach unavailable"), 503
    return jsonify(reply=reply)
