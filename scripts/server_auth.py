"""
Who is calling the server.

The app sends its Firebase ID token as "Authorization: Bearer <token>". Checking
it is switched on with FITIFY_REQUIRE_AUTH=1 (the hosted server). It stays off
by default so a laptop setup needs no internet to work: the ESP32, curl and
scripts/emg_live_view.py keep working as they are.

Verifying a token only needs Google's public certificates and the project id:
no service-account file, no cloud credentials. Set FITIFY_DEVICE_KEY to also
require a matching X-Device-Key header on /emg/ingest.
"""
import functools
import hashlib
import hmac
import os
import threading
import time

from flask import g, jsonify, request

PROJECT_ID = os.environ.get("FITIFY_FIREBASE_PROJECT", "fitify-975c2")

_verified = {}   # sha256(token) -> (uid, expiry)
_lock = threading.Lock()


def auth_required():
    return os.environ.get("FITIFY_REQUIRE_AUTH") == "1"


def _uid_for(token):
    """Verified uid for a token, or None. Results are cached until the token
    expires, because the app polls and certificates are fetched per check."""
    key = hashlib.sha256(token.encode()).hexdigest()
    now = time.time()
    with _lock:
        hit = _verified.get(key)
        if hit and hit[1] > now:
            return hit[0]

    # Imported here so the standalone EMG receiver only needs flask + numpy.
    from google.auth.transport import requests as google_requests
    from google.oauth2 import id_token
    try:
        claims = id_token.verify_firebase_token(
            token, google_requests.Request(), audience=PROJECT_ID)
    except Exception as e:
        print(f"[auth] rejected token: {e}", flush=True)
        return None
    uid = (claims or {}).get("user_id") or (claims or {}).get("sub")
    if not uid:
        return None
    with _lock:
        if len(_verified) > 500:
            _verified.clear()
        _verified[key] = (uid, float(claims.get("exp", now)))
    return uid


def require_user(view):
    """Rejects the request unless it carries a valid token (when auth is on).
    The view can read the caller from g.uid (None when auth is off)."""
    @functools.wraps(view)
    def wrapped(*args, **kwargs):
        g.uid = None
        if auth_required():
            header = request.headers.get("Authorization", "")
            token = header[7:].strip() if header.startswith("Bearer ") else ""
            g.uid = _uid_for(token) if token else None
            if g.uid is None:
                return jsonify(error="sign-in required"), 401
        return view(*args, **kwargs)
    return wrapped


def device_allowed():
    """True when /emg/ingest may accept this packet."""
    expected = os.environ.get("FITIFY_DEVICE_KEY", "")
    return not expected or hmac.compare_digest(
        request.headers.get("X-Device-Key", ""), expected)


def allow_browser(resp):
    """The Flutter web build is served from another origin, and sending the
    Authorization header makes the browser ask first."""
    resp.headers["Access-Control-Allow-Origin"] = "*"
    resp.headers["Access-Control-Allow-Headers"] = "Authorization, Content-Type"
    resp.headers["Access-Control-Allow-Methods"] = "GET, POST, DELETE, OPTIONS"
    return resp
