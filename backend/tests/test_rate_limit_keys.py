"""Which bucket a request counts against: its account, or a client IP it can't forge."""
from datetime import timedelta

from fastapi import FastAPI
from fastapi.testclient import TestClient


def _client(monkeypatch, ip_limit=2, account_limit=4, client_ip_header=""):
    from backend.app.config import settings
    from backend.app.middleware.rate_limit import RateLimitMiddleware

    monkeypatch.setattr(settings, "RATE_LIMIT_REQUESTS", ip_limit)
    monkeypatch.setattr(settings, "RATE_LIMIT_ACCOUNT_REQUESTS", account_limit)
    monkeypatch.setattr(settings, "RATE_LIMIT_WINDOW_SECONDS", 60)
    monkeypatch.setattr(settings, "CLIENT_IP_HEADER", client_ip_header)
    monkeypatch.setattr(settings, "REDIS_URL", "")

    app = FastAPI()
    app.add_middleware(RateLimitMiddleware)

    @app.get("/ping")
    def ping():
        return {"ok": True}

    return TestClient(app)


def _token(username, minutes=15):
    from backend.app.services.auth_service import AuthService

    return AuthService(db=None).create_access_token(
        {"sub": username}, expires_delta=timedelta(minutes=minutes)
    )


def _statuses(client, n, headers=None):
    return [client.get("/ping", headers=headers or {}).status_code for _ in range(n)]


def test_logged_in_requests_use_the_higher_per_account_limit(monkeypatch):
    client = _client(monkeypatch, ip_limit=2, account_limit=4)
    auth = {"Authorization": f"Bearer {_token('alice')}"}

    assert _statuses(client, 5, auth) == [200, 200, 200, 200, 429]


def test_accounts_on_one_ip_do_not_share_a_limit(monkeypatch):
    # A gym or college Wi-Fi: many athletes behind one IP.
    client = _client(monkeypatch, ip_limit=2, account_limit=3)
    alice = {"Authorization": f"Bearer {_token('alice')}"}
    bob = {"Authorization": f"Bearer {_token('bob')}"}

    assert _statuses(client, 3, alice) == [200, 200, 200]
    assert _statuses(client, 3, bob) == [200, 200, 200]
    # Logged-out traffic from that IP has its own allowance too.
    assert _statuses(client, 2) == [200, 200]


def test_forged_or_expired_tokens_count_against_the_ip(monkeypatch):
    from jose import jwt

    client = _client(monkeypatch, ip_limit=2, account_limit=100)
    forged = jwt.encode({"sub": "mallory"}, "not-the-server-secret", algorithm="HS256")

    assert client.get("/ping", headers={"Authorization": f"Bearer {forged}"}).status_code == 200
    expired = {"Authorization": f"Bearer {_token('alice', minutes=-1)}"}
    assert client.get("/ping", headers=expired).status_code == 200
    assert client.get("/ping", headers={"Authorization": "Bearer junk"}).status_code == 429


def test_forged_x_forwarded_for_does_not_reset_the_limit(monkeypatch):
    # A proxy appends the real client IP to whatever the client sent, so only
    # the last entry is trusted.
    client = _client(monkeypatch, ip_limit=2)
    statuses = [
        client.get("/ping", headers={"X-Forwarded-For": f"10.9.9.{i}, 203.0.113.7"}).status_code
        for i in range(3)
    ]
    assert statuses == [200, 200, 429]
    # A different real client (last hop) still gets through.
    other = client.get("/ping", headers={"X-Forwarded-For": "10.9.9.1, 203.0.113.8"})
    assert other.status_code == 200


def test_configured_proxy_header_is_the_client_ip(monkeypatch):
    # On Render, Cloudflare sets CF-Connecting-IP and overwrites any value the
    # client sends; X-Forwarded-For is then ignored entirely.
    client = _client(monkeypatch, ip_limit=2, client_ip_header="CF-Connecting-IP")

    def get(cf_ip, xff):
        return client.get(
            "/ping", headers={"CF-Connecting-IP": cf_ip, "X-Forwarded-For": xff}
        ).status_code

    assert [get("198.51.100.1", f"10.0.0.{i}") for i in range(3)] == [200, 200, 429]
    assert get("198.51.100.2", "10.0.0.1") == 200


def test_client_ip_header_defaults_on_for_render_only(monkeypatch):
    from backend.app.config import Settings

    monkeypatch.delenv("CLIENT_IP_HEADER", raising=False)
    monkeypatch.delenv("RENDER", raising=False)
    assert Settings(_env_file=None).CLIENT_IP_HEADER == ""
    monkeypatch.setenv("RENDER", "true")
    assert Settings(_env_file=None).CLIENT_IP_HEADER == "cf-connecting-ip"
