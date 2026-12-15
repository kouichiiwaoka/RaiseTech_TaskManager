# AWSデプロイ手順

このプロジェクトをAWSへデプロイするための、認証の設定とTerraformの手順をまとめる。AWS・Terraform・IaCを初めて使う人を対象に、用語から説明する。Claude Codeが守るルールは[CLAUDE.md](../CLAUDE.md)の「AWSへのデプロイ」が正本。

## 1. 全体像

```text
Mac（作業する場所）
 ├─ AWS CLI   … AWSを操作するコマンド。接続の設定と確認に使う
 ├─ Terraform … 「AWSに何を作るか」を書いたファイル（infra/terraform/）を読み、その通りに作る
 └─ Claude    … Terraformのファイルを書き、planの結果と費用を説明して、applyを実行する
        │ インターネット
        ▼
AWS（Amazonのクラウド）
 └─ VPC（専用のネットワーク）
     └─ EC2 1台 … 画面（React）とサーバー（Spring Boot）を同じサーバーに置く（作成済みの範囲は5章）
     └─ RDS     … DB（PostgreSQL 17）。プライベートサブネットに置き、EC2からだけ接続できる（5章の段2）
```

## 2. 用語

### AWS

Amazonが貸し出しているサーバー・DB・ストレージなど。使った時間と量に応じて料金がかかる。**作ったまま放置すると、使っていなくても料金がかかり続ける**。

| 用語 | 意味 |
|---|---|
| リージョン | データセンターのある地域。このプロジェクトは `ap-northeast-1`（東京） |
| ルートユーザー | アカウント作成時のメールアドレスでログインする最上位のユーザー。何でもできるため、初期設定以外では使わない |
| IAM | 「誰が・何をしてよいか」を管理する仕組み |
| IAMユーザー | 普段の作業に使うユーザー。ルートユーザーの代わりに使う |
| アクセスキー | IAMユーザーに発行する、期限のない鍵。毎回のログインは不要だが、漏れると第三者に使われ高額請求の原因になる。このプロジェクトではこれでAWS CLIとTerraformを接続する |
| MFA | スマートフォンのアプリなどを使う二段階認証 |

### IaC（Infrastructure as Code）

サーバーやDBの構成を、管理画面のクリックではなく**ファイルに書いて管理する**考え方。

- 同じファイルから同じ環境を何度でも作れる（再現性）。
- Gitで「いつ・何を・なぜ変えたか」を追える（履歴）。
- 作る前にPRで差分を確認できる（レビュー）。
- 作った物をファイルで把握でき、`terraform destroy` でまとめて消せる（消し忘れ防止）。

### Terraform

IaCの代表的なツール。`.tf` ファイルに「欲しい状態」を書くと、今の状態との差を計算して、作成・変更・削除を行う。

| コマンド | 内容 | AWSへの影響 |
|---|---|---|
| `terraform init` | 準備（AWS用プラグインのダウンロード） | なし |
| `terraform fmt` / `validate` | 書式の整形 / 文法の確認 | なし |
| `terraform plan` | 何を作る・変える・消すかの計画を表示 | なし（参照のみ） |
| `terraform apply` | 計画を実行して実際に作る・変える | **あり。料金が発生する** |
| `terraform destroy` | Terraformで作った物をすべて消す | **あり。消したデータは戻らない** |

planの記号の読み方: `+` 作成、`~` 変更、`-` 削除、`-/+` 置き換え（いったん削除して作り直す。DBなら中身が消える）。

**state**: Terraformは自分が作った物を `terraform.tfstate` に記録する。中にパスワードなどが平文で入ることがあるため、**Gitにコミットしない・表示しない**（`.gitignore` で除外済み）。当面はMac上（`infra/terraform/` 配下）に保存する。このファイルが消えると、作った物をTerraformで管理・削除できなくなるため消さない。S3への保存への切り替えは、オーナーに確認してから行う。

## 3. 認証の設定（初回のみ）

### 3-1. AWSアカウントの作成（ブラウザ）

1. AWSの公式サイトからアカウントを作成する（クレジットカードが必要）。
2. **ルートユーザーにMFAを設定する。**
3. **予算アラートを設定する（planより前に必須）。** 「Billing and Cost Management」→「Budgets」で、例えば月1,000円を超える見込みになったらメールが届くようにする。
4. 無料枠の条件は変更されることがあるため、作成時に公式ページで確認する。

### 3-2. 普段使うユーザーの作成（ブラウザ）

1. 「IAM」→「ユーザー」でユーザーを1人作成し、権限を付ける。学習中は `AdministratorAccess`、慣れたら必要な権限に絞る。
2. そのユーザーの「セキュリティ認証情報」でMFAを設定する。
3. 同じ画面で「アクセスキーを作成」を選ぶ（用途は「CLI」）。Secret Access Keyは作成時にしか表示されないため、3-4の設定が終わるまで画面を閉じない。**キーの値をチャットに貼ったり、ファイルに書いてGitに入れたりしない。**

以降はブラウザの管理画面を使わず、コマンドで操作する。

### 3-3. ツールのインストール（ターミナル）

```sh
brew install awscli
brew tap hashicorp/tap
brew install hashicorp/tap/terraform
aws --version
terraform -version
```

Terraformの品質チェック（[check-terraform-quality スキル](../.claude/skills/check-terraform-quality/SKILL.md)）に使うツール:

```sh
brew install tflint trivy
tflint --version
trivy --version
cd infra/terraform
tflint --init   # AWS用のルール（infra/terraform/.tflint.hcl で版を固定）をGitHubから取得する。初回と版の変更時だけ
```

| ツール | 役割 |
|---|---|
| tflint | Terraformの書き方の誤りと、AWS固有の誤り（存在しないインスタンスタイプなど）を見つける |
| Trivy | `trivy config` で、セキュリティ上の弱い設定（暗号化なし、公開しすぎなど）を見つける。初回の実行時に、チェックの定義をインターネットから取得する |

AWS用ルールの版は、新しい版が出たら `.tflint.hcl` の `version` を書き換えて `tflint --init` を実行し直す。

### 3-4. AWS CLIの接続設定（ターミナル）

```sh
aws configure --profile taskmanager
```

| 質問 | 入力する値 |
|---|---|
| AWS Access Key ID | 3-2で作成したアクセスキーID |
| AWS Secret Access Key | 3-2で作成したシークレットアクセスキー |
| Default region name | `ap-northeast-1` |
| Default output format | `json` |

`--profile taskmanager` を付けて、このプロジェクト専用の名前（プロファイル）で保存する。Terraformはこの名前の設定だけを使うため、他のAWSアカウントの鍵を誤って使う事故を防げる。

鍵とリージョンなどの設定は、ホームフォルダの `.aws` フォルダに保存される。**これらのファイルの中身をClaudeに読ませたり、チャットに貼ったりしない**（Claude Codeの設定で読み取りを禁止している）。

鍵を守るため、次を習慣にする。

- 漏れた疑いがあれば、すぐにIAMの画面でキーを無効化・削除し、新しいキーを作る。
- 定期的に新しいキーを作り、古いキーを削除する（ローテーション）。
- 予算アラート（3-1）を必ず設定しておく。

## 4. 毎回の作業

```sh
aws sts get-caller-identity --profile taskmanager    # 接続先のアカウントIDとユーザーを確認する（ログイン操作は不要）
cd infra/terraform
terraform init       # 初回とプラグイン更新時
terraform plan       # 計画を確認する
terraform apply      # 作る（Claudeが実行する場合はplanの内容と費用を先に報告する）
terraform destroy    # 使い終わったら消す
```

`.tf` を変えたときは、apply の前に check-terraform-quality スキルで書式・文法・差分・Lint・セキュリティ・運用面を確認する。

`terraform plan` が成功し、結果に `account_id` が表示されれば、Terraformの接続設定は完了。

`InvalidClientTokenId` などのエラーになる場合は、キーの入力間違いか、キーが無効化・削除されている。IAMの画面でキーの状態を確かめ、`aws configure --profile taskmanager` で入力し直す。

## 5. 構成の段階と費用の注意

| 段階 | 構成 | 特徴 |
|---|---|---|
| ステップ1（学習向け） | EC2を1台作り、バックエンドと画面をそこで動かす。DBはRDS | 構成が単純。OSの更新などは自分で行う。RDSは使っていなくても毎月料金がかかる |
| ステップ2（本格的） | 画面: S3 + CloudFront ／ サーバー: ECS Fargate ／ DB: RDS | 実務でよく使われる構成。ALB・NAT Gatewayは使っていなくても毎月料金がかかる |

### ステップ1の進め方

一度に全部作らず、1段ずつ作って動作を確認してから次へ進む。

| 段 | 作る物 | 確認すること | 状態 |
|---|---|---|---|
| 1 | VPC・サブネット・セキュリティグループ（受信は自分のPCのグローバルIPからのHTTP 80だけ。IPは `infra/terraform/terraform.tfvars` に `allowed_cidr = "x.x.x.x/32"` の形で書き、Gitに入れない）・EC2 1台（Amazon Linux 2023、t3.micro）・Session Manager用のIAMロール | EC2が起動し、Session Managerで接続できる | Terraform作成済み |
| 2 | プライベートサブネット2つ（1a・1c、インターネットへの経路なし）・DB用セキュリティグループ（受信はEC2のセキュリティグループからの5432だけ、送信ルールなし）・RDS for PostgreSQL 17（db.t4g.micro、20GB gp3、暗号化、パブリックアクセスなし）・EC2がDBのシークレットを読む権限 | EC2からRDSにSSL（証明書検証あり）で接続できる。Macからは接続できない | Terraform作成済み |
| 3 | アプリの配置（画面とサーバーをEC2に置く） | ブラウザからパブリックIPで画面を開き、タスクを保存できる | 確認済み（API・ブラウザでの操作を確認。確認後に destroy 済み） |

### 段2のRDS

- DB名とユーザー名は `taskmanager`（`backend/src/main/resources/application.properties` の既定に合わせる）。
- マスターパスワードはRDSが作り、Secrets Managerで管理する。`*.tfvars` にも state にも入らない。EC2のIAMロールは、このシークレット1つだけを読める。
- 接続できるのは、EC2のセキュリティグループが付いたサーバーからだけ。IPアドレスでは許可していない。接続先のホスト名はVPCの外でもプライベートIPに解決されるが、インターネットからは届かない。
- SSLなしの接続はRDSが拒否する。証明書を検証して接続するには、RDSのCA証明書（`https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem`）を使い、`sslmode=verify-full` を指定する。

EC2から接続を確認する手順（Session Managerで入ったサーバー上で実行する。パスワードは画面に出さない）:

```sh
sudo dnf install -y postgresql17
curl -sfo /tmp/rds-ca.pem https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem
export PGPASSWORD=$(aws secretsmanager get-secret-value --region ap-northeast-1 \
  --secret-id <terraform output db_secret_arn の値> --query SecretString --output text \
  | python3 -c 'import sys,json;print(json.load(sys.stdin)["password"])')
psql "host=<terraform output db_endpoint の値> dbname=taskmanager user=taskmanager sslmode=verify-full sslrootcert=/tmp/rds-ca.pem" -c 'select version();'
unset PGPASSWORD
```

費用の目安（東京・無料枠なし・24時間起動）: db.t4g.micro 約18.7ドル、ストレージ20GB 約2.8ドル、Secrets Manager 0.4ドルで、月 約22ドル（約3,300円）。バックアップはDBの容量分まで追加料金なし。RDSは停止してもストレージ料金がかかり、7日後に自動で起動するため、使わない期間は `terraform destroy` で消す。destroy時は最終スナップショットを取らない設定のため、DBの中身は戻らない。

画面はS3 + CloudFrontに置く方法もあるが、ステップ1では構成を単純にするため、EC2に画面とサーバーを同居させる。

### 段3でEC2に入れる物

バージョンは[技術構成書](../技術構成書.md)の「バージョン」と、その正本（`backend/build.gradle`・`frontend/package.json`）に合わせる。ここには番号を書き写さない。

| 対象 | EC2に入れる物 | ビルドする場所 | 方針 |
|---|---|---|---|
| バックエンド（Spring Boot） | Java 25の実行環境（Amazon Corretto 25のheadless版。EC2作成時に `user_data` から `scripts/ec2/install-java.sh` を実行して `dnf` で入れる） | Mac（`./gradlew bootJar` でJARを作り、EC2へ送る） | `build.gradle` のJavaツールチェーンと同じメジャー版にする。動作確認済みのJDKは別の配布元のため、導入時にパッケージの有無とパッチ版を確認する。systemdで常駐させ、127.0.0.1:8080で待ち受ける（外には開けない） |
| フロントエンド（React） | なし（ビルド済みのファイルだけ置く）。配信用にnginx（EC2作成時に `user_data` で入れる） | Mac（`npm run build` で `dist/` を作り、EC2へ送る） | Node.jsとnpmはビルドにだけ使うため、EC2には入れない。nginxが80番で `dist/` を返し、`/api` を127.0.0.1:8080へ転送する |

- Macでビルドするため、ビルドに使うNode.js・npmは技術構成書の検証環境の版にそろえる。
- `user_data` はEC2の初回起動時に1回だけ実行される。結果はEC2上の `/var/log/cloud-init-output.log` で確認する。`user_data` を変更すると既存のEC2は停止→起動になり（パブリックIPが変わる）、再実行はされない。既存のEC2に入れ直すときは `sudo bash /usr/local/sbin/install-java.sh` を実行するか、EC2を作り直す。
- t3.micro（メモリ1GB）で動かすため、`setup-backend.sh` が1GBのスワップを作り、Javaの使うメモリに上限を付ける。
- アプリからRDSへの接続はSSLで暗号化されるが、証明書の検証はしていない（JDBCの既定 `sslmode=prefer`）。検証まで行うかは後で決める。

### 段3のアプリの配置

Macでビルドし、SSHをSession Managerの中に通してscpでEC2へ送る。22番ポートは開けない。

| ファイル | 実行する場所 | 役割 |
|---|---|---|
| `scripts/deploy/deploy.sh` | Mac（リポジトリのルート） | jarと `dist/` をビルドし、EC2へ送って次の2つを実行する |
| `scripts/ec2/setup-backend.sh` | EC2 | スワップの用意、専用ユーザーの作成、jarの配置、systemdでの常駐。DBのパスワードは起動のたびにSecrets Managerから取得し、環境変数でだけ渡す |
| `scripts/ec2/install-frontend.sh` | EC2 | nginxの設定と `dist/` の配置 |

初めて使う前の準備（Macで1回だけ）:

- `brew install --cask session-manager-plugin`（Macのパスワードを聞かれるため、オーナーがターミナルで実行する）
- SSHの鍵 `~/.ssh/taskmanager_ec2` を作る（`ssh-keygen -t ed25519 -f ~/.ssh/taskmanager_ec2`）。公開鍵はTerraformがEC2に登録するため、plan・applyするMacにこのファイルが必要。鍵を変えるとEC2は作り直しになる。

配置する（EC2の作り直し後も同じ。cloud-initの完了を待ってから送る）:

```sh
bash scripts/deploy/deploy.sh
```

- backendのテストはローカルのDBが必要なため、配置の前に別途実行する。
- コミット済みのコードだけを配置する。`backend`・`frontend`・`scripts`・`infra/terraform`・`.gitattributes` に未コミットの変更（ステージ済み・未追跡を含む）がある場合や、`frontend`・`backend` にGit管理外の `.env` 系ファイル（Viteがビルド時に読む）がある場合は、ビルドの前に止まる。ビルド後にも同じ確認をする。作業ブランチのコミットも配置できるが、pushしていない場合は注意を表示する。
- 配置したコミットID・ブランチ・日時（UTC）は、EC2の `/opt/taskmanager/deployed.txt` に記録する。記録に失敗しても配置は完了しており、注意を表示する。
- 接続先の確認には `~/.ssh/taskmanager_known_hosts` を使う。宛先はインスタンスIDなので、EC2を作り直しても古い行と衝突しない（古い行は残っていてよい）。
- `dist/` は前回のファイルを消さずに上書きするため、古いファイルが残る（動作に影響はない）。

配置後の確認・再起動は `scripts/ops/ec2-ops.sh` で行う（Macで、リポジトリのルートから。Session Manager の send-command を使う）。

```sh
bash scripts/ops/ec2-ops.sh status        # サービス・ポート・health（DB接続を含む）・cloud-init・メモリ/ディスク
bash scripts/ops/ec2-ops.sh logs          # バックエンドのログ末尾100行とnginxのエラーログ末尾20行
bash scripts/ops/ec2-ops.sh restart       # バックエンドを再起動し、起動を待ってから status と同じ確認をする
```

- 引数はサブコマンド1つだけ受け付ける。EC2で実行する内容はスクリプト内の固定文で、DBのパスワードは扱わない。実行内容と出力は SSM のコマンド履歴に残り、ログにはアクセス元のIPやURLが含まれる。
- 接続中のアカウントが state と一致しない場合や、Session Manager で接続できない場合は何もせずに止まる。

サーバーに入って操作するときは、Session Managerを使う。

```sh
terraform output instance_id                                    # 接続先のインスタンスIDを確認する
aws ssm describe-instance-information --profile taskmanager     # PingStatusがOnlineなら接続できる状態
```

実際に接続するには、マネジメントコンソールのEC2画面の「接続」→「Session Manager」を使う。ターミナルから接続する `aws ssm start-session` は、Session Manager pluginの追加インストールが必要で、参照だけの操作ではないため、Claudeは実行前にオーナーへ確認する。

費用の目安（東京・無料枠なし・24時間起動）: t3.micro 約10ドル、ディスク8GB 約0.8ドル、パブリックIPv4 約3.6ドルで、月 約14ドル（約2,100円）。停止中もディスクとIPの料金はかかるため、使わない期間は `terraform destroy` で消す。CPUを使い続けたときの追加料金を防ぐため、CPUクレジットは `standard` にしている。

後の段で決めること:

- パブリックIPは停止・起動で変わる。固定したくなったらElastic IPを追加する。
- HTTPSがないため、通信は暗号化されない。公開範囲とHTTPS化はアプリを置く段で決める。

- 作業を終えたら `terraform destroy` で消す習慣をつける。消したデータと発生した料金は戻らない。
- Terraformで作った物には `ManagedBy = terraform` のタグが付く。タグのない物はTerraform以外で作られた物なので、Terraformでは消さない。
- `*.tfvars` にパスワードやキーを書かない。
