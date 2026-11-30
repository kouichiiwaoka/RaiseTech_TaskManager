#!/bin/bash
# Macから、EC2へアプリ（画面とサーバー）を配置する。
# 1. Macで jar（backend）と dist/（frontend）を作る
# 2. SSHをSession Managerの中に通して、scpでEC2へ送る（22番は開けない）
# 3. EC2で setup-backend.sh（jarの常駐）と install-frontend.sh（画面の配置）を実行する
#
# 前提: session-manager-plugin、~/.ssh/taskmanager_ec2（鍵）、プロファイル taskmanager でログイン済み、
#       infra/terraform で apply 済み。
# 使い方（リポジトリのルートで）: bash scripts/deploy/deploy.sh
# テストはここでは実行しない（backendのテストはローカルのDBが必要なため、事前に別途実行する）。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PROFILE="taskmanager"
KEY="${HOME}/.ssh/taskmanager_ec2"
REMOTE_DIR="/tmp/taskmanager-deploy"

for cmd in aws session-manager-plugin terraform npm ssh scp; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "${cmd} が見つかりません。" >&2; exit 1; }
done
[ -f "$KEY" ] || { echo "${KEY} がありません。" >&2; exit 1; }

# terraform output の値（秘密ではない値だけ）を引用符を外して取り出す
tf_out() { terraform -chdir="${ROOT}/infra/terraform" output "$1" | tr -d '"'; }
INSTANCE_ID="$(tf_out instance_id)"
DB_HOST="$(tf_out db_endpoint)"
DB_SECRET_ARN="$(tf_out db_secret_arn)"
REGION="$(tf_out region)"
echo "配置先: ${INSTANCE_ID}（${REGION}）"

# --- 1. ビルド ---
echo "== backend をビルド"
(
  cd "${ROOT}/backend"
  export JAVA_HOME="${ROOT}/backend/.local/jdk-25.0.5+8/Contents/Home"
  export PATH="${JAVA_HOME}/bin:${PATH}"
  GRADLE_USER_HOME=/private/tmp/taskmanager-gradle ./gradlew -q bootJar
)
JARS=()
for f in "${ROOT}"/backend/build/libs/*.jar; do
  case "$f" in *-plain.jar) ;; *) JARS+=("$f") ;; esac
done
[ "${#JARS[@]}" -eq 1 ] || { echo "bootJarのjarを1つに絞れません: ${JARS[*]:-なし}" >&2; exit 1; }
JAR="${JARS[0]}"

echo "== frontend をビルド"
(
  cd "${ROOT}/frontend"
  [ -d node_modules ] || npm ci
  npm run build
)
DIST_TGZ="$(mktemp -t taskmanager-dist).tgz"
# Mac独自の付加情報（拡張属性）を入れない。入れるとEC2側のtarが警告を出す
COPYFILE_DISABLE=1 tar --no-xattrs -czf "$DIST_TGZ" -C "${ROOT}/frontend/dist" .

# --- 2. 送る ---
SSH_OPTS=(
  -i "$KEY"
  -o "ProxyCommand=aws ssm start-session --target %h --document-name AWS-StartSSHSession --parameters portNumber=%p --profile ${PROFILE} --region ${REGION}"
  -o "UserKnownHostsFile=${HOME}/.ssh/taskmanager_known_hosts"
  -o StrictHostKeyChecking=accept-new
  -o ConnectTimeout=60
)
TARGET="ec2-user@${INSTANCE_ID}"

echo "== EC2の準備完了（cloud-init）を待つ"
ssh "${SSH_OPTS[@]}" "$TARGET" "cloud-init status --wait >/dev/null; mkdir -p ${REMOTE_DIR}"

echo "== scpで送る"
scp "${SSH_OPTS[@]}" "$JAR" "${TARGET}:${REMOTE_DIR}/app.jar"
scp "${SSH_OPTS[@]}" "$DIST_TGZ" "${TARGET}:${REMOTE_DIR}/dist.tgz"
scp "${SSH_OPTS[@]}" "${ROOT}/scripts/ec2/setup-backend.sh" "${ROOT}/scripts/ec2/install-frontend.sh" "${TARGET}:${REMOTE_DIR}/"

# --- 3. EC2で配置する ---
echo "== EC2で配置する"
ssh "${SSH_OPTS[@]}" "$TARGET" "set -e
  cd ${REMOTE_DIR}
  D=dist-\$(date +%Y%m%d%H%M%S)
  mkdir \"\$D\" && tar -xzf dist.tgz -C \"\$D\"
  sudo bash setup-backend.sh ${REMOTE_DIR}/app.jar '${DB_HOST}' '${DB_SECRET_ARN}' '${REGION}'
  sudo bash install-frontend.sh \"${REMOTE_DIR}/\$D\""

echo "完了: http://$(tf_out public_ip)/"
