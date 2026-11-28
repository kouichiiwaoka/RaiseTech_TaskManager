# セキュリティグループ（EC2の通信の許可リスト）。
# 受信: HTTP(80)を、こうくんのPC（Wi-FiのグローバルIP）からだけ受け付ける。
#   画面はnginxが80番で返し、/api はサーバー内の8080（Spring Boot）へ転送する予定のため、8080・5173は開けない。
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

resource "aws_vpc_security_group_egress_rule" "all" {
  security_group_id = aws_security_group.app.id
  description       = "All outbound"
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}
