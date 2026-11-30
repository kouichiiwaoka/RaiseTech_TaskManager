# AWS構成の確認ガイド — Terraformで作った物をAWSコンソールで確かめる

更新日：2026年11月28日

この資料は、インフラを学び始めた人向けに、TerraformでAWSに作った物を説明します。あわせて、AWSコンソール（ブラウザの管理画面）のどこを見れば「何ができて、何ができないか」を確かめられるかをまとめます。認証の設定・コマンドの手順・費用は[AWSデプロイ手順](../運用/AWSデプロイ手順.md)、アプリ側の仕組みは[アプリ全体の仕組み](アプリ全体の仕組み.md)を参照してください。

Terraformのファイルは[infra/terraform/](../infra/terraform/)にあります。コンソールでは、右上のリージョンを「アジアパシフィック（東京） ap-northeast-1」にしてから見ます。リージョンが違うと、何も表示されません。AWSのメニュー名は画面の改修で変わることがあるため、見つからないときは上部の検索欄にサービス名（EC2、VPC、RDSなど）を入れます。

> コンソールは「見る」ためだけに使います。作成・変更・削除はTerraformで行います。コンソールで設定を変えると、Terraformのファイルと実物がずれ、次の `terraform apply` で元に戻されたり、思わぬ変更が起きたりします。

## 1. 全体の図

![AWS構成図（ステップ1: EC2 + RDS）](図/AWS構成図.drawio.svg)

図の元データは [AWS構成図.drawio](図/AWS構成図.drawio) です。draw.ioで編集したら、同じ内容を `AWS構成図.drawio.svg` に書き出し直します（`.drawio.svg` はdraw.ioで直接開いて編集することもできます）。下は同じ構成を文字で表したものです。

```text
インターネット
   │  こうくんのPC（許可した1つのIP）からの HTTP 80 だけ通す
   ▼
インターネットゲートウェイ（VPCの出入口）
   │
VPC 10.0.0.0/16（このプロジェクト専用のネットワーク）
 ├─ パブリックサブネット 10.0.1.0/24（1a）… インターネットへの経路あり
 │    └─ EC2（app-sg）… nginx が80番で応答。Session Managerで中に入る
 │          │  5432番（PostgreSQL）
 │          ▼  ※「app-sg が付いたサーバーから」だけ許可
 └─ プライベートサブネット 10.0.11.0/24（1a）・10.0.12.0/24（1c）… インターネットへの経路なし
      └─ RDS for PostgreSQL（db-sg）
```

ポイントは次の2つです。

- EC2は外から見える場所（パブリック）、RDSは外から見えない場所（プライベート）に置いています。
- 通信を許可するかどうかは、セキュリティグループ（SG）という許可リストで決めます。RDSのSGは「EC2のSGが付いたサーバーからの5432番だけ」を許可しています。

## 2. 用語（この資料で使うもの）

| 用語 | 意味 |
|---|---|
| VPC | AWSの中に作る、自分専用のネットワーク |
| サブネット | VPCをさらに区切った範囲。1つのAZ（データセンターの区画）に属する |
| パブリック / プライベートサブネット | インターネットゲートウェイへの経路（ルート）があるかどうかの違い。名前ではなくルートテーブルで決まる |
| インターネットゲートウェイ（IGW） | VPCとインターネットをつなぐ出入口 |
| ルートテーブル | 「この宛先へはここを通る」という道案内の表 |
| セキュリティグループ（SG） | サーバーやDBに付ける通信の許可リスト。書いていない通信はすべて拒否される。行きを許可すれば、その返事は自動で通る |
| IAMロール | AWSのサービス（ここではEC2）に渡す「してよいことのリスト」 |
| Session Manager | SSHの鍵や22番ポートを使わず、ブラウザやCLIからサーバーに入る仕組み |
| Secrets Manager | パスワードなどの秘密の値を、暗号化して保管するサービス |

## 3. EC2（ステップ1の1段目）

### 3-1. Terraformで作った物

| 作った物 | 名前（コンソールの Name） | 設定の要点 | ファイル |
|---|---|---|---|
| VPC | `raisetech-taskmanager-vpc` | 10.0.0.0/16 | [network.tf](../infra/terraform/network.tf) |
| インターネットゲートウェイ | `raisetech-taskmanager-igw` | VPCに取り付ける | network.tf |
| パブリックサブネット | `raisetech-taskmanager-public-a` | 10.0.1.0/24、1a、起動したサーバーにパブリックIPを自動で付ける | network.tf |
| ルートテーブル | `raisetech-taskmanager-public-rt` | 0.0.0.0/0（すべての宛先）→ IGW。パブリックサブネットに関連付け | network.tf |
| セキュリティグループ | `raisetech-taskmanager-app-sg` | 受信: HTTP 80 を許可したIP（/32 = 1台分）からだけ。送信: すべて許可 | [security.tf](../infra/terraform/security.tf) |
| IAMロール・インスタンスプロファイル | `raisetech-taskmanager-app-role` / `-app-profile` | Session Manager用の `AmazonSSMManagedInstanceCore` を付ける | [iam.tf](../infra/terraform/iam.tf) |
| EC2インスタンス | `raisetech-taskmanager-app` | Amazon Linux 2023、t3.micro、IMDSv2必須、CPUクレジット standard、ディスク gp3 8GB 暗号化。初回起動時に nginx を入れる | [ec2.tf](../infra/terraform/ec2.tf) |

SSH用の鍵（キーペア）は作らず、22番ポートも開けていません。サーバーに入るときはSession Managerを使います。

### 3-2. AWSコンソールで確認する場所

| 見る場所 | 確認すること | 分かること |
|---|---|---|
| VPC → お使いのVPC | `raisetech-taskmanager-vpc` の IPv4 CIDR が 10.0.0.0/16 | 専用ネットワークができている |
| VPC → サブネット | `public-a` のAZが ap-northeast-1a、「パブリック IPv4 アドレスを自動割り当て」が「はい」 | このサブネットのサーバーはインターネット向けのIPを持つ |
| VPC → ルートテーブル → `public-rt` →「ルート」タブ | `0.0.0.0/0` のターゲットが `igw-...` | このサブネットはインターネットと行き来できる（パブリック） |
| EC2 → インスタンス → `raisetech-taskmanager-app` | インスタンスの状態が「実行中」、ステータスチェックが「3/3 のチェックに合格しました」 | サーバーが正常に起動している |
| 同じ画面の「詳細」タブ | パブリック IPv4 アドレス、IAMロール、「IMDSv2」が「必須」 | 外から届くIPがある。ロールが付いている。古い方式のメタデータ取得はできない |
| 同じ画面の「セキュリティ」タブ | インバウンドルールが TCP 80・ソースが `x.x.x.x/32` の1行だけ | 許可したIP以外からは、どのポートにも届かない。22番（SSH）もない |
| 同じ画面の「ストレージ」タブ | ボリュームのタイプ gp3、8GiB、暗号化「はい」 | ディスクが暗号化されている |
| Systems Manager → フリートマネージャー（または「ノード」） | 対象のインスタンスの SSM エージェントの ping ステータスが「オンライン」 | Session Managerで入れる状態 |
| EC2 → インスタンス →「接続」→「Session Manager」タブ →「接続」 | ブラウザにサーバーのターミナルが開く | 鍵なしでサーバーを操作できる |
| ブラウザで `http://<パブリックIP>` を開く（許可したIPのPCから） | nginx の初期画面が表示される | 80番が外から届き、nginx が動いている |

### 3-3. できること・できないこと

| 操作 | 結果 | 理由（コンソールのどこで分かるか） |
|---|---|---|
| 許可したIPのPCから `http://<パブリックIP>` を開く | できる | app-sg の受信ルールに 80 /32 がある |
| 別の回線（スマートフォンのモバイル回線など）から同じURLを開く | できない（応答がなく時間切れになる） | 受信ルールのソースが1つのIPだけ |
| SSH（22番）で接続する | できない | 受信ルールに22番がない。キーペアもない |
| Session Managerでサーバーに入る | できる | IAMロールに `AmazonSSMManagedInstanceCore` がある。送信がすべて許可されている |
| サーバーからインターネットへ出る（`dnf install` など） | できる | ルートテーブルに 0.0.0.0/0 → IGW、SGの送信が全許可 |
| Wi-Fiのルーター再起動などでPCのIPが変わったあとに開く | できなくなる | 受信ルールのIPと合わなくなる。`terraform.tfvars` の `allowed_cidr` を直して `terraform apply` する |

## 4. RDS（ステップ1の2段目）

### 4-1. Terraformで作った物

| 作った物 | 名前（コンソールの Name・識別子） | 設定の要点 | ファイル |
|---|---|---|---|
| プライベートサブネット2つ | `raisetech-taskmanager-private-a` / `-private-c` | 10.0.11.0/24（1a）と 10.0.12.0/24（1c）。パブリックIPを付けない | [network.tf](../infra/terraform/network.tf) |
| ルートテーブル | `raisetech-taskmanager-private-rt` | VPCの中（local）だけ。インターネットへの経路なし | network.tf |
| DBサブネットグループ | `raisetech-taskmanager-db-subnet` | 上の2つのサブネット。RDSは2つ以上のAZのサブネットを求めるため | [rds.tf](../infra/terraform/rds.tf) |
| DB用セキュリティグループ | `raisetech-taskmanager-db-sg` | 受信: TCP 5432、ソースは app-sg。IPアドレスでは許可しない。送信ルールなし | [security.tf](../infra/terraform/security.tf) |
| RDSインスタンス | `raisetech-taskmanager-db` | PostgreSQL 17、db.t4g.micro、gp3 20GB 暗号化、シングルAZ、パブリックアクセスなし、DB名・ユーザー名 `taskmanager`、バックアップ1日 | rds.tf |
| マスターパスワード | Secrets Manager の `rds!db-...` | RDSが自動で作り、管理する。Terraformのファイルにも state にも入らない | rds.tf（`manage_master_user_password`） |
| EC2のIAMロールへの追加権限 | `read-db-secret`（インラインポリシー） | 上のシークレット1つだけを読める（`secretsmanager:GetSecretValue`） | [iam.tf](../infra/terraform/iam.tf) |

「EC2からだけ」を2段階で守っています。

1. **経路**: RDSはプライベートサブネットにあり、パブリックアクセスも無効です。インターネットからは、そもそも届く道がありません。
2. **許可リスト**: 同じVPCの中でも、db-sg は「app-sg が付いたサーバー」からの5432番しか受け付けません。IPアドレスではなくSGを指定しているため、EC2を作り直してIPが変わっても設定はそのままで済みます。

### 4-2. AWSコンソールで確認する場所

| 見る場所 | 確認すること | 分かること |
|---|---|---|
| VPC → サブネット | `private-a`（1a）と `private-c`（1c）があり、「パブリック IPv4 アドレスを自動割り当て」が「いいえ」 | DB用の外から見えない場所が2つのAZにある |
| VPC → ルートテーブル → `private-rt` →「ルート」タブ | ルートは `10.0.0.0/16 → local` の1行だけ。「サブネットの関連付け」に private-a・private-c | インターネットへの経路がない（プライベート） |
| RDS → サブネットグループ → `raisetech-taskmanager-db-subnet` | サブネットが private-a と private-c の2つ | RDSはプライベートサブネットにしか置かれない |
| EC2（またはVPC）→ セキュリティグループ → `raisetech-taskmanager-db-sg` →「インバウンドルール」 | PostgreSQL・TCP 5432・ソースが `sg-...`（app-sg）の1行だけ。`0.0.0.0/0` や IP アドレスの行がない | app-sg が付いたサーバー以外からは接続できない |
| 同じSGの「アウトバウンドルール」 | ルールがない | DBから外へ出ていく通信を作らない。返事はSGの仕組みで自動的に通る |
| RDS → データベース → `raisetech-taskmanager-db` | ステータスが「利用可能」 | DBが起動している |
| 同じ画面の「接続とセキュリティ」タブ | エンドポイント（`...rds.amazonaws.com`）、ポート 5432、「パブリックアクセス可能」が「いいえ」、VPCセキュリティグループが db-sg | 接続先の名前。インターネットからは使えない |
| 同じ画面の「設定」タブ | エンジンバージョン 17.x、インスタンスクラス db.t4g.micro、DB名 taskmanager、マスターユーザー名 taskmanager、マスター認証情報が「Secrets Manager で管理」 | 版とサイズ。パスワードの管理場所 |
| 同じ画面の「設定」タブ（ストレージ） | ストレージタイプ gp3、20GiB、暗号化「有効」 | データが暗号化されている |
| 同じ画面の「メンテナンスとバックアップ」タブ | 自動バックアップの保持期間 1日、削除保護「無効」 | 学習用のため、`terraform destroy` で消せる設定（消すと中身は戻らない） |
| Secrets Manager → シークレット → `rds!db-...` | シークレットがある。説明にRDSのDBが書かれている | パスワードがここで管理されている。**「シークレットの値を取得する」は押さない**（画面にパスワードが表示される） |
| IAM → ロール → `raisetech-taskmanager-app-role` →「許可」タブ | `AmazonSSMManagedInstanceCore` と `read-db-secret` の2つ | EC2はSession Managerとシークレットの読み取りだけができる |

### 4-3. 接続して確かめる

コンソールの表示は「設定がそうなっている」ことしか示しません。実際につながるかは、つないで確かめます。手順は[AWSデプロイ手順](../運用/AWSデプロイ手順.md)の「段2のRDS」にあります。

1. EC2にSession Managerで入り、psqlでRDSに接続して `select version();` を実行する → PostgreSQL 17 の版が表示されれば成功。
2. 同じEC2から `sslmode=disable`（暗号化なし）で接続する → `no pg_hba.conf entry ... no encryption` で拒否されれば期待通り。
3. MacからRDSのエンドポイントの5432番に接続しようとする（例: `nc -z -G 5 <エンドポイント> 5432`）→ 応答がなく失敗すれば期待通り。エンドポイントは `10.0.x.x`（プライベートIP）に変わり、インターネットからは届きません。

### 4-4. できること・できないこと

| 操作 | 結果 | 理由（コンソールのどこで分かるか） |
|---|---|---|
| EC2からRDSへpsqlで接続する | できる | db-sg の受信ルールのソースが app-sg。EC2に app-sg が付いている |
| EC2がDBのパスワードをSecrets Managerから読む | できる | app-role に `read-db-secret` がある |
| Mac（インターネット側）からRDSへ接続する | できない | パブリックアクセス「いいえ」。プライベートサブネットのルートにIGWがない |
| 同じVPC内でも、app-sg が付いていないサーバーから接続する | できない | db-sg の受信ルールに、そのサーバーのSGがない |
| 暗号化なし（SSLなし）で接続する | できない | PostgreSQL 17 のRDSは既定で暗号化を必須にしている（パラメータ `rds.force_ssl`） |
| RDSからインターネットへ出る | できない | db-sg に送信ルールがなく、ルートにも経路がない |
| アプリ（Spring Boot）からDBを使う | まだできない | アプリを置くのは段3。接続設定とFlywayによる表の作成もそこで行う |

## 5. Terraformの書き方のメモ

### 値を variable にする理由

`instance_type`（EC2）や `db_instance_class`（RDS）は、[variables.tf](../infra/terraform/variables.tf) の変数にしています。1か所でしか使っていないので、使い回すためではありません。

- **環境ごとに変える値だから**: 実務では、同じコードで検証環境と本番環境を作り、サイズだけ変えます（検証は db.t4g.micro、本番は db.m7g.large など）。変数にしておけば、`terraform.tfvars` や `-var` で値だけを変えられます。
- **変えてよい値の一覧になるから**: variables.tf を見れば、触ってよい設定がひと目で分かります。

環境が1つしかなく、今後も増やさないなら、resource の中に直接書いても間違いではありません。小さな構成では直接書くチームも多くあります。このプロジェクトでは、EC2の `instance_type` と書き方をそろえるために変数にしています。

なお、`db_instance_class` を変えて apply すると、DBは作り直されず「変更（`~`）」になります。ただし、切り替えの間（数分）は接続できません。一方、`identifier`（DBの名前）を変えると作り直し（`-/+`）になり、中身が消えます。plan の記号を必ず確認します。

### 確認するときの心がけ

- コンソールで見つけた設定は、Terraformのファイルのどの行に当たるかを対応させて読むと理解が深まります。
- Name タグがない物や、タグ `ManagedBy = terraform` がない物は、Terraform以外で作られた物です。
- 使い終わったら `terraform destroy` で消します。RDSは止めておいても7日後に自動で起動し、料金もかかり続けます。
