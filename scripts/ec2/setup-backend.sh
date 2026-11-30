#!/bin/bash
# EC2（Amazon Linux 2023）でバックエンド（Spring Boot のjar）を常駐させる。
# scripts/deploy/deploy.sh から呼ばれる。手動で使う場合（EC2上で）:
#   sudo bash setup-backend.sh <jarのパス> <DBのホスト名> <DBシークレットのARN> <リージョン>
# 何度実行しても同じ結果になる（jarを置き換えて再起動する）。
#
# - 専用ユーザー taskmanager で動かし、127.0.0.1:8080 で待ち受ける（外には開けない）
# - DBのパスワードは起動のたびに Secrets Manager から取得し、環境変数でだけ渡す
#   （ファイル・ログ・コマンドの引数には書かない）
# - メモリ1GBのt3.microで動かすため、スワップ（1GB）がなければ作る
set -euo pipefail

JAR_SRC="${1:?jarのパスを指定してください}"
DB_HOST="${2:?DBのホスト名を指定してください}"
DB_SECRET_ARN="${3:?DBシークレットのARNを指定してください}"
REGION="${4:?リージョンを指定してください}"

APP_DIR="/opt/taskmanager"
STATE_DIR="/var/lib/taskmanager"
CONF_DIR="/etc/taskmanager"
UNIT="/etc/systemd/system/taskmanager.service"

if [ "$(id -u)" -ne 0 ]; then
  echo "root権限が必要です。sudo を付けて実行してください。" >&2
  exit 1
fi
for cmd in java aws python3 curl; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "${cmd} が見つかりません。" >&2; exit 1; }
done
if [ ! -f "$JAR_SRC" ]; then
  echo "${JAR_SRC} がありません。" >&2
  exit 1
fi

# 1. スワップ（なければ1GB作る）
if [ "$(swapon --show --noheadings | wc -l)" -eq 0 ]; then
  if [ ! -f /swapfile ]; then
    dd if=/dev/zero of=/swapfile bs=1M count=1024 status=none
    chmod 600 /swapfile
    mkswap /swapfile >/dev/null
  fi
  swapon /swapfile
  grep -q '^/swapfile ' /etc/fstab || echo '/swapfile none swap defaults 0 0' >> /etc/fstab
  echo "スワップを有効にしました。"
fi

# 2. 専用ユーザーと置き場所
id taskmanager >/dev/null 2>&1 || useradd --system --home-dir "$STATE_DIR" --shell /sbin/nologin taskmanager
install -d -o root -g root -m 0755 "$APP_DIR"
install -d -o taskmanager -g taskmanager -m 0750 "$STATE_DIR"
install -d -o root -g taskmanager -m 0750 "$CONF_DIR"

# 3. 接続先（秘密ではない値だけ）
cat > "${CONF_DIR}/app.env" <<EOF
DB_HOST=${DB_HOST}
DB_PORT=5432
POSTGRES_DB=taskmanager
POSTGRES_USER=taskmanager
DB_SECRET_ARN=${DB_SECRET_ARN}
AWS_REGION=${REGION}
EOF
chown root:taskmanager "${CONF_DIR}/app.env"
chmod 0640 "${CONF_DIR}/app.env"

# 4. 起動用スクリプト。パスワードは標準入力経由で取り出し、環境変数でだけ渡す
cat > "${APP_DIR}/start.sh" <<'EOF'
#!/bin/bash
set -euo pipefail
SECRET="$(aws secretsmanager get-secret-value --region "$AWS_REGION" --secret-id "$DB_SECRET_ARN" --query SecretString --output text)"
POSTGRES_PASSWORD="$(printf '%s' "$SECRET" | python3 -c 'import json,sys; print(json.load(sys.stdin)["password"])')"
unset SECRET
export POSTGRES_PASSWORD
exec java -Xms128m -Xmx384m -XX:MaxMetaspaceSize=128m -Xss512k -jar /opt/taskmanager/app.jar
EOF
chown root:root "${APP_DIR}/start.sh"
chmod 0755 "${APP_DIR}/start.sh"

# 5. jarを置く
install -o root -g root -m 0644 "$JAR_SRC" "${APP_DIR}/app.jar"

# 6. systemd
cat > "$UNIT" <<'EOF'
[Unit]
Description=TaskManager backend (Spring Boot)
After=network-online.target
Wants=network-online.target

[Service]
User=taskmanager
Group=taskmanager
EnvironmentFile=/etc/taskmanager/app.env
Environment=HOME=/var/lib/taskmanager
WorkingDirectory=/var/lib/taskmanager
ExecStart=/opt/taskmanager/start.sh
Restart=on-failure
RestartSec=10
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
ReadWritePaths=/var/lib/taskmanager

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable taskmanager >/dev/null
systemctl restart taskmanager

# 7. 起動を待つ（t3.microでは1〜2分かかることがある）
echo "起動を待っています..."
for _ in $(seq 1 36); do
  if curl -fsS http://127.0.0.1:8080/actuator/health 2>/dev/null | grep -q '"UP"'; then
    echo "--- 確認 ---"
    systemctl is-active taskmanager
    curl -sS http://127.0.0.1:8080/actuator/health; echo
    exit 0
  fi
  sleep 5
done
echo "180秒待っても起動しませんでした。journalctl -u taskmanager で確認してください。" >&2
systemctl status taskmanager --no-pager | head -5 >&2 || true
exit 1
