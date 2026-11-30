#!/bin/bash
# EC2（Amazon Linux 2023）で画面（React）を配信できるようにする。
#
# Reactはサーバーにインストールしない。Macで `cd frontend && npm run build` を実行して
# できた dist/ （HTML・JS・CSSの静的ファイル）をEC2へ送り、nginxで配信する。
#   - 80番で画面を返す（画面内のURLに直接アクセスしても index.html を返す）
#   - /api/ で始まる通信は、同じサーバーのバックエンド（127.0.0.1:8080）へ転送する
#
# 使い方（Session ManagerでEC2に入ってから）:
#   sudo bash install-frontend.sh             # nginxの準備だけ
#   sudo bash install-frontend.sh ./dist      # 準備して、dist/ の中身を配置する
# 何度実行しても同じ結果になる。
set -euo pipefail

WEB_ROOT="/usr/share/nginx/taskmanager"
NGINX_CONF="/etc/nginx/nginx.conf"
SITE_CONF="/etc/nginx/conf.d/taskmanager.conf"
DIST_DIR="${1:-}"

if [ "$(id -u)" -ne 0 ]; then
  echo "root権限が必要です。sudo を付けて実行してください。" >&2
  exit 1
fi

# 1. nginxを入れる（EC2作成時のuser_dataで導入済みなら何もしない）
if ! rpm -q nginx >/dev/null 2>&1; then
  dnf install -y nginx
fi

# 2. nginx.conf を書き直す。
#    既定の nginx.conf には80番の既定のserver（ウェルカムページ）があり、
#    そのままだと本アプリの設定より優先されるため、それを除いた内容にする。
#    元のファイルは消さずに .bak として1回だけ退避する。
if [ ! -e "${NGINX_CONF}.bak" ]; then
  cp -a "$NGINX_CONF" "${NGINX_CONF}.bak"
fi
cat > "$NGINX_CONF" <<'EOF'
user nginx;
worker_processes auto;
error_log /var/log/nginx/error.log notice;
pid /run/nginx.pid;

include /usr/share/nginx/modules/*.conf;

events {
    worker_connections 1024;
}

http {
    log_format main '$remote_addr - $remote_user [$time_local] "$request" '
                    '$status $body_bytes_sent "$http_referer" '
                    '"$http_user_agent" "$http_x_forwarded_for"';
    access_log /var/log/nginx/access.log main;

    sendfile on;
    tcp_nopush on;
    keepalive_timeout 65;
    types_hash_max_size 4096;
    server_tokens off;

    include /etc/nginx/mime.types;
    default_type application/octet-stream;

    include /etc/nginx/conf.d/*.conf;
}
EOF

# 3. 本アプリの設定
cat > "$SITE_CONF" <<EOF
server {
    listen 80 default_server;
    listen [::]:80 default_server;
    server_name _;

    root ${WEB_ROOT};
    index index.html;

    # 画面。存在しないパスは index.html を返す
    location / {
        try_files \$uri \$uri/ /index.html;
    }

    # API。/api/... のパスをそのままバックエンドへ渡す（proxy_passにURIを付けない）
    location /api/ {
        proxy_pass http://127.0.0.1:8080;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
}
EOF

# 4. 配置先を作り、指定があれば dist/ の中身をコピーする
mkdir -p "$WEB_ROOT"
if [ -n "$DIST_DIR" ]; then
  if [ ! -f "${DIST_DIR}/index.html" ]; then
    echo "${DIST_DIR} に index.html がありません。frontend の dist/ を指定してください。" >&2
    exit 1
  fi
  cp -a "${DIST_DIR}/." "$WEB_ROOT/"
  chown -R root:root "$WEB_ROOT"
  chmod -R a+rX "$WEB_ROOT"
  echo "画面のファイルを ${WEB_ROOT} に配置しました。"
fi

# 5. SELinuxが有効（Enforcing）だと、nginxから8080への転送が拒否される（502になる）
if command -v getenforce >/dev/null 2>&1 && [ "$(getenforce)" = "Enforcing" ]; then
  setsebool -P httpd_can_network_connect 1
  echo "SELinux: nginxからバックエンドへの接続を許可しました。"
fi

# 6. 設定を確認してから反映する
nginx -t
systemctl enable nginx
if systemctl is-active --quiet nginx; then
  systemctl reload nginx
else
  systemctl start nginx
fi

echo "--- 確認 ---"
systemctl is-active nginx
curl -s -o /dev/null -w "http://127.0.0.1/ -> %{http_code}\n" http://127.0.0.1/ || true
