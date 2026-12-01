variable "region" {
  description = "AWS のリージョン（東京）"
  type        = string
  default     = "ap-northeast-1"
}

variable "profile" {
  description = "aws configure --profile で作成したプロファイル名（アクセスキーで接続する）"
  type        = string
  default     = "taskmanager"
}

variable "project" {
  description = "リソースの名前とタグに使うプロジェクト名"
  type        = string
  default     = "raisetech-taskmanager"
}

variable "instance_type" {
  description = "EC2のインスタンスタイプ（小さく安いものから始める）"
  type        = string
  default     = "t3.micro"
}

variable "allowed_cidr" {
  description = "HTTP(80)を許可する接続元。こうくんのWi-FiのグローバルIPを x.x.x.x/32 の形で terraform.tfvars に書く（Gitに入れない）"
  type        = string

  validation {
    condition     = can(cidrhost(var.allowed_cidr, 0)) && endswith(var.allowed_cidr, "/32")
    error_message = "allowed_cidr は 1台だけを表す x.x.x.x/32 の形で指定してください。"
  }
}

variable "ssh_public_key_path" {
  description = "EC2に登録するSSHの公開鍵（Macで作成。SSHはSession Manager経由で使い、22番は開けない）。plan/applyするMacにこのファイルが必要"
  type        = string
  default     = "~/.ssh/taskmanager_ec2.pub"
}

variable "db_instance_class" {
  description = "RDSのインスタンスクラス（小さく安いものから始める）"
  type        = string
  default     = "db.t4g.micro"
}
