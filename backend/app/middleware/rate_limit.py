import asyncio
import logging
import time
import inspect
from typing import Dict, Optional

from jose import JWTError, jwt
from redis.exceptions import RedisError
from starlette.responses import JSONResponse
from starlette.types import ASGIApp, Receive, Scope, Send

from ..config import settings

logger = logging.getLogger(__name__)

_INCREMENT_WITH_EXPIRY = """
local count = redis.call('INCR', KEYS[1])
if count == 1 then
    redis.call('EXPIRE', KEYS[1], ARGV[1])
end
return count
"""


class InMemoryBucket:
    def __init__(self, max_requests: int, window: int):
        self.max = max_requests
        self.window = window
        self.hits: Dict[str, list[float]] = {}
        self.lock = asyncio.Lock()

    async def hit(self, key: str, limit: Optional[int] = None) -> tuple[bool, int]:
        limit = self.max if limit is None else limit
        now = time.time()
        async with self.lock:
            timestamps = [timestamp for timestamp in self.hits.get(key, []) if timestamp > now - self.window]
            timestamps.append(now)
            self.hits[key] = timestamps
            remaining = max(0, limit - len(timestamps))
            return len(timestamps) <= limit, remaining


class RedisBucket:
    def __init__(self, redis_client, max_requests: int, window: int):
        self.redis = redis_client
        self.max = max_requests
        self.window = window

    async def hit(self, key: str, limit: Optional[int] = None) -> tuple[bool, int]:
        limit = self.max if limit is None else limit
        count = await self.redis.eval(_INCREMENT_WITH_EXPIRY, 1, key, self.window)
        allowed = count <= limit
        return allowed, max(0, limit - count)


class RateLimitMiddleware:
    def __init__(self, app: ASGIApp):
        self.app = app
        self.requests = settings.RATE_LIMIT_REQUESTS
        self.window = settings.RATE_LIMIT_WINDOW_SECONDS
        self.account_requests = settings.RATE_LIMIT_ACCOUNT_REQUESTS
        self.client_ip_header = settings.CLIENT_IP_HEADER.strip().lower().encode("latin-1")
        self.redis_url = settings.REDIS_URL
        self.connect_timeout = settings.REDIS_CONNECT_TIMEOUT_SECONDS
        self.retry_interval = settings.REDIS_RETRY_INTERVAL_SECONDS
        self.bucket: InMemoryBucket | RedisBucket = InMemoryBucket(self.requests, self.window)
        self.redis_client = None
        self._redis_retry_after = 0.0
        self._redis_lock = asyncio.Lock()
        self._key_prefix = f"{settings.RATE_LIMIT_KEY_PREFIX}:"

    async def _close_redis(self) -> None:
        client, self.redis_client = self.redis_client, None
        if client is None:
            return
        close = getattr(client, "aclose", None) or getattr(client, "close", None)
        if close:
            result = close()
            if inspect.isawaitable(result):
                await result

    async def _get_bucket(self) -> InMemoryBucket | RedisBucket:
        if isinstance(self.bucket, RedisBucket) or not self.redis_url:
            return self.bucket

        if time.monotonic() < self._redis_retry_after:
            return self.bucket

        async with self._redis_lock:
            if isinstance(self.bucket, RedisBucket):
                return self.bucket
            if time.monotonic() < self._redis_retry_after:
                return self.bucket
            client = None
            connected = False
            try:
                import redis.asyncio as aioredis

                client = aioredis.from_url(
                    self.redis_url,
                    socket_connect_timeout=self.connect_timeout,
                    socket_timeout=self.connect_timeout,
                )
                self.redis_client = client
                await client.ping()
                connected = True
            except ImportError:
                logger.warning("Redis package is unavailable; using in-memory rate limiting")
            except (RedisError, OSError, TimeoutError):
                logger.warning("Redis is unavailable; using in-memory rate limiting")
                if client is not None:
                    try:
                        await self._close_redis()
                    except RedisError:
                        logger.warning("Failed to close unavailable Redis connection")
            if connected and client is not None:
                self.bucket = RedisBucket(client, self.requests, self.window)
                logger.info("Redis-backed rate limiting is active")
                return self.bucket
            self.redis_client = None
            self._redis_retry_after = time.monotonic() + self.retry_interval
            return self.bucket

    async def _hit(self, key: str, limit: int) -> tuple[bool, int]:
        bucket = await self._get_bucket()
        if isinstance(bucket, RedisBucket):
            try:
                return await bucket.hit(key, limit)
            except RedisError:
                logger.warning("Redis rate limiting failed; falling back to in-memory rate limiting", exc_info=True)
                await self._close_redis()
                self.bucket = InMemoryBucket(self.requests, self.window)
                self._redis_retry_after = time.monotonic() + self.retry_interval
                return await self.bucket.hit(key, limit)
        return await bucket.hit(key, limit)

    @staticmethod
    def _header(scope: Scope, name: bytes) -> Optional[str]:
        for key, value in scope.get("headers") or ():
            if key.lower() == name:
                return value.decode("latin-1")
        return None

    def _account(self, scope: Scope) -> Optional[str]:
        """The username in a valid access token, or None.

        The signature and expiry are checked, so a forged or expired token
        can't buy a fresh bucket; it is counted against the client IP.
        """
        authorization = self._header(scope, b"authorization") or ""
        scheme, _, token = authorization.partition(" ")
        if scheme.lower() != "bearer" or not token:
            return None
        try:
            payload = jwt.decode(token.strip(), settings.SECRET_KEY, algorithms=[settings.ALGORITHM])
        except JWTError:
            return None
        subject = payload.get("sub")
        return subject if isinstance(subject, str) and subject else None

    def _client_ip(self, scope: Scope) -> str:
        """The client IP, taken only from values a client cannot forge.

        Uvicorn runs with --forwarded-allow-ips=* (for X-Forwarded-Proto), so
        scope["client"] holds the leftmost X-Forwarded-For entry, which the
        client writes itself. Use the configured proxy header (Cloudflare's
        CF-Connecting-IP on Render), else the entry the nearest proxy appended
        to X-Forwarded-For, else the socket peer.
        """
        if self.client_ip_header:
            value = (self._header(scope, self.client_ip_header) or "").strip()
            if value:
                return value
        forwarded = self._header(scope, b"x-forwarded-for")
        if forwarded:
            hops = [hop.strip() for hop in forwarded.split(",") if hop.strip()]
            if hops:
                return hops[-1]
        client = scope.get("client")
        return client[0] if client else "unknown"

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] == "lifespan":
            async def close_on_shutdown(message):
                await send(message)
                if message["type"] == "lifespan.shutdown.complete":
                    await self._close_redis()

            await self.app(scope, receive, close_on_shutdown)
            return

        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return

        account = self._account(scope)
        if account is not None:
            key, limit = f"{self._key_prefix}acct:{account}", self.account_requests
        else:
            key, limit = f"{self._key_prefix}ip:{self._client_ip(scope)}", self.requests
        allowed, _ = await self._hit(key, limit)
        if not allowed:
            response = JSONResponse(
                {"detail": "Rate limit exceeded"},
                status_code=429,
                headers={"Retry-After": str(self.window)},
            )
            await response(scope, receive, send)
            return

        await self.app(scope, receive, send)
