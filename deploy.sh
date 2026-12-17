#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

TF_DIR="$ROOT/terraform"
DB_PASSWORD_FILE="$ROOT/.secrets/db_password"

[[ -f "$ROOT/votingapp.pem" ]] || {
    echo "ERROR: SSH private key not found: $ROOT/votingapp.pem" >&2
    exit 1
}

for command in terraform ssh scp curl; do
    command -v "$command" >/dev/null 2>&1 || {
        echo "ERROR: Required command not found: $command" >&2
        exit 1
    }
done


[[ -f "$DB_PASSWORD_FILE" ]] || {
    echo "ERROR: Database password file not found: $DB_PASSWORD_FILE" >&2
    exit 1
}

[[ -s "$DB_PASSWORD_FILE" ]] || {
    echo "ERROR: Database password file is empty." >&2
    exit 1
}

WEB_IP="$(terraform -chdir="$TF_DIR" output -raw web_public_ip)"
WORKER_IP="$(terraform -chdir="$TF_DIR" output -raw worker_private_ip)"
DATA_IP="$(terraform -chdir="$TF_DIR" output -raw data_private_ip)"
VOTE_URL="$(terraform -chdir="$TF_DIR" output -raw vote_url)"
RESULT_URL="$(terraform -chdir="$TF_DIR" output -raw result_url)"

SSH_RUNTIME_CONFIG="$(mktemp)"
chmod 600 "$SSH_RUNTIME_CONFIG"
trap 'rm -f "$SSH_RUNTIME_CONFIG"' EXIT

cat > "$SSH_RUNTIME_CONFIG" <<EOF_SSH
Host votingapp-*
    User ubuntu
    IdentityFile $ROOT/votingapp.pem
    IdentitiesOnly yes
    UserKnownHostsFile $ROOT/.known_hosts
    StrictHostKeyChecking accept-new

Host votingapp-web
    HostName $WEB_IP

Host votingapp-worker
    HostName $WORKER_IP
    ProxyJump votingapp-web

Host votingapp-data
    HostName $DATA_IP
    ProxyJump votingapp-web
EOF_SSH

SSH=(ssh -F "$SSH_RUNTIME_CONFIG" -o BatchMode=yes)
SCP=(scp -F "$SSH_RUNTIME_CONFIG")

echo "Deployment targets loaded from Terraform:"
echo "  Web:    $WEB_IP"
echo "  Worker: $WORKER_IP"
echo "  Data:   $DATA_IP"
echo "  Vote:   $VOTE_URL"
echo "  Result: $RESULT_URL"

configure_data() {
    echo "=== Deploying Data tier ==="

    "${SSH[@]}" votingapp-data "sudo bash -s -- '$DATA_IP'" <<'REMOTE'
set -euo pipefail
DATA_IP="$1"

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y postgresql redis-server

REDIS_CONF=/etc/redis/redis.conf
sed -i "s/^bind .*/bind 127.0.0.1 $DATA_IP/" "$REDIS_CONF"
sed -i 's/^protected-mode .*/protected-mode no/' "$REDIS_CONF"

PG_VERSION="$(ls /etc/postgresql | sort -V | tail -n 1)"
PG_CONF="/etc/postgresql/$PG_VERSION/main/postgresql.conf"
PG_HBA="/etc/postgresql/$PG_VERSION/main/pg_hba.conf"

sed -i -E "s/^[#[:space:]]*listen_addresses[[:space:]]*=.*/listen_addresses = 'localhost,$DATA_IP'/" "$PG_CONF"

if ! grep -qE '^[[:space:]]*host[[:space:]]+voting[[:space:]]+votingapp[[:space:]]+10[.]0[.]0[.]0/16([[:space:]]|$)' "$PG_HBA"; then
    echo 'host voting votingapp 10.0.0.0/16 scram-sha-256' >> "$PG_HBA"
fi

systemctl enable redis-server postgresql
systemctl restart redis-server postgresql
systemctl is-active --quiet redis-server
systemctl is-active --quiet postgresql

echo "Data services are active."
REMOTE

    echo "Data tier configuration completed."
}

configure_database() {
    echo "=== Configuring PostgreSQL database ==="

    "${SCP[@]}" "$DB_PASSWORD_FILE" votingapp-data:/tmp/votingapp-db-password

    "${SSH[@]}" votingapp-data 'sudo bash -s' <<'REMOTE'
set -euo pipefail

install -o root -g root -m 600 \
    /tmp/votingapp-db-password /root/votingapp-db-password
rm -f /tmp/votingapp-db-password

python3 - <<'PY'
from pathlib import Path

password = Path("/root/votingapp-db-password").read_text()
if not password or "\n" in password or "\r" in password:
    raise SystemExit("Invalid database password file")

escaped = password.replace("'", "''")
sql = f"""
DO $$
BEGIN
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'votingapp') THEN
        CREATE ROLE votingapp LOGIN;
    END IF;
END
$$;
ALTER ROLE votingapp WITH LOGIN PASSWORD '{escaped}';
SELECT 'CREATE DATABASE voting OWNER votingapp'
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'voting')
\\gexec
ALTER DATABASE voting OWNER TO votingapp;
"""
Path("/var/lib/postgresql/votingapp-setup.sql").write_text(sql)
Path("/var/lib/postgresql/votingapp-setup.sql").chmod(0o600)
PY

chown postgres:postgres /var/lib/postgresql/votingapp-setup.sql
sudo -u postgres psql -v ON_ERROR_STOP=1 -f /var/lib/postgresql/votingapp-setup.sql
rm -f /root/votingapp-db-password /var/lib/postgresql/votingapp-setup.sql

echo "PostgreSQL role and database configured."
REMOTE

    echo "Database configuration completed."
}

check_data_health() {
    echo "=== Checking Data tier health ==="

    "${SSH[@]}" votingapp-data 'sudo bash -s' <<'REMOTE'
set -euo pipefail

systemctl is-active --quiet postgresql
systemctl is-active --quiet redis-server

sudo -u postgres pg_isready
redis-cli ping | grep -qx PONG

echo "Data tier health check passed."
REMOTE
}


configure_worker() {
    echo "=== Deploying Worker tier ==="

    [[ -f "$ROOT/build/worker/Worker.dll" ]] || {
        echo "ERROR: Worker build not found. Run dotnet publish first." >&2
        return 1
    }

    "${SSH[@]}" votingapp-worker 'sudo mkdir -p /opt/votingapp-worker'
    "${SSH[@]}" votingapp-worker "mkdir -p /tmp/votingapp-worker"
    "${SCP[@]}" -r "$ROOT/build/worker/." votingapp-worker:/tmp/votingapp-worker/

    "${SSH[@]}" votingapp-worker "sudo bash -s -- '$DATA_IP'" <<'REMOTE'
set -euo pipefail
DATA_IP="$1"

if ! command -v dotnet >/dev/null 2>&1 || ! dotnet --list-runtimes | grep -q '^Microsoft.NETCore.App 10[.]'; then
    apt-get update
    apt-get install -y wget
    wget https://packages.microsoft.com/config/ubuntu/24.04/packages-microsoft-prod.deb -O /tmp/packages-microsoft-prod.deb
    dpkg -i /tmp/packages-microsoft-prod.deb
    rm -f /tmp/packages-microsoft-prod.deb
    apt-get update
    apt-get install -y dotnet-runtime-10.0
fi

id votingapp-worker >/dev/null 2>&1 || \
    useradd --system --home /opt/votingapp-worker --shell /usr/sbin/nologin votingapp-worker

mkdir -p /opt/votingapp-worker
cp -a /tmp/votingapp-worker/. /opt/votingapp-worker/
rm -rf /tmp/votingapp-worker
chown -R root:votingapp-worker /opt/votingapp-worker
chmod -R u=rwX,g=rX,o= /opt/votingapp-worker

cat > /etc/votingapp-worker.env <<ENV
DB_HOST=$DATA_IP
DB_PORT=5432
DB_USERNAME=votingapp
DB_NAME=voting
REDIS_HOST=$DATA_IP
REDIS_PORT=6379
VOTING_MODE=every-click
ENV

chown root:votingapp-worker /etc/votingapp-worker.env
chmod 640 /etc/votingapp-worker.env
REMOTE

    "${SCP[@]}" "$DB_PASSWORD_FILE" votingapp-worker:/tmp/votingapp-db-password

    "${SSH[@]}" votingapp-worker 'sudo bash -s' <<'REMOTE'
set -euo pipefail
install -o root -g votingapp-worker -m 640 \
    /tmp/votingapp-db-password /etc/votingapp-worker-password
rm -f /tmp/votingapp-db-password
sed -i '/^DB_PASSWORD=/d' /etc/votingapp-worker.env
printf 'DB_PASSWORD=%s\n' "$(cat /etc/votingapp-worker-password)" >> /etc/votingapp-worker.env
rm -f /etc/votingapp-worker-password

cat > /etc/systemd/system/votingapp-worker.service <<'UNIT'
[Unit]
Description=Voting App Worker
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=votingapp-worker
Group=votingapp-worker
WorkingDirectory=/opt/votingapp-worker
EnvironmentFile=/etc/votingapp-worker.env
ExecStart=/usr/bin/dotnet /opt/votingapp-worker/Worker.dll
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT

systemctl daemon-reload
systemctl enable votingapp-worker
systemctl restart votingapp-worker
systemctl is-active --quiet votingapp-worker
echo "Worker service is active."
REMOTE

    echo "Worker tier deployment completed."
}

configure_web() {
    echo "=== Deploying Web tier ==="

    "${SSH[@]}" votingapp-web 'mkdir -p /tmp/votingapp-vote /tmp/votingapp-result'

    "${SCP[@]}" -r "$ROOT/app/vote/." votingapp-web:/tmp/votingapp-vote/
    "${SCP[@]}" -r "$ROOT/app/result/." votingapp-web:/tmp/votingapp-result/

    "${SSH[@]}" votingapp-web "sudo bash -s -- '$DATA_IP'" <<'REMOTE'
set -euo pipefail
DATA_IP="$1"

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y python3 python3-venv python3-pip nodejs npm

id votingapp-vote >/dev/null 2>&1 || \
    useradd --system --home /opt/votingapp-vote --shell /usr/sbin/nologin votingapp-vote
id votingapp-result >/dev/null 2>&1 || \
    useradd --system --home /opt/votingapp-result --shell /usr/sbin/nologin votingapp-result

mkdir -p /opt/votingapp-vote /opt/votingapp-result
cp -a /tmp/votingapp-vote/. /opt/votingapp-vote/
cp -a /tmp/votingapp-result/. /opt/votingapp-result/
rm -rf /tmp/votingapp-vote /tmp/votingapp-result

python3 -m venv /opt/votingapp-vote/venv
/opt/votingapp-vote/venv/bin/pip install --upgrade pip
/opt/votingapp-vote/venv/bin/pip install -r /opt/votingapp-vote/requirements.txt

cd /opt/votingapp-result
npm ci --omit=dev

chown -R root:votingapp-vote /opt/votingapp-vote
chown -R root:votingapp-result /opt/votingapp-result
chmod -R u=rwX,g=rX,o= /opt/votingapp-vote /opt/votingapp-result

cat > /etc/votingapp-vote.env <<ENV
OPTION_A=Cats
OPTION_B=Dogs
VOTING_MODE=every-click
REDIS_HOST=$DATA_IP
REDIS_PORT=6379
PORT=80
ENV

chown root:votingapp-vote /etc/votingapp-vote.env
chmod 640 /etc/votingapp-vote.env

cat > /etc/systemd/system/votingapp-vote.service <<'UNIT'
[Unit]
Description=Voting App Vote Service
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=votingapp-vote
Group=votingapp-vote
WorkingDirectory=/opt/votingapp-vote
EnvironmentFile=/etc/votingapp-vote.env
ExecStart=/opt/votingapp-vote/venv/bin/gunicorn --workers 2 --bind 0.0.0.0:80 app:app
Restart=on-failure
RestartSec=5
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE

[Install]
WantedBy=multi-user.target
UNIT

cat > /etc/votingapp-result.env <<ENV
PORT=8080
PG_HOST=$DATA_IP
PG_PORT=5432
PG_USER=votingapp
PG_DATABASE=voting
ENV

chown root:votingapp-result /etc/votingapp-result.env
chmod 640 /etc/votingapp-result.env
REMOTE

    "${SCP[@]}" "$DB_PASSWORD_FILE" votingapp-web:/tmp/votingapp-db-password

    "${SSH[@]}" votingapp-web 'sudo bash -s' <<'REMOTE'
set -euo pipefail
install -o root -g votingapp-result -m 640 \
    /tmp/votingapp-db-password /etc/votingapp-result-password
rm -f /tmp/votingapp-db-password
printf 'PG_PASSWORD=%s\n' "$(cat /etc/votingapp-result-password)" >> /etc/votingapp-result.env
rm -f /etc/votingapp-result-password

cat > /etc/systemd/system/votingapp-result.service <<'UNIT'
[Unit]
Description=Voting App Result Service
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=votingapp-result
Group=votingapp-result
WorkingDirectory=/opt/votingapp-result
EnvironmentFile=/etc/votingapp-result.env
ExecStart=/usr/bin/node /opt/votingapp-result/server.js
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT

systemctl daemon-reload
systemctl enable votingapp-vote votingapp-result
systemctl restart votingapp-vote votingapp-result
systemctl is-active --quiet votingapp-vote
systemctl is-active --quiet votingapp-result
echo "Vote and Result services are active."
REMOTE

    echo "Web tier deployment completed."
}

check_worker_health() {
    echo "=== Checking Worker tier health ==="
    "${SSH[@]}" votingapp-worker \
        'sudo systemctl is-active --quiet votingapp-worker'
    echo "Worker health check passed."
}

check_web_health() {
    echo "=== Checking Web tier health ==="

    for attempt in {1..30}; do
        if curl --fail --silent "$VOTE_URL" >/dev/null &&
           curl --fail --silent "$RESULT_URL" >/dev/null; then
            echo "Vote and Result health checks passed."
            return 0
        fi
        echo "Waiting for Web services ($attempt/30)..."
        sleep 5
    done

    echo "ERROR: Web health checks failed." >&2
    return 1
}

main() {
    configure_data
    configure_database
    check_data_health

    configure_worker
    check_worker_health

    configure_web
    check_web_health

    echo "Deployment completed successfully."
    echo "Vote:   $VOTE_URL"
    echo "Result: $RESULT_URL"
}

main "$@"
