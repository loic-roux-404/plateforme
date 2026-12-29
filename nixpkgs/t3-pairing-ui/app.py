#!/usr/bin/env python3
"""Tiny T3 pairing-token page, intended to sit behind the ops-only mesh proxy."""

import argparse
import json
import re
import subprocess
import threading
from pathlib import Path
from urllib.parse import urlparse

from flask import Flask, jsonify, request
from waitress import serve

LABEL_RE = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.-]{0,31}")
MAX_BODY = 2048
MINT_TTL = "5m"
MINT_TIMEOUT_SECONDS = 15
LOOPBACK_HOSTS = {"127.0.0.1", "localhost", "::1"}
# The T3 CLI mints against shared local state; serialize concurrent mints.
MINT_LOCK = threading.Lock()
STATIC_DIR = Path(__file__).resolve().parent / "static"


def local_base_url(value: str) -> str:
    """Validate the optional loopback base URL: http is allowed ONLY on loopback.

    The mesh base URL stays https; a plain-http link for any other host would
    hand a full-access token to the network in clear text.
    """
    parsed = urlparse(value)
    if parsed.scheme != "http" or parsed.hostname not in LOOPBACK_HOSTS:
        raise ValueError("--local-base-url must be http on a loopback host")
    return value.rstrip("/")


def create_app(t3_binary: str, base_url: str, local_url: str | None = None) -> Flask:
    """App factory: routes only, no socket — tests drive it via test_client().

    local_url: optional loopback origin of the SAME server. The web UI asks for
    a pairing token on every origin (only the CLI self-issues a session), and
    the mesh origin answers 421 Loop Detected from its own machine, so a local
    browser needs the same token printed against loopback.
    """
    # static_url_path="": style.css / app.js are served from the page root so
    # relative URLs keep working under the proxy's /pairing/ prefix.
    app = Flask(__name__, static_folder=str(STATIC_DIR), static_url_path="")
    app.config["MAX_CONTENT_LENGTH"] = MAX_BODY

    @app.get("/")
    def index():
        return app.send_static_file("index.html")

    @app.get("/healthz")
    def healthz():
        return "ok\n", 200, {"Content-Type": "text/plain; charset=utf-8"}

    @app.post("/mint")
    def mint():
        # Custom header: a cross-origin page cannot send it without a CORS
        # preflight this app never answers — blocks drive-by form posts.
        if request.headers.get("X-Requested-With") != "t3-pairing":
            return jsonify(error="pairing requires the page form"), 403
        if not request.is_json:
            return jsonify(error="JSON body required"), 415
        body = request.get_json(silent=True)
        label = body.get("label", "phone") if isinstance(body, dict) else None
        if not isinstance(label, str) or LABEL_RE.fullmatch(label) is None:
            return jsonify(error="use a safe device label of 1-32 characters"), 400
        # argv list, never shell=True: the label reaches T3 as one argument
        # and cannot expand into flags, pipes or commands.
        command = [
            t3_binary,
            "auth",
            "pairing",
            "create",
            "--ttl",
            MINT_TTL,
            "--label",
            label,
            "--base-url",
            base_url,
            "--json",
        ]
        try:
            with MINT_LOCK:
                result = subprocess.run(
                    command,
                    capture_output=True,
                    text=True,
                    timeout=MINT_TIMEOUT_SECONDS,
                    check=False,
                )
            payload = json.loads(result.stdout) if result.returncode == 0 else None
            if (
                not isinstance(payload, dict)
                or not payload.get("credential")
                or not isinstance(payload.get("pairUrl"), str)
                or not payload["pairUrl"].startswith("https://")
            ):
                raise ValueError("incomplete pairing response")
        except (subprocess.TimeoutExpired, OSError, ValueError):
            return jsonify(error="T3 could not mint a pairing code"), 502
        if local_url:
            # Same credential, second origin: T3 builds pairUrl as
            # <base>/pair#token=<credential>, so no second mint (one grant).
            payload["localPairUrl"] = f"{local_url}/pair#token={payload['credential']}"
        return jsonify(payload)

    @app.errorhandler(404)
    def not_found(_error):
        return jsonify(error="not found"), 404

    @app.errorhandler(405)
    def wrong_method(_error):
        return jsonify(error="method not allowed"), 405

    @app.errorhandler(413)
    def too_large(_error):
        return jsonify(error="request body too large"), 413

    @app.after_request
    def security_headers(response):
        response.headers["Cache-Control"] = "no-store"
        response.headers["X-Content-Type-Options"] = "nosniff"
        response.headers["Referrer-Policy"] = "no-referrer"
        # Assets are separate local files: no inline scripts/styles to allow.
        response.headers["Content-Security-Policy"] = (
            "default-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'"
        )
        return response

    return app


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", required=True)
    parser.add_argument("--port", type=int, default=3774)
    parser.add_argument("--t3", required=True)
    parser.add_argument("--base-url", required=True)
    parser.add_argument(
        "--local-base-url",
        help="loopback origin of the same server, e.g. http://127.0.0.1:3773",
    )
    args = parser.parse_args()
    if urlparse(args.base_url).scheme != "https":
        parser.error("--base-url must use https")
    local_url = None
    if args.local_base_url:
        try:
            local_url = local_base_url(args.local_base_url)
        except ValueError as error:
            parser.error(str(error))
    app = create_app(args.t3, args.base_url, local_url)
    print(f"t3-pairing-ui listening on {args.host}:{args.port}", flush=True)
    # waitress logs warnings only — no request URLs, bodies or credentials.
    try:
        serve(app, host=args.host, port=args.port, ident="t3-pairing")
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
