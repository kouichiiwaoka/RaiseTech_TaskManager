---
name: check-terraform-quality
description: RaiseTech_TaskManagerのinfra/terraform/、またはEC2へ渡すscripts/ec2/・scripts/deploy/を変更したとき、apply前に書式・文法・差分・Lint・セキュリティ・運用面を同じ基準で確認し、必要な時だけapply後の実機確認を行う。他プロジェクトやアプリ本体だけの変更には適用しない。
---

# Terraformの品質チェック

リポジトリルートの `CLAUDE.md`（特に「AWSへのデプロイ」）と [AWSデプロイ手順](../../../運用/AWSデプロイ手順.md) を先に読む。用語・費用・実機確認の手順の正本は手順書で、本書はチェックの順序と合否の基準を決める。

## 役割分担

- `review-feature-quality` が機能全体を見るとき、Terraform領域の静的検査と運用面の確認は本スキルで行い、その結果を引用する。同じ検査を重ねて実行しない。
- `plan-and-run-tests` はアプリのテストを扱う。Terraformの変更に伴う確認項目は本スキルの結果を参照する。
- 本スキルが確認しないもの: シェルスクリプト（`scripts/ec2/`・`scripts/deploy/`、`user-data.sh.tftpl` の中身）の正しさ、アプリの動作、実際の料金。スクリプトは⑧の実機確認か、別の検査で確認する。

## 秘密情報の扱い（全工程で守る）

- `*.tfstate`・`terraform.tfvars`・`tfplan` を `cat` などで表示しない。`terraform show`（plan・stateの表示）、`terraform output -raw` / `-json`、`terraform state pull`、`terraform console` を使わない。
- `terraform plan` に `-out` を付けない。計画ファイルには秘密の値が平文で入ることがある。
- tflint と Terraform は `terraform.tfvars` を自動で読み込む。Trivy の結果はファイルに保存し、ID・重要度・リソース・ファイルと行・題名だけを報告する。ツールの出力全文を Issue・PR に貼らない。

## チェックの順序

作業場所は `infra/terraform/`。前の段で失敗したら、原因を直すか報告するまで次へ進まない（①の失敗は②〜⑤と並行して報告してよい）。

| No | 内容 | コマンド | 合格の基準 |
|---|---|---|---|
| ① | 書式 | `terraform fmt -check -diff` | 差分なし。差分が出たら `terraform fmt` で整え、差分を報告する |
| ② | 文法 | `terraform validate` | `Success!` |
| ③ | 差分 | `aws sts get-caller-identity --profile taskmanager` で想定したアカウントか確かめてから `terraform plan` | エラーなし。作成・変更・削除・置き換え（`-/+`）の件数と対象を報告する。置き換えと削除は消えるデータ（DBの中身、EC2内のファイル、パブリックIPなど）を書く。今回の変更から想定できない置き換え・削除があれば不合格 |
| ④ | Lint | 初回と版の変更時だけ `tflint --init`。毎回 `tflint --format compact` | 指摘0件、または全件に採否を記録済み |
| ⑤ | セキュリティ | `trivy config --skip-dirs .terraform --skip-files tfplan --format json --output <スクラッチ領域>/trivy.json .` | CRITICAL・HIGH は全件、MEDIUM 以下は一覧にして採否を記録済み |
| ⑦ | 運用チェックリスト | 下の表 | 全項目に「問題なし」か指摘を記録済み |
| ⑧ | apply後の実機確認 | 下の表 | 実施した場合は全項目の結果、しなかった場合は理由を記録済み |

（⑥費用の自動試算〈Infracost〉は外部への登録が必要なため対象外。費用は手順書の目安で報告する。）

- destroy 済みの環境では、③は全件が作成になる。この場合の合格基準は、エラーなし・変更0・削除0・置き換え0で、作成の件数と、それがtfの定義と一致していることとする。
- ③は `~/.ssh/taskmanager_ec2.pub` が必要。無い場合は失敗理由を報告し、鍵を作るかはこうくんに任せる。
- `tflint --init` と Trivy の初回実行（チェック定義の取得）は、インターネットからのダウンロードを伴う。実行前に、何を取りに行くかをこうくんに伝える。
- `apply` は本スキルの範囲外。CLAUDE.md の手順（planの内容と月額費用の報告）に従う。

## 指摘の採否の記録

1件ずつ「直す」「受け入れる」「保留」のどれかに決める。.tf を直すか、ignore を書くかは、こうくんに相談してから行う。

- 直す: 修正後に①〜⑤を再実行し、指摘が消えたことを確認する。
- 恒久的に受け入れる（例: 学習用のため削除保護を付けない）: 該当リソースのすぐ上に、理由を1行書いたうえで `# trivy:ignore:<ID>` または `# tflint-ignore: <ルール名>` を書く。コードの中に理由を残し、次回の実行で同じ指摘を繰り返し判断しないようにする。
- その場の判断や保留: Issue・PR の表に残す。

## ⑦ 運用チェックリスト

| 項目 | 確認すること |
|---|---|
| 秘密情報 | `.tf`・コメント・`output` に、パスワード・キー・個人のIPアドレスが書かれていない。`output` は値ではなくIDやARNを出す。tfvars は開かない（フックで禁止）。`variables.tf` の変数のうち tfvars で値を渡すもの（既定値のないもの）が、パスワードやキーでないことを確認する |
| Git管理外 | `git check-ignore -v terraform.tfvars terraform.tfstate tfplan .terraform` で、すべて除外されている。`git status` に state・tfvars・計画ファイルが出ない |
| 残った計画ファイル | `tfplan` などの計画ファイルが残っていないか `ls` で確認する。残っていれば報告する（ゴミ箱へ移すかはこうくんの判断） |
| 作り直しの影響 | `lifecycle`（`ignore_changes`・`prevent_destroy`）が意図通りか。名前の固定（RDSの `identifier`）・`aws_key_pair`・`user_data` など、変えると作り直しや停止になる属性を今回変えていないか |
| データの保全 | RDSの `skip_final_snapshot`・`deletion_protection`・`backup_retention_period` と、destroy で消えるデータを手順書の記載と照合する |
| タグ | `providers.tf` の `default_tags`（`Project`・`ManagedBy = "terraform"`）が残っている（リソースごとにタグを求めない） |
| コメントと文書の整合 | `.tf` のコメント、`variables.tf` の `description`、手順書（構成・費用・段の状態・コマンド）が実際の構成と合っている |
| 費用 | 新しく有料になるリソースがあれば、月額の目安を手順書に書いている |

## ⑧ apply後の実機確認

費用がかかるため、apply したとき（またはこうくんが指示したとき）だけ行う。destroy 済みで行わない場合は「未実施（理由）」と報告する。手順と細かい確認は手順書の5章に従う。

| 項目 | 確認方法 |
|---|---|
| 接続先 | `aws sts get-caller-identity --profile taskmanager`、`terraform output instance_id` |
| Session Manager | `aws ssm describe-instance-information --profile taskmanager` で PingStatus が Online |
| cloud-init | EC2の `/var/log/cloud-init-output.log` にエラーがなく、nginx・Java が入っている |
| サービス | 配置後に nginx とバックエンドの systemd が active |
| 疎通 | ブラウザ（許可したIPから）で画面が開き、タスクを保存できる。RDSへはEC2からだけ接続できる |
| 後片付け | 使い終わったら `terraform destroy` を実行するか、残す理由と費用をこうくんに伝える |

## 報告の形式

Issue・PR と作業報告に、次を残す。

1. 対象: ブランチ、コミット、未コミットの変更の有無、ツールの版（`terraform -version`・`tflint --version`・`trivy --version`）
2. 結果の表

| No | チェック | 結果（合格/不合格/未実施） | 件数・要点 |
|---|---|---|---|

3. 指摘の表（重要度順）

| 発見経路（tflint/Trivy/チェックリスト等） | ID・ルール | 重要度 | 対象（ファイル:行、リソース） | 内容 | 採否と理由 |
|---|---|---|---|---|---|

4. 未実施・未確認とその理由、こうくんに判断してほしいこと
