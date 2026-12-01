# ネットワーク: このプロジェクト専用のVPCと、EC2を置くパブリックサブネット1つ、RDSを置くプライベートサブネット2つ。
# ステップ1ではEC2を1台だけ置くので、パブリックサブネットは1つで足りる。

# 受け入れ: VPC Flow Logs は CloudWatch Logs の料金がかかるため、学習用のステップ1では使わない
#trivy:ignore:AWS-0178
resource "aws_vpc" "main" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = { Name = "${var.project}-vpc" }
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = { Name = "${var.project}-igw" }
}

# 受け入れ: ステップ1は、EC2のパブリックIPで画面を開く構成のため、パブリックIPを自動で付ける
#trivy:ignore:AWS-0164
resource "aws_subnet" "public_a" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.1.0/24"
  availability_zone       = "${var.region}a"
  map_public_ip_on_launch = true

  tags = { Name = "${var.project}-public-a" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }

  tags = { Name = "${var.project}-public-rt" }
}

resource "aws_route_table_association" "public_a" {
  subnet_id      = aws_subnet.public_a.id
  route_table_id = aws_route_table.public.id
}

# DB用のプライベートサブネット。RDSはサブネットを2つ以上のAZに用意する必要があるため、1aと1cに置く。
# インターネットへの経路を持たない専用のルートテーブル（VPC内のlocalだけ）を明示的に関連付ける。
resource "aws_subnet" "private_a" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.11.0/24"
  availability_zone       = "${var.region}a"
  map_public_ip_on_launch = false

  tags = { Name = "${var.project}-private-a" }
}

resource "aws_subnet" "private_c" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.12.0/24"
  availability_zone       = "${var.region}c"
  map_public_ip_on_launch = false

  tags = { Name = "${var.project}-private-c" }
}

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.main.id

  tags = { Name = "${var.project}-private-rt" }
}

resource "aws_route_table_association" "private_a" {
  subnet_id      = aws_subnet.private_a.id
  route_table_id = aws_route_table.private.id
}

resource "aws_route_table_association" "private_c" {
  subnet_id      = aws_subnet.private_c.id
  route_table_id = aws_route_table.private.id
}
