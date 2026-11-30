#!/bin/bash
# EC2（Amazon Linux 2023）にJava（Amazon Corretto 25）を入れる。
# バックエンド（Spring Boot、backend/build.gradle で Java 25 を指定）を動かすために使う。
#
# EC2作成時は user_data（scripts/ec2/user-data.sh.tftpl）から自動で実行され、
# EC2上の /usr/local/sbin/install-java.sh に置かれる。
#
# 手動で使う場合（Session ManagerでEC2に入ってから）:
#   sudo bash /usr/local/sbin/install-java.sh
# 何度実行しても同じ結果になる（入っていれば入れ直さない）。
set -euo pipefail

PACKAGE="java-25-amazon-corretto-headless"

if [ "$(id -u)" -ne 0 ]; then
  echo "root権限が必要です。sudo を付けて実行してください。" >&2
  exit 1
fi

if rpm -q "$PACKAGE" >/dev/null 2>&1; then
  echo "${PACKAGE} は導入済みです。"
else
  if ! dnf list --available "$PACKAGE" >/dev/null 2>&1; then
    echo "リポジトリに ${PACKAGE} が見つかりません。" >&2
    echo "dnf list 'java-*-amazon-corretto*' で利用できる版を確認してください。" >&2
    exit 1
  fi
  dnf install -y "$PACKAGE"
fi

echo "--- 確認 ---"
java -version
