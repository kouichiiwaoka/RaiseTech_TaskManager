# アプリ用サーバー（EC2）1台。ステップ1では、画面（React）とサーバー（Spring Boot）をこの1台に置く。
# DBは次の段階でRDSを追加する。今回はサーバーが起動し、Session Managerで接続できることまでを確認する。

# Amazon Linux 2023 の最新AMI（AWSが公開しているパラメータから取得する）
data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

resource "aws_instance" "app" {
  ami                    = data.aws_ssm_parameter.al2023.value
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.public_a.id
  vpc_security_group_ids = [aws_security_group.app.id]
  iam_instance_profile   = aws_iam_instance_profile.app.name

  # 初回起動時だけ実行するスクリプト。80番で初期画面を返すnginxを入れて起動する
  user_data = <<-EOF
    #!/bin/bash
    dnf install -y nginx
    systemctl enable --now nginx
  EOF

  # インスタンス情報の取得にトークンを必須にする（IMDSv2。古い方式を使った攻撃を防ぐ）
  metadata_options {
    http_tokens = "required"
  }

  # CPUを使い続けたときの追加料金を防ぐ（t3の既定 unlimited は超過分が課金される）
  credit_specification {
    cpu_credits = "standard"
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = 8
    encrypted   = true
  }

  # AMIが新しくなっても、勝手にサーバーを作り直さない（作り直すとサーバー内のデータが消える）
  lifecycle {
    ignore_changes = [ami]
  }

  tags = { Name = "${var.project}-app" }
}
