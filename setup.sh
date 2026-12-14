#!/usr/bin/env bash
# matrixify: a private Matrix homeserver + Instagram bridge, reachable only over Tailscale.
# Run on the server (Linux with Docker + Tailscale). See README.md.
set -euo pipefail
umask 077   # everything this script creates is private to its owner

DIR="$HOME/matrix"
SERVER_NAME=""
MX_USER="${USER:-admin}"
PORT=8008
SERVE=1
PUBLIC=0
IG_IMAGE="dock.mau.dev/mautrix/meta:ig-v26.11"
SYNAPSE_IMAGE="matrixdotorg/synapse:v1.167.0"

usage() {
  cat <<EOF
Usage: ./setup.sh [options]
  --dir PATH           install directory (default: ~/matrix)
  --server-name NAME   Matrix server name (default: this machine's Tailscale name, e.g. box.tailXXXX.ts.net)
  --user NAME          Matrix admin username to create (default: \$USER)
  --port N             local port for Synapse (default: 8008)
  --ig-image IMAGE     Instagram bridge image (default: $IG_IMAGE)
  --no-serve           don't run 'tailscale serve' (put your own reverse proxy in front)
  --public DOMAIN      no Tailscale: serve publicly at https://DOMAIN via Caddy (opens ports 80/443)
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dir) DIR="$2"; shift 2;;
    --server-name) SERVER_NAME="$2"; shift 2;;
    --user) MX_USER="$2"; shift 2;;
    --port) PORT="$2"; shift 2;;
    --ig-image) IG_IMAGE="$2"; shift 2;;
    --no-serve) SERVE=0; shift;;
    --public) SERVER_NAME="$2"; PUBLIC=1; SERVE=0; shift 2;;
    -h|--help) usage; exit 0;;
    *) echo "Unknown option: $1"; usage; exit 1;;
  esac
done

say()  { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

SUDO=""; [[ $EUID -ne 0 ]] && SUDO="sudo"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ---- preflight -------------------------------------------------------------
for c in docker openssl python3 curl; do command -v "$c" >/dev/null || die "missing '$c'"; done
$SUDO docker compose version >/dev/null 2>&1 || die "docker compose v2 missing (Ubuntu/Debian: sudo apt install docker-compose-v2)"
[[ "$MX_USER" =~ ^[a-z0-9._=/-]+$ ]] || die "username must be lowercase letters, digits, . _ = - /"

if [[ -z "$SERVER_NAME" ]]; then
  command -v tailscale >/dev/null || die "tailscale not found; install it or pass --server-name"
  SERVER_NAME="$(tailscale status --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["Self"]["DNSName"].rstrip("."))')"
  [[ -n "$SERVER_NAME" ]] || die "couldn't read Tailscale DNS name (is MagicDNS on?)"
fi

if [[ $PUBLIC -eq 1 ]]; then
  [[ "$SERVER_NAME" =~ ^[a-z0-9.-]+\.[a-z]{2,}$ ]] || die "--public needs a domain like matrix.example.com"
  MYIP="$(curl -fs4 https://ifconfig.me || true)"
  DNSIP="$(python3 -c 'import socket,sys; print(socket.gethostbyname(sys.argv[1]))' "$SERVER_NAME" 2>/dev/null || true)"
  if [[ -z "$DNSIP" || "$DNSIP" != "$MYIP" ]]; then
    echo "WARNING: $SERVER_NAME resolves to '${DNSIP:-nothing}', this server is '${MYIP:-unknown}'."
    echo "         Caddy can't get an HTTPS certificate until the DNS A record points here."
  fi
fi

[[ -e "$DIR/synapse/homeserver.yaml" ]] && die "$DIR already has an install. Pick another --dir or remove it."

say "Installing to $DIR as server '$SERVER_NAME', admin @$MX_USER:$SERVER_NAME"
mkdir -p "$DIR"/{synapse,postgres,instagram}
chmod 700 "$DIR"
cp "$HERE/docker-compose.yml" "$DIR/"
if [[ $PUBLIC -eq 1 ]]; then cp "$HERE/Caddyfile" "$DIR/"; mkdir -p "$DIR"/caddy/{data,config}; fi
cd "$DIR"

PGPW="$(openssl rand -hex 24)"
cat > .env <<E
PGPW=$PGPW
SYNAPSE_PORT=$PORT
IG_IMAGE=$IG_IMAGE
SYNAPSE_IMAGE=$SYNAPSE_IMAGE
SERVER_NAME=$SERVER_NAME
E
[[ $PUBLIC -eq 1 ]] && echo "COMPOSE_PROFILES=public" >> .env
chmod 600 .env
DC="$SUDO docker compose"

# ---- generate configs ------------------------------------------------------
say "Generating Synapse config"
$SUDO docker run --rm -v "$DIR/synapse:/data" -e SYNAPSE_SERVER_NAME="$SERVER_NAME" \
  -e SYNAPSE_REPORT_STATS=no "$SYNAPSE_IMAGE" generate >/dev/null

say "Generating bridge config"
$SUDO docker run --rm -v "$DIR/instagram:/data" "$IG_IMAGE" >/dev/null 2>&1 || true
$SUDO test -f instagram/config.yaml || die "bridge didn't generate config.yaml"

DPTOKEN="$(openssl rand -hex 32)"
ESCAPED="$(printf %s "$SERVER_NAME" | sed 's/\./\\./g')"
$SUDO tee synapse/doublepuppet.yaml >/dev/null <<E
id: doublepuppet
url:
as_token: $DPTOKEN
hs_token: $(openssl rand -hex 32)
sender_localpart: $(openssl rand -hex 16)
rate_limited: false
namespaces:
  users:
  - regex: '@.*:$ESCAPED'
    exclusive: false
E

say "Configuring Synapse (Postgres, no federation, no public registration)"
$SUDO python3 - "$DIR/synapse/homeserver.yaml" "$PGPW" "$SERVER_NAME" <<'P'
import sys
path, pw, name = sys.argv[1:]
s = open(path).read()
def sub(a, b):
    global s
    if s.count(a) != 1: sys.exit(f"homeserver.yaml: expected one match for {a!r}")
    s = s.replace(a, b)
sub("""database:
  name: sqlite3
  args:
    database: /data/homeserver.db""", f"""database:
  name: psycopg2
  args:
    user: synapse
    password: {pw}
    dbname: synapse
    host: postgres
    cp_min: 5
    cp_max: 10""")
sub("      - federation\n", "")
sub('trusted_key_servers:\n  - server_name: "matrix.org"\n', f"""trusted_key_servers: []
federation_domain_whitelist: []
public_baseurl: https://{name}/
enable_registration: false
suppress_key_server_warning: true
max_upload_size: 100M
app_service_config_files:
  - /data/instagram-registration.yaml
  - /data/doublepuppet.yaml
""")
open(path, "w").write(s)
P

say "Configuring Instagram bridge"
$SUDO python3 - "$DIR/instagram/config.yaml" "$PGPW" "$SERVER_NAME" "$MX_USER" "$DPTOKEN" <<'P'
import sys
path, pw, name, user, dp = sys.argv[1:]
s = open(path).read()
def sub(a, b):
    global s
    if s.count(a) != 1: sys.exit(f"bridge config.yaml: expected one match for {a!r} (bridge config format changed?)")
    s = s.replace(a, b)
sub('        "example.com": user\n        "@admin:example.com": admin',
    f'        "{name}": user\n        "@{user}:{name}": admin')
sub("uri: postgres://user:password@host/database?sslmode=disable",
    f"uri: postgres://synapse:{pw}@postgres/instagram?sslmode=disable")
sub("address: http://example.localhost:8008", "address: http://synapse:8008")
sub("    domain: example.com", f"    domain: {name}")
sub("    address: http://localhost:29330", "    address: http://instagram:29330")
sub("    hostname: 127.0.0.1\n    port: 29330", "    hostname: 0.0.0.0\n    port: 29330")
sub("example.com: as_token:foobar", f"{name}: as_token:{dp}")
# end-to-bridge encryption on by default
i = s.index("\nencryption:")
head, tail = s[:i], s[i:]
tail = tail.replace("    allow: false\n", "    allow: true\n", 1).replace("    default: false\n", "    default: true\n", 1)
s = head + tail
open(path, "w").write(s)
P

say "Generating bridge registration"
$SUDO docker run --rm -v "$DIR/instagram:/data" "$IG_IMAGE" >/dev/null 2>&1 || true
$SUDO test -f instagram/registration.yaml || die "bridge didn't generate registration.yaml"
OWNER="$($SUDO stat -c %u:%g synapse/homeserver.yaml)"
$SUDO cp instagram/registration.yaml synapse/instagram-registration.yaml
$SUDO chown "$OWNER" synapse/instagram-registration.yaml synapse/doublepuppet.yaml
$SUDO sh -c 'chmod 600 synapse/instagram-registration.yaml synapse/doublepuppet.yaml \
  synapse/homeserver.yaml synapse/*.signing.key instagram/config.yaml instagram/registration.yaml'

# ---- start -----------------------------------------------------------------
say "Starting Postgres"
$DC up -d postgres
for _ in $(seq 60); do $DC exec -T postgres pg_isready -U synapse >/dev/null 2>&1 && break; sleep 2; done
$DC exec -T postgres psql -U synapse -tc "SELECT 1 FROM pg_database WHERE datname='instagram'" | grep -q 1 \
  || $DC exec -T postgres psql -U synapse -c "CREATE DATABASE instagram;" >/dev/null

say "Starting Synapse and the bridge"
$DC up -d
for _ in $(seq 90); do curl -fs "http://127.0.0.1:$PORT/_matrix/client/versions" >/dev/null && break; sleep 2; done
curl -fs "http://127.0.0.1:$PORT/_matrix/client/versions" >/dev/null || die "Synapse didn't come up; check: cd $DIR && $DC logs synapse"

say "Creating admin user @$MX_USER:$SERVER_NAME"
MXPW="$(openssl rand -base64 18 | tr -d '/+=')"
$DC exec -T synapse register_new_matrix_user -c /data/homeserver.yaml -u "$MX_USER" -p "$MXPW" -a http://localhost:8008 >/dev/null
echo "$MXPW" > admin-password

# ---- expose over Tailscale -------------------------------------------------
SERVED=0
if [[ $SERVE -eq 1 ]]; then
  say "Exposing https://$SERVER_NAME over Tailscale"
  if $SUDO timeout 30 tailscale serve --bg --https=443 "http://127.0.0.1:$PORT"; then SERVED=1; fi
fi

cat <<EOF

$(printf '\033[1;32mDone.\033[0m')
  Homeserver:  https://$SERVER_NAME
  Username:    $MX_USER
  Password:    in $DIR/admin-password   (cat it, then change it in your client)
  Bridge bot:  @instagrambot:$SERVER_NAME   (send: login instagram)
EOF
if [[ $PUBLIC -eq 1 ]]; then
  cat <<EOF

  PUBLIC MODE: finish these yourself, then Caddy fetches the certificate automatically.
    1. DNS: an A record for $SERVER_NAME pointing to this server's public IP.
    2. Cloud firewall (e.g. OCI security list / AWS security group): allow TCP 80, TCP+UDP 443.
       Docker-published ports usually bypass the host firewall (iptables/ufw), so the cloud
       firewall is the real gate. Open ONLY 80 and 443. Never 8008, 8448, 29330 or 5432.
    3. BEFORE opening them, check for other containers published on 0.0.0.0, which
       would become public too:
         sudo docker ps --format '{{.Names}}  {{.Ports}}' | grep 0.0.0.0
    Check it: curl https://$SERVER_NAME/_matrix/client/versions
EOF
fi
if [[ $SERVE -eq 1 && $SERVED -eq 0 ]]; then
  cat <<EOF

  Tailscale serve isn't active yet. Enable Serve/HTTPS for your tailnet using the link
  printed above, then run:
    sudo tailscale serve --bg --https=443 http://127.0.0.1:$PORT
EOF
fi
