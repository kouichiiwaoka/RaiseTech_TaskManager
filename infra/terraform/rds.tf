# DB（RDS for PostgreSQL）1台。ステップ1の2段目。ローカルのcompose.yamlと同じメジャー17を使う。
# パブリックアクセスは無効にし、プライベートサブネットに置く。接続できるのはEC2（app SG）からだけ。
# マスターパスワードはRDSがSecrets Managerで自動生成・管理する（tfvarsにもstateにも入らない）。

resource "aws_db_subnet_group" "main" {
  name       = "${var.project}-db-subnet"
  subnet_ids = [aws_subnet.private_a.id, aws_subnet.private_c.id]

  tags = { Name = "${var.project}-db-subnet" }
}

# 受け入れ（学習用で、使い終わったら destroy で消す前提のため）:
#   AWS-0177 削除保護なし、AWS-0077 バックアップ保持1日、AWS-0133 Performance Insights なし
#   AWS-0176 IAM認証なし（Secrets Manager のパスワードで接続する）
#trivy:ignore:AWS-0177
#trivy:ignore:AWS-0077
#trivy:ignore:AWS-0133
#trivy:ignore:AWS-0176
resource "aws_db_instance" "main" {
  # 名前を固定する（変えるとDBが作り直され、中身が消える）
  identifier     = "${var.project}-db"
  engine         = "postgres"
  engine_version = "17"
  instance_class = var.db_instance_class

  allocated_storage = 20
  storage_type      = "gp3"
  storage_encrypted = true

  # backend/application.properties の既定（POSTGRES_DB / POSTGRES_USER）に合わせる
  db_name                     = "taskmanager"
  username                    = "taskmanager"
  manage_master_user_password = true

  db_subnet_group_name   = aws_db_subnet_group.main.name
  vpc_security_group_ids = [aws_security_group.db.id]
  publicly_accessible    = false
  multi_az               = false

  backup_retention_period    = 1
  auto_minor_version_upgrade = true
  apply_immediately          = true

  # 学習用のため、destroy時に最終スナップショットを取らずに消す（DBの中身は戻らない）
  skip_final_snapshot = true
  deletion_protection = false

  tags = { Name = "${var.project}-db" }
}
