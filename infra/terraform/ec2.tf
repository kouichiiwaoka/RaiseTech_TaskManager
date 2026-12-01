# アプリ用サーバー（EC2）1台。ステップ1では、画面（React）とサーバー（Spring Boot）をこの1台に置く。
# DBは同じVPCのRDS（rds.tf）を使う。アプリの配置は scripts/deploy/deploy.sh で行う。

# Amazon Linux 2023 の最新AMI（AWSが公開しているパラメータから取得する）
data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

# デプロイ用のSSH公開鍵。scpはSession Managerの中を通す（scripts/deploy/deploy.sh）。
# 鍵を変えるとEC2は作り直しになる。
resource "aws_key_pair" "app" {
  key_name   = "${var.project}-app"
  public_key = file(pathexpand(var.ssh_public_key_path))
}

resource "aws_instance" "app" {
  ami                    = data.aws_ssm_parameter.al2023.value
  instance_type          = var.instance_type
  key_name               = aws_key_pair.app.key_name
  subnet_id              = aws_subnet.public_a.id
  vpc_security_group_ids = [aws_security_group.app.id]
  iam_instance_profile   = aws_iam_instance_profile.app.name

  # 初回起動時だけ実行するスクリプト。nginxとJava（Amazon Corretto 25）を入れる。
  # Javaの導入手順の正本は scripts/ec2/install-java.sh（テンプレートに埋め込んでEC2へ渡す）。
  # 変更すると既存のEC2は停止→起動になり（パブリックIPが変わる）、user_dataは再実行されない。
  user_data = templatefile("${path.module}/../../scripts/ec2/user-data.sh.tftpl", {
    install_java = file("${path.module}/../../scripts/ec2/install-java.sh")
  })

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
