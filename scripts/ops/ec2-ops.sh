#!/bin/bash
# Macから、EC2上のアプリを確認・再起動する（Session Manager の send-command を使う。22番は開けない）。
#
# 使い方（リポジトリのルートで）:
#   bash scripts/ops/ec2-ops.sh status        # サービス・ポート・DB接続・cloud-init・メモリ/ディスクを確認する
#   bash scripts/ops/ec2-ops.sh logs          # バックエンドのログの末尾100行とnginxのエラーログの末尾20行
#   bash scripts/ops/ec2-ops.sh restart       # バックエンドを再起動し、起動（health UP）を待ってから status と同じ確認をする
# アプリの配置はこのスクリプトでは行わない（bash scripts/deploy/deploy.sh を使う）。
#
# 前提: プロファイル taskmanager でログイン済み、infra/terraform で apply 済み、jq がある。
# 安全のため:
# - 引数はサブコマンド1つだけ。EC2で実行する内容はサブコマンドごとの固定文で、引数の文字列をEC2へ送らない。
# - DBのパスワードを扱わない。環境変数を表示するコマンド（env、/proc/*/environ など）は使わない。
# - send-command の実行内容と出力は SSM のコマンド履歴に残る。ログにはクライアントのIPやURLが含まれる。
# - このファイルは確認なしで実行できる設定になっているため、変更はこうくんの確認後に行う（CLAUDE.md）。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PROFILE="taskmanager"

usage() {
  sed -n '4,8p' "$0" | sed 's/^# \{0,1\}//' >&2
  exit 2
}

# 引数はAWSに接続する前に確かめる（サブコマンド1つだけ）
[ $# -eq 1 ] || usage
SUB="$1"
case "$SUB" in
  status | logs | restart) ;;
  *) usage ;;
esac

for cmd in aws terraform jq; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "${cmd} が見つかりません。" >&2; exit 1; }
done

# terraform output の値（秘密ではない値だけ）を取り出す。destroy 済みなどで取れなければ止める
tf_out() { terraform -chdir="${ROOT}/infra/terraform" output -no-color "$1" 2>/dev/null | tr -d '"' || true; }
INSTANCE_ID="$(tf_out instance_id)"
REGION="$(tf_out region)"
TF_ACCOUNT="$(tf_out account_id)"
case "$INSTANCE_ID" in
  i-*) ;;
  *) echo "EC2のインスタンスIDを取得できません（destroy 済みか、apply していない）。" >&2; exit 1 ;;
esac
AWS_ARGS=(--profile "$PROFILE" --region "$REGION")

# 想定したアカウントに接続しているか
ACCOUNT="$(aws sts get-caller-identity "${AWS_ARGS[@]}" --query Account --output text)"
if [ "$ACCOUNT" != "$TF_ACCOUNT" ]; then
  echo "接続中のアカウントが terraform の state と一致しません。プロファイル ${PROFILE} を確認してください。" >&2
  exit 1
fi

# Session Manager で接続できる状態か
PING="$(aws ssm describe-instance-information "${AWS_ARGS[@]}" \
  --filters "Key=InstanceIds,Values=${INSTANCE_ID}" \
  --query 'InstanceInformationList[0].PingStatus' --output text)"
if [ "$PING" != "Online" ]; then
  echo "${INSTANCE_ID} に Session Manager で接続できません（PingStatus: ${PING}）。起動直後なら数分待ってください。" >&2
  exit 1
fi

# EC2で固定のシェルスクリプトを実行し、終わるまで待って結果を表示する
run_remote() {
  local comment="$1" script="$2" wait_max="$3"
  local params cid status="" waited=0 out
  params="$(jq -n --arg c "$script" --arg t "$wait_max" '{commands: [$c], executionTimeout: [$t]}')"
  cid="$(aws ssm send-command "${AWS_ARGS[@]}" \
    --instance-ids "$INSTANCE_ID" \
    --document-name AWS-RunShellScript \
    --comment "taskmanager ec2-ops ${comment}" \
    --timeout-seconds 60 \
    --parameters "$params" \
    --query Command.CommandId --output text)"
  echo "== ${comment}（${INSTANCE_ID}、CommandId: ${cid}）"

  while :; do
    sleep 3
    waited=$((waited + 3))
    status="$(aws ssm get-command-invocation "${AWS_ARGS[@]}" --command-id "$cid" --instance-id "$INSTANCE_ID" \
      --query Status --output text 2>/dev/null || echo "NotYet")"
    case "$status" in
      Pending | InProgress | Delayed | NotYet) ;;
      *) break ;;
    esac
    if [ "$waited" -ge $((wait_max + 30)) ]; then
      echo "${waited}秒待っても終わりません。EC2側では続いている可能性があります（CommandId: ${cid}）。" >&2
      exit 1
    fi
  done

  out="$(aws ssm get-command-invocation "${AWS_ARGS[@]}" --command-id "$cid" --instance-id "$INSTANCE_ID" --output json)"
  printf '%s\n' "$out" | jq -r '.StandardOutputContent'
  printf '%s\n' "$out" | jq -r '.StandardErrorContent | select(length > 0) | "--- エラー出力 ---\n" + .' >&2
  if printf '%s\n' "$out" | jq -e '.StandardOutputContent | length >= 24000' >/dev/null; then
    echo "（出力が長いため途中で切れています。行数を減らしてください）" >&2
  fi
  if [ "$status" != "Success" ]; then
    echo "結果: ${status}" >&2
    exit 1
  fi
}

# status の確認内容（restart の後にも使う）
STATUS_SCRIPT="$(cat <<'EOF'
echo "--- サービス（active なら動いている）"
for s in nginx taskmanager; do printf '%-12s %s\n' "$s" "$(systemctl is-active "$s")"; done
echo "--- 待ち受けポート（80: nginx、127.0.0.1:8080: バックエンド）"
ss -ltn | awk 'NR==1 || $4 ~ /:(80|8080)$/'
echo "--- nginxの設定"
sudo nginx -t 2>&1 | tail -n 1
echo "--- バックエンドのhealth（UP はDB接続を含めて正常）"
curl -sS -m 5 http://127.0.0.1:8080/actuator/health || echo "応答なし"
echo
echo "--- 画面（nginx経由）"
curl -s -o /dev/null -m 5 -w "http://127.0.0.1/ -> %{http_code}\n" http://127.0.0.1/ || echo "応答なし"
echo "--- DBへのTCP到達（補助。認証はhealthで確認する）"
DB_HOST="$(sudo sed -n 's/^DB_HOST=//p' /etc/taskmanager/app.env 2>/dev/null)"
if [ -z "$DB_HOST" ]; then
  echo "未配置（/etc/taskmanager/app.env がない）"
elif timeout 5 bash -c "</dev/tcp/${DB_HOST}/5432" 2>/dev/null; then
  echo "5432 に到達できる"
else
  echo "5432 に到達できない"
fi
echo "--- cloud-init（初回起動の処理）"
cloud-init status 2>&1 | tail -n 1
echo "--- メモリ・ディスク・稼働時間"
free -m
df -h /
uptime
EOF
)"

case "$SUB" in
  status)
    run_remote status "$STATUS_SCRIPT" 60
    ;;
  logs)
    run_remote logs "$(cat <<'EOF'
echo "--- バックエンド（journalctl -u taskmanager、末尾 100 行）"
sudo journalctl -u taskmanager -n 100 --no-pager -o short-iso
echo "--- nginx のエラーログ（末尾 20 行）"
sudo tail -n 20 /var/log/nginx/error.log 2>/dev/null || echo "なし"
EOF
)" 60
    ;;
  restart)
    RESTART_SCRIPT="$(cat <<'EOF'
sudo systemctl restart taskmanager
echo "再起動しました。起動を待っています..."
up=0
for _ in $(seq 1 36); do
  if curl -fsS -m 5 http://127.0.0.1:8080/actuator/health 2>/dev/null | grep -q '"UP"'; then
    up=1
    break
  fi
  sleep 5
done
EOF
)"
    RESTART_RESULT="$(cat <<'EOF'
if [ "$up" -ne 1 ]; then
  echo "180秒待っても起動しませんでした。logs で確認してください。" >&2
  exit 1
fi
EOF
)"
    run_remote restart "${RESTART_SCRIPT}
${STATUS_SCRIPT}
${RESTART_RESULT}" 300
    ;;
esac
