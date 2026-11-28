output "account_id" {
  description = "接続先の AWS アカウントID（想定したアカウントか確認する）"
  value       = data.aws_caller_identity.current.account_id
}

output "region" {
  description = "接続先のリージョン"
  value       = data.aws_region.current.region
}

output "instance_id" {
  description = "EC2のインスタンスID（Session Managerでの接続に使う）"
  value       = aws_instance.app.id
}

output "public_ip" {
  description = "EC2のパブリックIP（作り直したり停止・起動したりすると変わる）"
  value       = aws_instance.app.public_ip
}

output "db_endpoint" {
  description = "RDSの接続先ホスト名（VPC内ではプライベートIPに解決される）"
  value       = aws_db_instance.main.address
}

output "db_secret_arn" {
  description = "RDSのマスターパスワードが入ったシークレットのARN（値そのものではない）"
  value       = aws_db_instance.main.master_user_secret[0].secret_arn
}
