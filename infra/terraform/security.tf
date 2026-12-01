# セキュリティグループ（EC2の通信の許可リスト）。
# 受信: HTTP(80)を、こうくんのPC（Wi-FiのグローバルIP）からだけ受け付ける。
#   画面はnginxが80番で返し、/api はサーバー内の8080（Spring Boot）へ転送するため、8080・5173は開けない。
#   SSH(22)は開けず、接続はSession Managerで行う。
# 送信: すべて許可（OSの更新、Session Managerの通信に必要）。

resource "aws_security_group" "app" {
  name        = "${var.project}-app-sg"
  description = "TaskManager app server"
  vpc_id      = aws_vpc.main.id

  tags = { Name = "${var.project}-app-sg" }
}

resource "aws_vpc_security_group_ingress_rule" "http" {
  security_group_id = aws_security_group.app.id
  description       = "HTTP from my PC only"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = var.allowed_cidr
}

# 受け入れ: OSの更新・Session Manager・Secrets Managerへの通信に必要。宛先を絞るVPCエンドポイントは費用がかかるため使わない
#trivy:ignore:AWS-0104
resource "aws_vpc_security_group_egress_rule" "all" {
  security_group_id = aws_security_group.app.id
  description       = "All outbound"
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# DB用のセキュリティグループ。受信はEC2のセキュリティグループからのPostgreSQL(5432)だけ（IPアドレスでは許可しない）。
# 送信ルールは作らない（egressを書かないと、AWSが自動で作る全許可の送信ルールをTerraformが削除する）。
# SGは応答の通信を自動で通すため、RDSが応答を返すのに送信ルールは不要。
resource "aws_security_group" "db" {
  name        = "${var.project}-db-sg"
  description = "TaskManager RDS"
  vpc_id      = aws_vpc.main.id

  tags = { Name = "${var.project}-db-sg" }
}

resource "aws_vpc_security_group_ingress_rule" "db_from_app" {
  security_group_id            = aws_security_group.db.id
  description                  = "PostgreSQL from app server only"
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  referenced_security_group_id = aws_security_group.app.id
}
