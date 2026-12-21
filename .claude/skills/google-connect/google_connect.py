#!/usr/bin/env python3
"""google_connect.py: connect a company's Google Cloud to its lead agent with one consent click.

Standard library only, plus the `openssl` program (to sign the service account's token request)
and the 1Password CLI `op` (to store keys). No gcloud. Never prints a token, a key or a secret.

One click, by the company's Google super admin:
  google_connect.py set-client < client.json    store the OAuth client (Desktop type, JSON on stdin)
  google_connect.py consent-url [--cloud-only]  print the one link the person opens and approves
  google_connect.py listen                      wait on this machine for the browser to come back
  google_connect.py finish '<address>'          or: the address the browser ended on, pasted back

Then the agent alone, with that grant:
  google_connect.py setup --project <id|number> [--create] [--billing-account <id>] [--budget 20]
                          [--api <service>]... [--key "<1Password title>=<service>"]... [--keep-grant]
                          [--vertex-key "<1Password title>"]... [--no-vertex]
  Setup turns on Gemini on Vertex AI by default: aiplatform.googleapis.com, the image-studio service
  account (Vertex AI User only) and its JSON key in 1Password. Vertex bills through Cloud Billing, so
  it needs no AI Studio prepay. An AI Studio key (--key "...=generativelanguage.googleapis.com") is optional.
  google_connect.py revoke                      end the person's grant

From then on, with the service account's key from 1Password (google-keys.sh calls these):
  google_connect.py check | enable <service> | list
  google_connect.py create "<1Password title>" <service> [<display name>]
  google_connect.py rotate "<1Password title>"
  google_connect.py selftest                    offline tests

Settings: KEY=value lines in $GOOGLE_ADMIN_CONF (default ~/.coworker/google-admin.conf), or the
environment. OP_VAULT and OP_TOKEN_FILE are needed for every 1Password step.
  OP_VAULT            the 1Password vault id the agents use
  OP_TOKEN_FILE       a file holding only the 1Password service-account token
  GOOGLE_SA_ITEM      default "Google Cloud - google-admin service account key"
  GOOGLE_VERTEX_ITEM  default "Google Cloud - image-studio service account key"
  GOOGLE_PROJECT      default: the project_id inside the service account key
  GOOGLE_CLIENT_FILE  default ~/.coworker/secrets/google-connect-client.json
  GOOGLE_GRANT_FILE   default ~/.coworker/secrets/google-connect-grant.json (the refresh token)
How it works and what Google keeps for a person: SKILL.md beside this file.
"""
import argparse
import base64
import hashlib
import json
import os
import re
import secrets as pysecrets
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

AUTH_URL = "https://accounts.google.com/o/oauth2/v2/auth"
TOKEN_URL = "https://oauth2.googleapis.com/token"
REVOKE_URL = "https://oauth2.googleapis.com/revoke"
USERINFO = "https://openidconnect.googleapis.com/v1/userinfo"
CRM = "https://cloudresourcemanager.googleapis.com"
BILLING = "https://cloudbilling.googleapis.com/v1"
BUDGETS = "https://billingbudgets.googleapis.com/v1"
SU = "https://serviceusage.googleapis.com/v1"
IAM = "https://iam.googleapis.com/v1"
ORGPOLICY = "https://orgpolicy.googleapis.com/v2"
APIKEYS = "https://apikeys.googleapis.com/v2"
CLOUD_SCOPE = "https://www.googleapis.com/auth/cloud-platform"
DEFAULT_PORT = 8765
SA_ID = "google-admin"
SA_ROLES = ["roles/serviceusage.apiKeysAdmin", "roles/serviceusage.serviceUsageAdmin"]
# Gemini on Vertex AI (Gemini Enterprise Agent Platform): billed postpaid through Cloud Billing, so it
# needs no AI Studio prepay. Its own service account holds only Vertex AI User.
AIPLATFORM = "aiplatform.googleapis.com"
VERTEX_SA_ID = "image-studio"
VERTEX_ROLES = ["roles/aiplatform.user"]
API_KEY_POLICY = "iam.managed.disableServiceAccountApiKeyCreation"
BINDING_ADMIN = "roles/iam.serviceAccountApiKeyBindingAdmin"
ORG_POLICY_ADMIN = "roles/orgpolicy.policyAdmin"
KEY_POLICIES = ["iam.disableServiceAccountKeyCreation", "iam.managed.disableServiceAccountKeyCreation"]
# The APIs the agent itself calls on the project. Enabled first, before anything else.
ADMIN_APIS = ["serviceusage.googleapis.com", "cloudresourcemanager.googleapis.com", "iam.googleapis.com",
              "apikeys.googleapis.com", "orgpolicy.googleapis.com", "cloudbilling.googleapis.com",
              "billingbudgets.googleapis.com"]
WORKSPACE_SCOPES = [
    "https://www.googleapis.com/auth/admin.directory.user",
    "https://www.googleapis.com/auth/admin.directory.group",
    "https://www.googleapis.com/auth/admin.directory.domain",
    "https://www.googleapis.com/auth/admin.directory.orgunit",
    "https://www.googleapis.com/auth/admin.directory.rolemanagement",
    "https://www.googleapis.com/auth/admin.directory.customer.readonly",
    "https://www.googleapis.com/auth/apps.groups.settings",
]
BASE_SCOPES = ["openid", "https://www.googleapis.com/auth/userinfo.email", CLOUD_SCOPE]


class Fail(Exception):
    def __init__(self, message, code=1):
        super().__init__(message)
        self.code = code


# ---- settings and files --------------------------------------------------------------------------

def settings():
    conf = os.environ.get("GOOGLE_ADMIN_CONF") or os.path.expanduser("~/.coworker/google-admin.conf")
    out = {}
    if os.path.isfile(conf):
        for line in open(conf):
            m = re.match(r"^([A-Z_]+)=(.*)$", line.strip())
            if m:
                out[m.group(1)] = os.path.expanduser(m.group(2).strip())
    for key in ("OP_VAULT", "OP_TOKEN_FILE", "GOOGLE_SA_ITEM", "GOOGLE_VERTEX_ITEM", "GOOGLE_PROJECT",
                "GOOGLE_CLIENT_FILE", "GOOGLE_GRANT_FILE"):
        if os.environ.get(key):
            out[key] = os.environ[key]
    out.setdefault("GOOGLE_SA_ITEM", "Google Cloud - google-admin service account key")
    out.setdefault("GOOGLE_VERTEX_ITEM", "Google Cloud - %s service account key" % VERTEX_SA_ID)
    secrets_dir = os.path.expanduser("~/.coworker/secrets")
    out.setdefault("GOOGLE_CLIENT_FILE", os.path.join(secrets_dir, "google-connect-client.json"))
    out.setdefault("GOOGLE_GRANT_FILE", os.path.join(secrets_dir, "google-connect-grant.json"))
    return out


def read_json(path):
    try:
        with open(path) as handle:
            return json.load(handle)
    except FileNotFoundError:
        return None


def write_json(path, data):
    folder = os.path.dirname(path)
    os.makedirs(folder, mode=0o700, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=folder, prefix=".gc.")
    try:
        os.fchmod(fd, 0o600)
        with os.fdopen(fd, "w") as handle:
            json.dump(data, handle)
        os.replace(tmp, path)
    except BaseException:
        if os.path.exists(tmp):
            os.unlink(tmp)
        raise


def pending_path(cfg):
    return os.path.join(os.path.dirname(cfg["GOOGLE_GRANT_FILE"]), "google-connect-pending.json")


# ---- HTTP ----------------------------------------------------------------------------------------

def google_error(raw, status):
    """Google's error as one line. Never includes what was sent."""
    try:
        data = json.loads(raw)
    except (ValueError, TypeError):
        return "HTTP %s" % status
    err = data.get("error")
    if isinstance(err, dict):
        reason = ""
        for d in err.get("details") or []:
            reason = reason or d.get("reason", "")
        if not reason and err.get("errors"):
            reason = err["errors"][0].get("reason", "")
        return "HTTP %s %s: %s" % (status, reason or err.get("status", ""), (err.get("message") or "").rstrip("."))
    return "HTTP %s %s: %s" % (status, err, (data.get("error_description") or "").rstrip("."))


def http(method, url, headers=None, form=None, body=None):
    """Returns (status, parsed JSON or {}, raw bytes)."""
    data = None
    headers = dict(headers or {})
    if form is not None:
        data = urllib.parse.urlencode(form).encode()
        headers["Content-Type"] = "application/x-www-form-urlencoded"
    elif body is not None:
        data = json.dumps(body).encode()
        headers["Content-Type"] = "application/json"
    request = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            raw, status = response.read(), response.status
    except urllib.error.HTTPError as error:
        raw, status = error.read(), error.code
    except (urllib.error.URLError, OSError) as error:
        raise Fail("could not reach %s: %s" % (urllib.parse.urlsplit(url).netloc, getattr(error, "reason", error)))
    try:
        parsed = json.loads(raw) if raw else {}
    except ValueError:
        parsed = {}
    return status, parsed, raw


class ApiError(Fail):
    def __init__(self, method, url, status, raw):
        self.status = status
        self.line = google_error(raw, status)
        super().__init__("%s %s: %s" % (method, url.split("?")[0], self.line))


# ---- credentials ---------------------------------------------------------------------------------

class UserGrant:
    """The super admin's grant: a refresh token in GOOGLE_GRANT_FILE."""

    def __init__(self, cfg):
        self.cfg = cfg

    def token(self, force=False):
        grant = read_json(self.cfg["GOOGLE_GRANT_FILE"])
        if not grant or not grant.get("refresh_token"):
            raise Fail("no grant yet: send the consent link (consent-url) and wait for the click", 3)
        if not force and grant.get("access_token") and grant.get("expires_at", 0) - 60 > time.time():
            return grant["access_token"]
        client = load_client(self.cfg)
        form = {"grant_type": "refresh_token", "refresh_token": grant["refresh_token"], "client_id": client["client_id"]}
        if client.get("client_secret"):
            form["client_secret"] = client["client_secret"]
        status, data, raw = http("POST", TOKEN_URL, form=form)
        if status != 200:
            hint = " The grant was revoked or expired: send a new consent link." if b"invalid_grant" in raw else ""
            raise Fail("Google refused to refresh the grant: %s.%s" % (google_error(raw, status), hint), 3)
        grant["access_token"] = data["access_token"]
        grant["expires_at"] = int(time.time()) + int(data.get("expires_in", 0))
        if data.get("refresh_token"):
            grant["refresh_token"] = data["refresh_token"]
        write_json(self.cfg["GOOGLE_GRANT_FILE"], grant)
        return grant["access_token"]


def b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def sign_rs256(pem, message):
    """RS256 signature with the openssl program; the key sits in a 700 temp folder only meanwhile."""
    if not shutil.which("openssl"):
        raise Fail("openssl is not installed; it signs the service account's token request", 2)
    folder = tempfile.mkdtemp(prefix="gc-")
    try:
        os.chmod(folder, 0o700)
        keyfile = os.path.join(folder, "k.pem")
        fd = os.open(keyfile, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "w") as handle:
            handle.write(pem)
        result = subprocess.run(["openssl", "dgst", "-sha256", "-sign", keyfile], input=message,
                                capture_output=True)
    finally:
        shutil.rmtree(folder, ignore_errors=True)
    if result.returncode != 0 or not result.stdout:
        raise Fail("openssl could not sign with the service account key", 3)
    return result.stdout


def service_account_assertion(key, now=None):
    now = int(now or time.time())
    header = {"alg": "RS256", "typ": "JWT", "kid": key.get("private_key_id", "")}
    claims = {"iss": key["client_email"], "scope": CLOUD_SCOPE, "aud": key.get("token_uri") or TOKEN_URL,
              "iat": now, "exp": now + 3600}
    signing_input = (b64url(json.dumps(header, separators=(",", ":")).encode()) + "." +
                     b64url(json.dumps(claims, separators=(",", ":")).encode())).encode()
    return signing_input.decode() + "." + b64url(sign_rs256(key["private_key"], signing_input))


class ServiceAccount:
    """The google-admin service account, from its JSON key (held in 1Password)."""

    def __init__(self, key):
        if key.get("type") != "service_account" or not key.get("private_key"):
            raise Fail("the 1Password document is not a service account JSON key", 3)
        self.key = key
        self.email = key["client_email"]
        self.project = key["project_id"]
        self._token, self._expires = None, 0

    def token(self, force=False):
        if not force and self._token and self._expires - 60 > time.time():
            return self._token
        status, data, raw = http("POST", TOKEN_URL, form={
            "grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer",
            "assertion": service_account_assertion(self.key)})
        if status != 200:
            raise Fail("Google refused the service account key: %s" % google_error(raw, status), 3)
        self._token, self._expires = data["access_token"], time.time() + int(data.get("expires_in", 0))
        return self._token


class Api:
    def __init__(self, cred):
        self.cred = cred

    def call(self, method, url, body=None, allow=()):
        for attempt in range(10):
            headers = {"Authorization": "Bearer " + self.cred.token(force=(attempt == 1))}
            status, data, raw = http(method, url, headers=headers, body=body)
            if status == 401 and attempt == 0:
                continue
            if status == 403 and b"SERVICE_DISABLED" in raw and attempt < 9:
                time.sleep(15)    # an API turned on a moment ago takes a minute or two to answer
                continue
            break
        if 200 <= status < 300 or status in allow:
            return status, data
        raise ApiError(method, url, status, raw)

    def wait(self, base, op, minutes=5):
        """Polls a long-running operation until done; returns its response."""
        deadline = time.time() + minutes * 60
        while not op.get("done"):
            if time.time() > deadline:
                raise Fail("Google's operation %s did not finish in %d minutes" % (op.get("name"), minutes))
            time.sleep(2)
            _, op = self.call("GET", "%s/%s" % (base, op["name"]))
        if op.get("error"):
            raise Fail("Google's operation failed: %s" % (op["error"].get("message") or op["error"]))
        return op.get("response") or {}

    def pages(self, url, key):
        token = None
        while True:
            sep = "&" if "?" in url else "?"
            _, data = self.call("GET", url + (sep + "pageToken=" + urllib.parse.quote(token) if token else ""))
            for item in data.get(key, []):
                yield item
            token = data.get("nextPageToken")
            if not token:
                return


# ---- 1Password -----------------------------------------------------------------------------------

class Vault:
    def __init__(self, cfg):
        self.vault = cfg.get("OP_VAULT")
        self.token_file = cfg.get("OP_TOKEN_FILE")
        if not self.vault:
            raise Fail("set OP_VAULT (the 1Password vault id) in ~/.coworker/google-admin.conf", 2)
        if not self.token_file or not os.access(self.token_file, os.R_OK):
            raise Fail("set OP_TOKEN_FILE to a readable 1Password service-account token file", 2)
        if not shutil.which(os.environ.get("OP", "op")):
            raise Fail("the 1Password CLI op is not installed", 2)

    def op(self, *args, stdin=None):
        env = dict(os.environ, OP_SERVICE_ACCOUNT_TOKEN=open(self.token_file).read().strip())
        return subprocess.run([os.environ.get("OP", "op")] + list(args), input=stdin, capture_output=True, env=env)

    def exists(self, title):
        return self.op("item", "get", title, "--vault", self.vault, "--format", "json").returncode == 0

    def fields(self, title):
        r = self.op("item", "get", title, "--vault", self.vault, "--format", "json")
        if r.returncode != 0:
            return None
        return {(f.get("label") or "").lower(): f.get("value") for f in json.loads(r.stdout).get("fields", [])}

    def read_document(self, title):
        r = self.op("document", "get", title, "--vault", self.vault)
        if r.returncode != 0:
            raise Fail('the 1Password document "%s" is not readable in vault %s: %s' % (
                title, self.vault, last_line(r.stderr)), 3)
        return r.stdout

    def _with_file(self, name, content, *args):
        folder = tempfile.mkdtemp(prefix="gc-")
        try:
            os.chmod(folder, 0o700)
            path = os.path.join(folder, name)
            fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            with os.fdopen(fd, "wb") as handle:
                handle.write(content)
            return self.op(*[a.replace("{file}", path) for a in args])
        finally:
            shutil.rmtree(folder, ignore_errors=True)

    def create_document(self, title, content, filename):
        r = self._with_file(filename, content, "document", "create", "{file}", "--title", title,
                            "--vault", self.vault)
        if r.returncode != 0:
            raise Fail("1Password refused the document: %s" % last_line(r.stderr))

    def create_api_credential(self, title, key_string, key_id, service, project, note):
        item = {"title": title, "category": "API_CREDENTIAL", "fields": [
            {"id": "credential", "type": "CONCEALED", "label": "credential", "value": key_string},
            {"id": "google_key_id", "type": "STRING", "label": "google key id", "value": key_id},
            {"id": "google_service", "type": "STRING", "label": "google service", "value": service},
            {"id": "google_project", "type": "STRING", "label": "google project", "value": project},
            {"id": "notesPlain", "type": "STRING", "purpose": "NOTES", "label": "notesPlain", "value": note}]}
        r = self._with_file("item.json", json.dumps(item).encode(), "item", "create", "--vault", self.vault,
                            "--template", "{file}")
        if r.returncode != 0:
            raise Fail("1Password refused the item: %s" % last_line(r.stderr))

    def archive(self, title):
        r = self.op("item", "delete", title, "--vault", self.vault, "--archive")
        if r.returncode != 0:
            raise Fail("could not archive the old item: %s" % last_line(r.stderr))


def last_line(err):
    text = (err or b"").decode(errors="replace").strip().splitlines()
    return re.sub(r"(?i)(ops_|AIza)[A-Za-z0-9_\-]+", "[hidden]", text[-1] if text else "no detail")[:200]


# ---- consent -------------------------------------------------------------------------------------

def load_client(cfg):
    client = read_json(cfg["GOOGLE_CLIENT_FILE"])
    if not client or not client.get("client_id"):
        raise Fail("no OAuth client stored: run set-client < client.json (SKILL.md, 'The OAuth client')", 2)
    return client


def scopes_for(cloud_only):
    return BASE_SCOPES if cloud_only else BASE_SCOPES + WORKSPACE_SCOPES


def build_consent_url(client_id, redirect_uri, state, challenge, scopes, login_hint=None, hd=None):
    query = {"client_id": client_id, "redirect_uri": redirect_uri, "response_type": "code",
             "scope": " ".join(scopes), "state": state, "code_challenge": challenge,
             "code_challenge_method": "S256", "access_type": "offline", "prompt": "consent"}
    if login_hint:
        query["login_hint"] = login_hint
    if hd:
        query["hd"] = hd
    return AUTH_URL + "?" + urllib.parse.urlencode(query)


def cmd_set_client(cfg, args):
    try:
        data = json.load(sys.stdin)
    except ValueError:
        raise Fail("set-client reads the OAuth client JSON on stdin; that was not JSON", 2)
    for key in ("installed", "web"):
        if isinstance(data.get(key), dict):
            data = dict(data[key], kind="desktop" if key == "installed" else "web")
    client_id = (data.get("client_id") or "").strip()
    if not client_id.endswith(".apps.googleusercontent.com"):
        raise Fail("that JSON has no Google client_id", 2)
    write_json(cfg["GOOGLE_CLIENT_FILE"], {"client_id": client_id, "client_secret": (data.get("client_secret") or "").strip(),
                                           "kind": data.get("kind", "unknown")})
    print("stored the OAuth client (project number %s, type %s)" % (client_id.split("-", 1)[0], data.get("kind", "unknown")))


def cmd_consent_url(cfg, args):
    client = load_client(cfg)
    redirect_uri = args.redirect_uri or "http://127.0.0.1:%d" % args.port
    verifier = pysecrets.token_urlsafe(64)
    challenge = b64url(hashlib.sha256(verifier.encode()).digest())
    state = pysecrets.token_urlsafe(24)
    scopes = scopes_for(args.cloud_only)
    write_json(pending_path(cfg), {"state": state, "code_verifier": verifier, "redirect_uri": redirect_uri,
                                   "scopes": scopes, "created": int(time.time())})
    print(build_consent_url(client["client_id"], redirect_uri, state, challenge, scopes, args.login_hint, args.hd))


def extract_code(value, pending):
    value = value.strip().strip("'\"")
    if "://" in value or value.startswith("?") or "code=" in value or "error=" in value:
        query = urllib.parse.urlsplit(value).query if "://" in value else value.lstrip("?")
        params = urllib.parse.parse_qs(query)
        if params.get("error"):
            raise Fail("Google returned %s; nothing was stored" % params["error"][0])
        if not params.get("code"):
            raise Fail("that address has no code= in it; paste the whole address the browser ended on", 2)
        if params.get("state", [""])[0] != pending["state"]:
            raise Fail("that address is from an older consent link; send the newest one", 2)
        return params["code"][0]
    return value


def finish(cfg, value):
    client = load_client(cfg)
    pending = read_json(pending_path(cfg))
    if not pending:
        raise Fail("no consent link is waiting; run consent-url first", 2)
    form = {"grant_type": "authorization_code", "code": extract_code(value, pending), "client_id": client["client_id"],
            "code_verifier": pending["code_verifier"], "redirect_uri": pending["redirect_uri"]}
    if client.get("client_secret"):
        form["client_secret"] = client["client_secret"]
    status, data, raw = http("POST", TOKEN_URL, form=form)
    if status != 200:
        raise Fail("Google refused the code: %s; nothing was stored" % google_error(raw, status))
    if not data.get("refresh_token"):
        raise Fail("Google returned no refresh token; send a new consent link")
    now = int(time.time())
    grant = {"refresh_token": data["refresh_token"], "access_token": data.get("access_token", ""),
             "expires_at": now + int(data.get("expires_in", 0)), "scope": data.get("scope", ""), "obtained_at": now}
    if data.get("refresh_token_expires_in"):
        grant["refresh_expires_at"] = now + int(data["refresh_token_expires_in"])
    write_json(cfg["GOOGLE_GRANT_FILE"], grant)
    os.unlink(pending_path(cfg))
    granted = set(grant["scope"].split())
    missing = [s.rsplit("/", 1)[-1] for s in pending.get("scopes", []) if s not in granted and s != "openid"]
    print("stored the grant (mode 600)")
    if CLOUD_SCOPE not in granted:
        print("WARNING: Google Cloud access was not granted: the box was left unticked. Send a new link.")
    elif missing:
        print("WARNING: not granted: " + ", ".join(missing))
    if grant.get("refresh_expires_at"):
        print("WARNING: this grant ends in %.1f days: the OAuth app is in Testing. Run setup now." %
              ((grant["refresh_expires_at"] - now) / 86400.0))


def cmd_listen(cfg, args):
    import http.server
    pending = read_json(pending_path(cfg))
    if not pending:
        raise Fail("no consent link is waiting; run consent-url first", 2)
    parts = urllib.parse.urlsplit(pending["redirect_uri"])
    outcome = {}

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            if "code=" not in self.path and "error=" not in self.path:
                self.send_response(404)
                self.end_headers()
                return
            try:
                finish(cfg, self.path[self.path.index("?"):])
                outcome["ok"] = True
                text = "Done. Your agent has the access it asked for. You can close this tab."
            except Fail as error:
                outcome["error"] = str(error)
                text = "Not stored: %s" % error
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.end_headers()
            self.wfile.write(text.encode())

        def log_message(self, *a):
            pass

    server = http.server.HTTPServer((parts.hostname, parts.port), Handler)
    server.timeout = 5
    deadline = time.time() + args.minutes * 60
    print("waiting on %s for %d minutes" % (pending["redirect_uri"], args.minutes), flush=True)
    while not outcome and time.time() < deadline:
        server.handle_request()
    server.server_close()
    if outcome.get("error"):
        raise Fail(outcome["error"])
    if not outcome:
        raise Fail("nobody came back in %d minutes; the link still works with finish" % args.minutes)


def cmd_revoke(cfg, args):
    grant = read_json(cfg["GOOGLE_GRANT_FILE"])
    if not grant:
        print("no grant stored; nothing to revoke")
        return
    status, _, raw = http("POST", REVOKE_URL, form={"token": grant["refresh_token"]})
    if status != 200 and b"invalid_token" not in raw:
        raise Fail("Google refused the revoke: %s" % google_error(raw, status))
    os.unlink(cfg["GOOGLE_GRANT_FILE"])
    print("revoked the person's grant and removed it from this machine")


# ---- the steps -----------------------------------------------------------------------------------

def key_id(title):
    s = re.sub(r"-+", "-", re.sub(r"[^a-z0-9]", "-", title.lower())).strip("-")
    if not re.match(r"^[a-z]", s):
        s = "k-" + s
    return re.sub(r"-+", "-", "%s-%s" % (s[:48].rstrip("-"), time.strftime("%Y%m%d%H%M%S", time.gmtime())))


def add_binding(policy, role, member):
    """Adds member to role in an IAM policy. Returns True when it changed."""
    bindings = policy.setdefault("bindings", [])
    for b in bindings:
        if b.get("role") == role and not b.get("condition"):
            if member in b.setdefault("members", []):
                return False
            b["members"].append(member)
            return True
    bindings.append({"role": role, "members": [member]})
    return True


def remove_binding(policy, role, member):
    """Removes member from role in an IAM policy. Returns True when it changed."""
    changed = False
    for b in policy.get("bindings", []):
        if b.get("role") == role and not b.get("condition") and member in b.get("members", []):
            b["members"].remove(member)
            changed = True
    policy["bindings"] = [b for b in policy.get("bindings", []) if b.get("members")]
    return changed


def enforced(effective):
    """True when an Org Policy effective policy enforces its boolean constraint."""
    return any(r.get("enforce") is True for r in (effective.get("spec") or {}).get("rules", []))


class Setup:
    def __init__(self, cfg, api, report):
        self.cfg, self.api, self.report = cfg, api, report
        self.policy_admin_given = None   # (organization, person) when setup gave the role itself

    def project(self, ref, create, display, parent):
        status, p = self.api.call("GET", "%s/v3/projects/%s" % (CRM, ref), allow=(403, 404))
        if status == 200:
            self.report("project", "found %s (number %s)" % (p["projectId"], p["name"].split("/")[1]))
            return p
        if not create:
            raise Fail("project %s is not visible to the person who clicked (HTTP %s); pass --create to make it" % (ref, status))
        if not parent:
            orgs = list(self.api.pages("%s/v3/organizations:search" % CRM, "organizations"))
            if len(orgs) == 1:
                parent = orgs[0]["name"]
        body = {"projectId": ref, "displayName": display or ref}
        if parent:
            body["parent"] = parent
        _, op = self.api.call("POST", "%s/v3/projects" % CRM, body)
        p = self.api.wait(CRM + "/v3", op)
        self.report("project", "made %s under %s" % (p["projectId"], parent or "no organization"))
        return p

    def enable(self, project, services):
        url = "%s/projects/%s/services?filter=state:ENABLED&pageSize=200" % (SU, project)
        on = {s["config"]["name"] for s in self.api.pages(url, "services")}
        todo = [s for s in services if s not in on]
        for i in range(0, len(todo), 20):
            _, op = self.api.call("POST", "%s/projects/%s/services:batchEnable" % (SU, project),
                                  {"serviceIds": todo[i:i + 20]})
            self.api.wait(SU, op)
        return todo

    def billing(self, project, number, account, budget):
        _, info = self.api.call("GET", "%s/projects/%s/billingInfo" % (BILLING, project))
        if not info.get("billingEnabled"):
            if not account:
                accounts = [a for a in self.api.pages("%s/billingAccounts" % BILLING, "billingAccounts") if a.get("open")]
                if len(accounts) != 1:
                    names = ", ".join("%s (%s)" % (a["name"].split("/")[1], a.get("displayName", "")) for a in accounts)
                    self.report("billing", "not linked: %s open billing accounts are visible%s; "
                                "rerun with --billing-account <id>" % (len(accounts), ": " + names if names else ""), ok=False)
                    return None
                account = accounts[0]["name"]
            account = account if account.startswith("billingAccounts/") else "billingAccounts/" + account
            status, _ = self.api.call("PUT", "%s/projects/%s/billingInfo" % (BILLING, project),
                                      {"billingAccountName": account}, allow=(400,))
            if status == 400:
                linked = [p["projectId"] for p in self.api.pages("%s/%s/projects" % (BILLING, account), "projectBillingInfo")]
                self.report("billing", "not linked: billing account %s is at Google's limit of linked projects (%s). "
                            "Unlink an unused one and rerun, or ask Google for more: "
                            "https://support.google.com/code/contact/billing_quota_increase" % (
                                account.split("/")[1], ", ".join(linked)), ok=False)
                return None
            self.report("billing", "linked %s" % account.split("/")[1])
        else:
            account = info["billingAccountName"]
            self.report("billing", "already linked to %s" % account.split("/")[1])
        if budget:
            mine = "projects/%s" % number
            existing = [b for b in self.api.pages("%s/%s/budgets" % (BUDGETS, account), "budgets")
                        if mine in (b.get("budgetFilter") or {}).get("projects", [])]
            if existing:
                self.report("budget", "already set: %s" % existing[0].get("displayName", "a budget"))
            else:
                self.api.call("POST", "%s/%s/budgets" % (BUDGETS, account), {
                    "displayName": "agents", "budgetFilter": {"projects": [mine]},
                    "amount": {"specifiedAmount": {"units": str(budget)}},
                    "thresholdRules": [{"thresholdPercent": p} for p in (0.5, 0.9, 1.0)]})
                self.report("budget", "set %s a month, alerts at 50/90/100%%" % budget)
        return account

    def service_account(self, project, sa_id=SA_ID, roles=SA_ROLES, display="Google admin agent",
                        description="Makes and rotates the company's Google API keys"):
        email = "%s@%s.iam.gserviceaccount.com" % (sa_id, project)
        status, _ = self.api.call("POST", "%s/projects/%s/serviceAccounts" % (IAM, project), {
            "accountId": sa_id, "serviceAccount": {"displayName": display, "description": description}},
            allow=(409,))
        self.report("service account", ("made " if status == 200 else "already there: ") + email)
        member = "serviceAccount:" + email
        for attempt in range(8):    # a new service account takes a few seconds to be visible to IAM
            _, policy = self.api.call("POST", "%s/v3/projects/%s:getIamPolicy" % (CRM, project),
                                      {"options": {"requestedPolicyVersion": 3}})
            changed = [r for r in roles if add_binding(policy, r, member)]
            if not changed:
                break
            policy["version"] = 3
            status, _ = self.api.call("POST", "%s/v3/projects/%s:setIamPolicy" % (CRM, project),
                                      {"policy": policy}, allow=(400, 409))
            if status == 200:
                break
            time.sleep(5)
        else:
            raise Fail("could not grant the service account its roles after 8 tries")
        self.report("roles", ("granted " if changed else "already held: ") + ", ".join(roles) + " to " + sa_id)
        return email

    def ancestor_org(self, project):
        _, data = self.api.call("POST", "%s/v1/projects/%s:getAncestry" % (CRM, project), {})
        for a in data.get("ancestor", []):
            if a["resourceId"]["type"] == "organization":
                return "organizations/" + a["resourceId"]["id"]
        return None

    def key_policy(self, project, person, constraints=KEY_POLICIES, step="key policy"):
        lifted = []
        for constraint in constraints:
            status, eff = self.api.call("GET", "%s/projects/%s/policies/%s:getEffectivePolicy" % (ORGPOLICY, project, constraint),
                                        allow=(400, 404))
            if status != 200 or not enforced(eff):
                continue
            name = "projects/%s/policies/%s" % (project, constraint)
            body = {"name": name, "spec": {"rules": [{"enforce": False}]}}
            for attempt in range(2):
                try:
                    status, _ = self.api.call("POST", "%s/projects/%s/policies" % (ORGPOLICY, project), body, allow=(409,))
                    if status == 409:
                        self.api.call("PATCH", "%s/%s" % (ORGPOLICY, name), body)
                    break
                except ApiError as error:
                    if error.status != 403 or attempt:
                        raise
                    self.grant_policy_admin(project, person)
            lifted.append(constraint)
        self.report(step, "lifted on this project only: " + ", ".join(lifted) if lifted
                    else "not enforced here; nothing to change")
        return lifted

    def grant_policy_admin(self, project, person):
        """The consenting person gives themself Organization Policy Administrator, then waits for it."""
        org = self.ancestor_org(project)
        if not org:
            raise Fail("the key policy is on but the project has no organization to grant the role on")
        _, policy = self.api.call("POST", "%s/v3/%s:getIamPolicy" % (CRM, org), {"options": {"requestedPolicyVersion": 3}})
        if add_binding(policy, ORG_POLICY_ADMIN, "user:" + person):
            policy["version"] = 3
            self.api.call("POST", "%s/v3/%s:setIamPolicy" % (CRM, org), {"policy": policy})
            self.policy_admin_given = (org, person)
            self.report("policy role", "gave %s %s on %s for this setup" % (person, ORG_POLICY_ADMIN, org))
        time.sleep(60)    # IAM changes take up to a few minutes to apply

    def take_back_policy_admin(self):
        """Removes the role setup gave, once the key exists, so the person keeps only what they had."""
        if not self.policy_admin_given:
            return
        org, person = self.policy_admin_given
        _, policy = self.api.call("POST", "%s/v3/%s:getIamPolicy" % (CRM, org), {"options": {"requestedPolicyVersion": 3}})
        if remove_binding(policy, ORG_POLICY_ADMIN, "user:" + person):
            policy["version"] = 3
            self.api.call("POST", "%s/v3/%s:setIamPolicy" % (CRM, org), {"policy": policy})
        self.policy_admin_given = None
        self.report("policy role", "removed %s from %s again" % (ORG_POLICY_ADMIN, person))

    def sa_key(self, vault, project, email, title, wait_minutes, filename="google-admin.json"):
        if vault.exists(title):
            self.report("service account key", 'already in 1Password as "%s"; not made again' % title)
            return json.loads(vault.read_document(title))
        url = "%s/projects/%s/serviceAccounts/%s/keys" % (IAM, project, email)
        deadline = time.time() + wait_minutes * 60
        while True:   # a lifted policy takes up to about 15 minutes to apply
            try:
                # Google's default key algorithm is RSA 2048, so the body names only the file type.
                _, made = self.api.call("POST", url, {"privateKeyType": "TYPE_GOOGLE_CREDENTIALS_FILE"})  # gitleaks:allow (Google's enum name)
                break
            except ApiError as error:
                waiting_on_policy = error.status in (400, 412) and re.search(r"(?i)polic|constraint", error.line)
                if not waiting_on_policy or time.time() > deadline:
                    raise
                time.sleep(30)
        content = base64.b64decode(made["privateKeyData"])
        try:
            vault.create_document(title, content, filename)
        except Fail:
            self.api.call("DELETE", "%s/%s" % (IAM, made["name"]))
            raise
        if not vault.exists(title):
            raise Fail('1Password did not return "%s" after it was made' % title)
        self.report("service account key", 'made and stored in 1Password as "%s"' % title)
        return json.loads(content)


# ---- API keys (as the service account) -----------------------------------------------------------

def sa_from_vault(cfg, vault):
    key = ServiceAccount(json.loads(vault.read_document(cfg["GOOGLE_SA_ITEM"])))
    return key, cfg.get("GOOGLE_PROJECT") or key.project


def make_key(api, project, service, display, bound_to=None):
    """An API key restricted to one service. With bound_to, the key is bound to that service account:
    Vertex AI accepts it and acts as that account, with its roles and its project's billing."""
    for svc in dict.fromkeys(["apikeys.googleapis.com", service]):
        _, op = api.call("POST", "%s/projects/%s/services/%s:enable" % (SU, project, svc))
        api.wait(SU, op)
    kid = key_id(display)
    body = {"displayName": display, "restrictions": {"apiTargets": [{"service": service}]}}
    if bound_to:
        body["serviceAccountEmail"] = bound_to
    _, op = api.call("POST", "%s/projects/%s/locations/global/keys?keyId=%s" % (APIKEYS, project, kid), body)
    api.wait(APIKEYS, op)
    _, data = api.call("GET", "%s/projects/%s/locations/global/keys/%s/keyString" % (APIKEYS, project, kid))
    if not data.get("keyString"):
        raise Fail("key %s was made but came back empty; delete it with rotate or in the console" % kid)
    return kid, data["keyString"]


def store_key(vault, title, ks, kid, service, project):
    note = ("Google Cloud project %s, API key %s, restricted to %s. Made by google_connect.py on %s. "
            'Rotate with: google-keys.sh rotate "%s"' % (project, kid, service, time.strftime("%Y-%m-%d"), title))
    vault.create_api_credential(title, ks, kid, service, project, note)
    if not vault.exists(title):
        raise Fail('1Password did not return "%s" after it was made' % title)


def create_key(cfg, vault, api, project, title, service, display=None, bound_to=None):
    if not service.endswith(".googleapis.com"):
        raise Fail("the service is a name like aiplatform.googleapis.com", 2)
    if vault.exists(title):
        raise Fail('"%s" is already in 1Password; use: rotate "%s"' % (title, title), 2)
    kid, ks = make_key(api, project, service, display or title, bound_to)
    try:
        store_key(vault, title, ks, kid, service, project)
    except Fail:
        api.call("DELETE", "%s/projects/%s/locations/global/keys/%s" % (APIKEYS, project, kid))
        raise
    return 'made: "%s" in vault %s (key %s on %s, restricted to %s%s)' % (
        title, vault.vault, kid, project, service, ", bound to " + bound_to if bound_to else "")


def cmd_keys(cfg, args):
    vault = Vault(cfg)
    sa, project = sa_from_vault(cfg, vault)
    api = Api(sa)
    if args.cmd == "check":
        on = {s["config"]["name"] for s in api.pages(
            "%s/projects/%s/services?filter=state:ENABLED&pageSize=200" % (SU, project), "services")}
        print("OK: signed in as %s on project %s; %d APIs on; API Keys API %s; Vertex AI API %s; "
              "AI Studio Gemini API %s (optional)." % (
                  sa.email, project, len(on), "on" if "apikeys.googleapis.com" in on else "off (create turns it on)",
                  "on" if AIPLATFORM in on else "off (setup turns it on)",
                  "on" if "generativelanguage.googleapis.com" in on else "off"))
    elif args.cmd == "enable":
        _, op = api.call("POST", "%s/projects/%s/services/%s:enable" % (SU, project, args.service))
        api.wait(SU, op)
        print("enabled: %s on %s" % (args.service, project))
    elif args.cmd == "list":
        for k in api.pages("%s/projects/%s/locations/global/keys" % (APIKEYS, project), "keys"):
            apis = ",".join(t.get("service", "") for t in (k.get("restrictions") or {}).get("apiTargets", []))
            print("%s\t%s\t%s" % (k["name"].rsplit("/", 1)[-1], k.get("displayName", ""), apis or "(unrestricted)"))
    elif args.cmd == "create":
        print(create_key(cfg, vault, api, project, args.title, args.service, args.display))
    elif args.cmd == "rotate":
        f = vault.fields(args.title)
        if f is None:
            raise Fail('"%s" is not in vault %s' % (args.title, vault.vault), 2)
        old, service = f.get("google key id"), f.get("google service")
        if not service:
            raise Fail('"%s" has no "google service" field, so it was not made here; make a new one with create' % args.title, 2)
        kid, ks = make_key(api, project, service, args.title)
        vault.archive(args.title)
        try:
            store_key(vault, args.title, ks, kid, service, project)
        except Fail as error:
            raise Fail("%s. The old item is in the 1Password Archive: restore it there" % error)
        if old:
            api.call("DELETE", "%s/projects/%s/locations/global/keys/%s" % (APIKEYS, project, old))
            print('rotated: "%s" now holds key %s; old key %s deleted (Google keeps it 30 days to undelete)' % (args.title, kid, old))
        else:
            print('rotated: "%s" now holds key %s; the old item named no Google key, delete it in the console' % (args.title, kid))


# ---- setup ---------------------------------------------------------------------------------------

def vertex(s, cfg, vault, api, sa_api, admin_email, project, person, args, report):
    """Gemini on Vertex AI: the image-studio service account, its JSON key, and any bound API keys.
    google-admin makes the bound keys (it holds API Keys Admin), so it gets Service Account API Key
    Binding Admin on image-studio alone."""
    email = s.service_account(project, VERTEX_SA_ID, VERTEX_ROLES, "Gemini on Vertex AI",
                              "Calls Gemini on Vertex AI (images, text) for the company's agents")
    todo = [t for t in args.vertex_key if not vault.exists(t)]
    try:
        if not vault.exists(cfg["GOOGLE_VERTEX_ITEM"]):
            s.key_policy(project, person)
        s.sa_key(vault, project, email, cfg["GOOGLE_VERTEX_ITEM"], args.wait_minutes, VERTEX_SA_ID + ".json")
        if todo:
            s.key_policy(project, person, [API_KEY_POLICY], "API key policy")
    finally:
        s.take_back_policy_admin()
    if todo:
        url = "%s/projects/%s/serviceAccounts/%s" % (IAM, project, email)
        _, policy = api.call("POST", url + ":getIamPolicy")
        member = "serviceAccount:" + admin_email
        if add_binding(policy, BINDING_ADMIN, member):
            api.call("POST", url + ":setIamPolicy", {"policy": policy})
            report("binding role", "gave %s %s on %s only" % (admin_email, BINDING_ADMIN, email))
            time.sleep(60)    # IAM changes take a minute or two to apply
    for title in args.vertex_key:
        if title not in todo:
            report("Vertex API key", '"%s" already in 1Password; not made again' % title)
            continue
        deadline = time.time() + args.wait_minutes * 60
        iam_deadline = time.time() + 300    # a new IAM grant applies within minutes; a 403 after that is real
        while True:   # a lifted policy takes a few minutes to apply
            try:
                report("Vertex API key", create_key(cfg, vault, sa_api, project, title, AIPLATFORM, bound_to=email))
                break
            except Fail as error:     # an API error, or the key operation refused by the policy
                waiting = (re.search(r"(?i)polic|constraint", str(error)) or
                           (getattr(error, "status", 0) == 403 and time.time() < iam_deadline))
                if not waiting or time.time() > deadline:
                    raise
                time.sleep(30)


def cmd_setup(cfg, args):
    rows = []

    def report(step, what, ok=True):
        rows.append((step, what, ok))
        print("%-20s %s%s" % (step, "" if ok else "NOT DONE: ", what), flush=True)

    api = Api(UserGrant(cfg))
    _, me = api.call("GET", USERINFO)
    person = me.get("email", "")
    report("grant", "acting for %s" % person)
    vault = Vault(cfg)
    s = Setup(cfg, api, report)
    if args.project == load_client(cfg)["client_id"].split("-", 1)[0]:
        # The OAuth client's own project: Google counts every call against it, so its APIs go on first.
        turned_on = s.enable(args.project, ADMIN_APIS)
        report("client project", "turned on: " + ", ".join(turned_on) if turned_on else "admin APIs already on")
    p = s.project(args.project, args.create, args.display_name, args.parent)
    project, number = p["projectId"], p["name"].split("/")[1]
    turned_on = s.enable(project, ADMIN_APIS)
    report("admin APIs", "turned on: " + ", ".join(turned_on) if turned_on else "already on")
    s.billing(project, number, args.billing_account, args.budget)
    extra = list(dict.fromkeys(args.api + [k.split("=", 1)[1] for k in args.key] +
                               ([] if args.no_vertex else [AIPLATFORM])))
    if extra:
        turned_on = s.enable(project, extra)
        report("APIs", "turned on: " + ", ".join(turned_on) if turned_on else "already on: " + ", ".join(extra))
    email = s.service_account(project)
    try:
        s.key_policy(project, person)
        key = s.sa_key(vault, project, email, cfg["GOOGLE_SA_ITEM"], args.wait_minutes)
    finally:
        s.take_back_policy_admin()
    sa_api = Api(ServiceAccount(key))
    if not args.no_vertex:
        vertex(s, cfg, vault, api, sa_api, email, project, person, args, report)
    for pair in args.key:
        title, service = pair.split("=", 1)
        if vault.exists(title):
            report("API key", '"%s" already in 1Password; not made again' % title)
        else:
            report("API key", create_key(cfg, vault, sa_api, project, title, service))
    failed = [r for r in rows if not r[2]]
    if args.keep_grant or failed:
        report("grant", "kept: %s" % ("--keep-grant was given" if args.keep_grant
                                      else "a step is not done, so setup can run again with no new click"))
    else:
        cmd_revoke(cfg, args)
        report("grant", "revoked: the service account does the rest")
    print("RESULT %s" % ("done" if not failed else "not done: " + "; ".join(r[0] for r in failed)))
    if failed:
        raise Fail("setup is not finished", 4)


# ---- selftest ------------------------------------------------------------------------------------

def cmd_selftest(cfg, args):
    results = []

    def check(name, ok):
        results.append(ok)
        print("%s %s" % ("PASS" if ok else "FAIL", name))

    folder = tempfile.mkdtemp(prefix="gc-test-")
    try:
        pem_path = os.path.join(folder, "k.pem")
        subprocess.run(["openssl", "genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048", "-out", pem_path],
                       check=True, capture_output=True)
        pub = os.path.join(folder, "p.pem")
        subprocess.run(["openssl", "pkey", "-in", pem_path, "-pubout", "-out", pub], check=True, capture_output=True)
        key = {"type": "service_account", "client_email": "google-admin@p.iam.gserviceaccount.com", "project_id": "p",
               "private_key": open(pem_path).read(), "private_key_id": "abc", "token_uri": TOKEN_URL}
        jwt = service_account_assertion(key, now=1000)
        head, claims, sig = jwt.split(".")
        pad = lambda s: base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))
        c = json.loads(pad(claims))
        check("JWT claims: issuer, scope, audience, one hour", c["iss"] == key["client_email"] and c["scope"] == CLOUD_SCOPE
              and c["aud"] == TOKEN_URL and c["exp"] - c["iat"] == 3600)
        check("JWT header: RS256 with the key id", json.loads(pad(head)) == {"alg": "RS256", "typ": "JWT", "kid": "abc"})
        sig_path = os.path.join(folder, "s")
        open(sig_path, "wb").write(pad(sig))
        v = subprocess.run(["openssl", "dgst", "-sha256", "-verify", pub, "-signature", sig_path],
                           input=(head + "." + claims).encode(), capture_output=True)
        check("JWT signature verifies with the public key", v.returncode == 0)
    finally:
        shutil.rmtree(folder, ignore_errors=True)
    url = build_consent_url("1-x.apps.googleusercontent.com", "http://127.0.0.1:8765", "st", "ch", scopes_for(False))
    q = urllib.parse.parse_qs(urllib.parse.urlsplit(url).query)
    check("consent link: loopback, PKCE, offline, cloud and Workspace scopes",
          q["redirect_uri"] == ["http://127.0.0.1:8765"] and q["code_challenge_method"] == ["S256"]
          and q["access_type"] == ["offline"] and CLOUD_SCOPE in q["scope"][0] and WORKSPACE_SCOPES[0] in q["scope"][0])
    check("consent link --cloud-only asks for no Workspace scope", not set(WORKSPACE_SCOPES) & set(scopes_for(True)))
    check("returned address gives the code", extract_code("http://127.0.0.1:8765/?state=s&code=4/x&scope=y", {"state": "s"}) == "4/x")
    try:
        extract_code("http://127.0.0.1:8765/?state=other&code=4/x", {"state": "s"})
        check("an address from an older link is refused", False)
    except Fail:
        check("an address from an older link is refused", True)
    kid = key_id("Google Gemini API key - Ouvrix design")
    check("key id: lower case, letter first, at most 63", re.match(r"^[a-z][a-z0-9-]{0,62}$", kid) is not None
          and kid.startswith("google-gemini-api-key-ouvrix-design-"))
    check("key id for a title starting with a digit", key_id("9 lives").startswith("k-9-lives-"))
    pol = {"bindings": [{"role": SA_ROLES[0], "members": ["user:a@x"]}]}
    check("binding added to an existing role", add_binding(pol, SA_ROLES[0], "serviceAccount:s") and
          pol["bindings"][0]["members"] == ["user:a@x", "serviceAccount:s"])
    check("binding already there changes nothing", not add_binding(pol, SA_ROLES[0], "serviceAccount:s"))
    check("binding for a new role", add_binding(pol, SA_ROLES[1], "serviceAccount:s") and len(pol["bindings"]) == 2)
    check("binding removed, empty role dropped", remove_binding(pol, SA_ROLES[1], "serviceAccount:s")
          and len(pol["bindings"]) == 1 and not remove_binding(pol, SA_ROLES[1], "serviceAccount:s"))
    check("enforced key policy is seen", enforced({"spec": {"rules": [{"enforce": True}]}}))
    check("lifted or absent key policy is not", not enforced({"spec": {"rules": [{"enforce": False}]}}) and not enforced({}))
    check("Google error line keeps the reason, not the request",
          google_error(b'{"error":{"code":403,"message":"Denied.","status":"PERMISSION_DENIED"}}', 403)
          == "HTTP 403 PERMISSION_DENIED: Denied")
    check("1Password error lines hide tokens and keys", "[hidden]" in last_line(b"bad token ops_abc123 AIzaSyXYZ"))
    a = parser().parse_args(["setup", "--project", "p"])
    check("setup makes the Vertex route by default", not a.no_vertex and a.vertex_key == [] and a.key == [])
    print("%d of %d passed" % (sum(results), len(results)))
    if not all(results):
        raise Fail("selftest failed")


# ---- command line --------------------------------------------------------------------------------

def parser():
    p = argparse.ArgumentParser(prog="google_connect.py", description=__doc__.split("\n")[0])
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("set-client")
    c = sub.add_parser("consent-url")
    c.add_argument("--port", type=int, default=DEFAULT_PORT)
    c.add_argument("--redirect-uri", help="for a web-type client: a redirect URI registered on it")
    c.add_argument("--login-hint", help="the super admin's address, so Google preselects it")
    c.add_argument("--hd", help="the company's Workspace domain, so Google offers only its accounts")
    c.add_argument("--cloud-only", action="store_true", help="ask for Google Cloud only, no Workspace admin")
    l = sub.add_parser("listen")
    l.add_argument("--minutes", type=int, default=30)
    f = sub.add_parser("finish")
    f.add_argument("address", help="the address the browser ended on, or - to read it from stdin")
    sub.add_parser("revoke")
    s = sub.add_parser("setup")
    s.add_argument("--project", required=True, help="project id or number")
    s.add_argument("--create", action="store_true", help="make the project if it is not there")
    s.add_argument("--display-name")
    s.add_argument("--parent", help="organizations/<id> or folders/<id> for a new project (default: the only organization)")
    s.add_argument("--billing-account", help="the billing account id to link when the project has none")
    s.add_argument("--budget", type=int, default=0, help="a monthly budget alert in the billing account's currency")
    s.add_argument("--api", action="append", default=[], help="another API to turn on, e.g. maps-backend.googleapis.com")
    s.add_argument("--key", action="append", default=[],
                   help='"<1Password title>=<service>": an API key to make (optional; Gemini runs on Vertex AI)')
    s.add_argument("--no-vertex", action="store_true",
                   help="skip Vertex AI (on by default: the API, the image-studio service account and its key)")
    s.add_argument("--vertex-key", action="append", default=[],
                   help='"<1Password title>": a Vertex AI API key bound to image-studio, for a server that '
                        'cannot sign a token (a Cloudflare Worker)')
    s.add_argument("--keep-grant", action="store_true", help="keep the person's grant (the lead also administers Workspace)")
    s.add_argument("--wait-minutes", type=int, default=20, help="how long to retry the key while a lifted policy applies")
    sub.add_parser("check")
    sub.add_parser("list")
    e = sub.add_parser("enable")
    e.add_argument("service")
    k = sub.add_parser("create")
    k.add_argument("title")
    k.add_argument("service")
    k.add_argument("display", nargs="?")
    r = sub.add_parser("rotate")
    r.add_argument("title")
    sub.add_parser("selftest")
    return p


def main(argv=None):
    args = parser().parse_args(argv)
    cfg = settings()
    handlers = {"set-client": cmd_set_client, "consent-url": cmd_consent_url, "listen": cmd_listen,
                "finish": lambda c, a: finish(c, sys.stdin.readline() if a.address == "-" else a.address),
                "revoke": cmd_revoke, "setup": cmd_setup, "selftest": cmd_selftest}
    try:
        handlers.get(args.cmd, cmd_keys)(cfg, args)
    except Fail as error:
        print("google-connect: %s" % error, file=sys.stderr)
        return error.code
    return 0


if __name__ == "__main__":
    sys.exit(main())
