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
# コミット済みのコードだけを配置する（未コミットの変更があれば止まる）。配置したコミットIDは
# EC2の /opt/taskmanager/deployed.txt に記録する。このファイルは確認なしで実行できる設定のため、
# 変更はオーナーの確認後に行う（CLAUDE.md）。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PROFILE="taskmanager"
KEY="${HOME}/.ssh/taskmanager_ec2"
REMOTE_DIR="/tmp/taskmanager-deploy"

for cmd in aws session-manager-plugin terraform npm ssh scp; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "${cmd} が見つかりません。" >&2; exit 1; }
done
[ -f "$KEY" ] || { echo "${KEY} がありません。" >&2; exit 1; }

# --- 0. コミット済みのコードだけを配置する ---
# ビルド・配置に関わるパスに未コミットの変更（ステージ済み・未追跡を含む）があれば止める。
# Git管理外の .env 系（Viteがビルド時に読む）が frontend・backend にある場合も止める。
check_clean() {
  local dirty envs
  dirty="$(git -C "$ROOT" status --porcelain -- backend frontend scripts infra/terraform .gitattributes)"
  envs="$(git -C "$ROOT" ls-files --others --ignored --exclude-standard --directory -- frontend backend \
    | grep -E '(^|/)\.env' || true)"
  if [ -n "$dirty" ] || [ -n "$envs" ]; then
    echo "未コミットの変更、またはGit管理外の .env 系ファイルがあるため配置しません（$1）:" >&2
    printf '%s\n' "$dirty" "$envs" | sed '/^$/d' >&2
    exit 1
  fi
}
check_clean "ビルド前"
COMMIT="$(git -C "$ROOT" rev-parse HEAD)"
BRANCH="$(git -C "$ROOT" rev-parse --abbrev-ref HEAD)"
[ "$BRANCH" = "HEAD" ] && BRANCH="detached"
# EC2へ送る文字列に入れるため、使える文字を限る
[[ "$COMMIT" =~ ^[0-9a-f]{40}$ ]] || { echo "コミットIDを取得できません。" >&2; exit 1; }
[[ "$BRANCH" =~ ^[A-Za-z0-9._/-]+$ ]] || { echo "ブランチ名に使えない文字があります: ${BRANCH}" >&2; exit 1; }
echo "配置するコード: ${COMMIT}（${BRANCH}）"
if [ -z "$(git -C "$ROOT" branch -r --contains "$COMMIT" 2>/dev/null)" ]; then
  echo "注意: このコミットはまだpushされていません（後から追えるよう、pushを勧めます）。" >&2
fi

# terraform output の値（秘密ではない値だけ）を引用符を外して取り出す
tf_out() { terraform -chdir="${ROOT}/infra/terraform" output "$1" | tr -d '"'; }
INSTANCE_ID="$(tf_out instance_id)"
DB_HOST="$(tf_out db_endpoint)"
DB_SECRET_ARN="$(tf_out db_secret_arn)"
REGION="$(tf_out region)"
case "$INSTANCE_ID" in
  i-*) ;;
  *) echo "EC2のインスタンスIDを取得できません（destroy 済みか、apply していない）。" >&2; exit 1 ;;
esac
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

# ビルド中に変更されていないか、もう一度確かめる（記録するコミットIDと配置する物を一致させる）
check_clean "ビルド後"
[ "$(git -C "$ROOT" rev-parse HEAD)" = "$COMMIT" ] || { echo "ビルド中にコミットが変わったため配置しません。" >&2; exit 1; }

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

# --- 4. 配置したコミットをEC2に記録する（失敗しても配置は完了している） ---
if ssh "${SSH_OPTS[@]}" "$TARGET" "set -e
  printf '%s\n' 'commit=${COMMIT}' 'branch=${BRANCH}' \"deployed_at=\$(date -u +%Y-%m-%dT%H:%M:%SZ)\" \
    | sudo tee /opt/taskmanager/deployed.txt.tmp >/dev/null
  sudo chmod 0644 /opt/taskmanager/deployed.txt.tmp
  sudo mv /opt/taskmanager/deployed.txt.tmp /opt/taskmanager/deployed.txt"; then
  echo "配置したコミットを /opt/taskmanager/deployed.txt に記録しました。"
else
  echo "注意: 配置は完了しましたが、コミットIDの記録に失敗しました。" >&2
fi

echo "完了: http://$(tf_out public_ip)/（${COMMIT:0:7}、${BRANCH}）"
