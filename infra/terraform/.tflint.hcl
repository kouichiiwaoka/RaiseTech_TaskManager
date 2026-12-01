# tflint（Terraformの書き方の誤り・AWS固有の誤りを見つけるLint）の設定。
# 使い方は .claude/skills/check-terraform-quality/SKILL.md、導入は 運用/AWSデプロイ手順.md の 3-3。

config {
  # 子モジュールは使っていないため、ローカルの .tf だけを検査する
  call_module_type = "none"
}

# Terraform言語の推奨ルール（未使用の変数、型の未指定、非推奨の書き方など）。tflint本体に同梱
plugin "terraform" {
  enabled = true
  preset  = "recommended"
}

# AWS固有のルール（存在しないインスタンスタイプ、古い世代の指定など）。
# 最新版 0.50.0（2026-10-23 公開、2026-12-02 確認）。版を上げたら tflint --init を実行し直す
plugin "aws" {
  enabled = true
  version = "0.50.0"
  source  = "github.com/terraform-linters/tflint-ruleset-aws"
}
