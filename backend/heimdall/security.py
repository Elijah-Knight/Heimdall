"""Authentication and two constant-memory rate buckets, independent of proxy IPs."""
import hashlib
import math
import re
import secrets
import threading
import time

from starlette.responses import JSONResponse


def validate_token(token):
    # The CSPRNG generation command supplies entropy; no validator can prove a
    # string's provenance. Require its canonical 32-byte format and reject common
    # weak patterns, without ever including the supplied value in an exception.
    if (not isinstance(token, str) or not re.fullmatch(r"[0-9a-f]{64}", token)
            or len(set(token)) < 8
            or any(token == token[:n] * (64 // n) for n in (1, 2, 4, 8, 16, 32))):
        raise ValueError("HEIMDALL_API_TOKEN is missing or invalid. Generate it with secrets.token_hex(32).")


class TokenBucket:
    def __init__(self, per_minute, burst, clock=time.monotonic):
        self.rate = per_minute / 60
        self.capacity = burst
        self.tokens = float(burst)
        self.clock = clock
        self.updated = clock()
        self.lock = threading.Lock()

    def retry_after(self):
        with self.lock:
            now = self.clock()
            self.tokens = min(self.capacity, self.tokens + max(0, now - self.updated) * self.rate)
            self.updated = now
            if self.tokens >= 1:
                self.tokens -= 1
                return 0
            return max(1, math.ceil((1 - self.tokens) / self.rate))


class SecurityMiddleware:
    def __init__(self, app, token, per_minute, burst):
        self.app = app
        self.digest = hashlib.sha256(token.encode("ascii")).digest()
        self.authorized = TokenBucket(per_minute, burst)
        self.failed = TokenBucket(30, 10)

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            # There are no WebSocket APIs; refuse upgrades instead of providing
            # an unauthenticated alternative transport.
            if scope["type"] == "websocket":
                await send({"type": "websocket.close", "code": 1008})
                return
            return await self.app(scope, receive, send)
        authorization = [v for k, v in scope["headers"] if k.lower() == b"authorization"]
        header = authorization[0] if len(authorization) == 1 else b""
        parts = header.split(b" ")
        candidate = parts[1] if len(parts) == 2 and parts[0].lower() == b"bearer" and len(parts[1]) <= 256 else b""
        valid = secrets.compare_digest(hashlib.sha256(candidate).digest(), self.digest)
        retry = (self.authorized if valid else self.failed).retry_after()

        async def protected_send(message):
            if message["type"] == "http.response.start":
                headers = list(message.get("headers", []))
                headers.extend([(b"cache-control", b"no-store"), (b"x-content-type-options", b"nosniff")])
                message = {**message, "headers": headers}
            await send(message)

        if retry:
            response = JSONResponse({"error": {"code": 429, "message": "Too many requests. Try again shortly."}},
                                    status_code=429, headers={"Retry-After": str(retry)})
        elif not valid:
            response = JSONResponse({"error": {"code": 401, "message": "Missing or invalid credentials."}},
                                    status_code=401, headers={"WWW-Authenticate": "Bearer"})
        else:
            return await self.app(scope, receive, protected_send)
        await response(scope, receive, protected_send)


ACTIVITY_FIELDS = frozenset({"name", "count", "identity_confidence", "candidate_session_ids", "status", "reason", "instance_count"})


def public_activity_details(details):
    """An allowlist prevents newly parsed transport fields leaking remotely."""
    return {key: value for key, value in details.items() if key in ACTIVITY_FIELDS}
