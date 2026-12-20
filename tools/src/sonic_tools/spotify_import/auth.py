"""Signing in to Spotify: Authorization Code with PKCE and a loopback redirect.

PKCE needs no client secret, so the only setting is the app's client id. The
owner registers ``http://127.0.0.1:<port>/callback`` as a redirect URI in the
Spotify developer dashboard; Spotify accepts plain HTTP only for loopback IP
literals, and not for ``localhost``.
"""

from __future__ import annotations

import base64
import hashlib
import http.server
import logging
import secrets
import threading
import webbrowser
from collections.abc import Callable
from dataclasses import dataclass
from urllib.parse import parse_qs, urlencode, urlsplit

import httpx

log = logging.getLogger(__name__)

AUTHORIZE_URL = "https://accounts.spotify.com/authorize"
TOKEN_URL = "https://accounts.spotify.com/api/token"  # noqa: S105 - an endpoint, not a secret

#: Followed shows and saved episodes are both in the user's library.
#: Saved episodes also ask for playback position (Spotify's reference lists both).
SCOPES = ("user-library-read", "user-read-playback-position")


class AuthError(RuntimeError):
    """Sign-in failed or was refused."""


@dataclass(frozen=True)
class PkcePair:
    verifier: str
    challenge: str


def make_pkce_pair() -> PkcePair:
    """A random code verifier and its S256 challenge (RFC 7636)."""
    verifier = secrets.token_urlsafe(64)[:128]  # 43-128 characters allowed
    digest = hashlib.sha256(verifier.encode("ascii")).digest()
    challenge = base64.urlsafe_b64encode(digest).rstrip(b"=").decode("ascii")
    return PkcePair(verifier, challenge)


def authorize_url(client_id: str, redirect_uri: str, challenge: str, state: str) -> str:
    query = {
        "client_id": client_id,
        "response_type": "code",
        "redirect_uri": redirect_uri,
        "code_challenge_method": "S256",
        "code_challenge": challenge,
        "scope": " ".join(SCOPES),
        "state": state,
    }
    return f"{AUTHORIZE_URL}?{urlencode(query)}"


def parse_callback(path: str, expected_state: str) -> str:
    """Return the authorisation code from the redirect's path and query.

    Raises ``AuthError`` if Spotify reported an error or the state does not
    match (which would mean the redirect did not come from this sign-in).
    """
    query = parse_qs(urlsplit(path).query)
    if "error" in query:
        raise AuthError(f"Spotify refused the sign-in: {query['error'][0]}")
    if query.get("state", [""])[0] != expected_state:
        raise AuthError("the sign-in reply did not match this request (state mismatch)")
    code = query.get("code", [""])[0]
    if not code:
        raise AuthError("the sign-in reply carried no authorisation code")
    return code


def exchange_code(
    client: httpx.Client, client_id: str, code: str, redirect_uri: str, verifier: str
) -> str:
    """Trade the authorisation code for an access token."""
    response = client.post(
        TOKEN_URL,
        data={
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": redirect_uri,
            "client_id": client_id,
            "code_verifier": verifier,
        },
    )
    if response.status_code != httpx.codes.OK:
        raise AuthError(f"token exchange failed ({response.status_code}): {response.text[:200]}")
    token = response.json().get("access_token")
    if not token:
        raise AuthError("token exchange returned no access token")
    return token


class _CallbackServer(http.server.HTTPServer):
    """A one-shot server that captures the redirect's path."""

    captured_path: str | None = None
    received: threading.Event

    def __init__(self, port: int) -> None:
        super().__init__(("127.0.0.1", port), _CallbackHandler)
        self.received = threading.Event()


class _CallbackHandler(http.server.BaseHTTPRequestHandler):
    server: _CallbackServer

    def do_GET(self) -> None:
        if urlsplit(self.path).path != "/callback":
            self.send_error(404)
            return
        self.server.captured_path = self.path
        self.send_response(200)
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.end_headers()
        self.wfile.write(b"Sonic: sign-in received. You can close this tab.\n")
        self.server.received.set()

    def log_message(self, format: str, *args: object) -> None:
        log.debug("callback server: " + format, *args)


def wait_for_redirect(port: int, timeout: float, on_ready: Callable[[], None] | None = None) -> str:
    """Serve on 127.0.0.1:<port> until the redirect arrives; return its path."""
    server = _CallbackServer(port)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        if on_ready is not None:
            on_ready()
        if not server.received.wait(timeout):
            raise AuthError(f"no sign-in reply within {timeout:.0f} seconds")
        if server.captured_path is None:  # the event is only set after the path
            raise AuthError("sign-in reply was lost")
        return server.captured_path
    finally:
        server.shutdown()
        server.server_close()


def _print_link(url: str) -> None:
    print(f"Sign in to Spotify in your browser. If it does not open, visit:\n{url}\n")


def sign_in(
    client: httpx.Client,
    client_id: str,
    *,
    port: int,
    open_browser: bool = True,
    timeout: float = 300.0,
    show_link: Callable[[str], None] = _print_link,
) -> str:
    """Run the whole browser sign-in and return an access token.

    [show_link] receives the sign-in address once the reply can be received:
    printed by default, shown on screen by the TUI (which must not print).
    """
    redirect_uri = f"http://127.0.0.1:{port}/callback"
    pkce = make_pkce_pair()
    state = secrets.token_urlsafe(16)
    url = authorize_url(client_id, redirect_uri, pkce.challenge, state)

    def announce() -> None:
        show_link(url)
        if open_browser:
            webbrowser.open(url)

    path = wait_for_redirect(port, timeout, announce)
    code = parse_callback(path, state)
    log.info("received an authorisation code; exchanging it for a token")
    return exchange_code(client, client_id, code, redirect_uri, pkce.verifier)
