data "aws_iam_policy_document" "ec2_assume_role" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "read_runtime_parameters" {
  statement {
    actions = [
      "ssm:GetParameter",
      "ssm:GetParameters",
    ]
    resources = [
      "arn:aws:ssm:${var.aws_region}:${data.aws_caller_identity.current.account_id}:parameter${var.db_password_parameter_name}",
      "arn:aws:ssm:${var.aws_region}:${data.aws_caller_identity.current.account_id}:parameter${var.jwt_secret_parameter_name}",
      "arn:aws:ssm:${var.aws_region}:${data.aws_caller_identity.current.account_id}:parameter${var.image_tag_parameter_name}",
    ]
  }

  statement {
    actions   = ["kms:Decrypt"]
    resources = [data.aws_kms_alias.ssm.target_key_arn]
  }
}

resource "aws_iam_role" "ec2" {
  name               = "${var.project_name}-ec2"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume_role.json

  tags = {
    Name = "${var.project_name}-ec2"
  }
}

resource "aws_iam_role_policy" "read_runtime_parameters" {
  name   = "${var.project_name}-read-runtime-parameters"
  role   = aws_iam_role.ec2.id
  policy = data.aws_iam_policy_document.read_runtime_parameters.json
}

resource "aws_iam_role_policy_attachment" "ssm_managed_instance_core" {
  # Systems Manager is the deployment channel, avoiding SSH for routine releases.
  role       = aws_iam_role.ec2.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "ec2" {
  name = "${var.project_name}-ec2"
  role = aws_iam_role.ec2.name
}

resource "aws_launch_template" "app" {
  name_prefix   = "${var.project_name}-"
  image_id      = data.aws_ami.amazon_linux_2023.id
  instance_type = "t3.micro"
  key_name      = var.ssh_key_name

  vpc_security_group_ids = [aws_security_group.instances.id]

  iam_instance_profile {
    name = aws_iam_instance_profile.ec2.name
  }

  depends_on = [
    aws_iam_role_policy.read_runtime_parameters,
    aws_iam_role_policy_attachment.ssm_managed_instance_core,
  ]

  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = "required"
  }

  user_data = base64encode(<<-USERDATA
    #!/bin/bash
    set -euo pipefail

    dnf install -y docker awscli-2 curl
    mkdir -p /usr/local/lib/docker/cli-plugins /opt/ecommerce
    systemctl enable --now amazon-ssm-agent
    curl -fsSL "https://github.com/docker/compose/releases/download/${var.docker_compose_version}/docker-compose-linux-x86_64" \
      -o /usr/local/lib/docker/cli-plugins/docker-compose
    chmod 0755 /usr/local/lib/docker/cli-plugins/docker-compose
    systemctl enable --now docker

    DB_PASSWORD="$(aws ssm get-parameter \
      --region ${var.aws_region} \
      --name '${var.db_password_parameter_name}' \
      --with-decryption \
      --query 'Parameter.Value' \
      --output text)"
    JWT_SECRET="$(aws ssm get-parameter \
      --region ${var.aws_region} \
      --name '${var.jwt_secret_parameter_name}' \
      --with-decryption \
      --query 'Parameter.Value' \
      --output text)"
    IMAGE_TAG="$(aws ssm get-parameter \
      --region ${var.aws_region} \
      --name '${var.image_tag_parameter_name}' \
      --query 'Parameter.Value' \
      --output text)"
    if [[ ! "$IMAGE_TAG" =~ ^[A-Za-z0-9_.-]+$ ]]; then
      echo "Invalid Docker image tag in SSM parameter" >&2
      exit 1
    fi

    cat > /opt/ecommerce/.env <<EOF
    POSTGRES_USER=shop_app
    POSTGRES_PASSWORD=$DB_PASSWORD
    JWT_SECRET=$JWT_SECRET
    DOCKERHUB_USERNAME=${var.dockerhub_username}
    IMAGE_TAG=$IMAGE_TAG
    EOF
    chmod 0600 /opt/ecommerce/.env

    mkdir -p /opt/ecommerce/init
    cat > /opt/ecommerce/init/01-create-databases.sql <<'SQL'
    CREATE DATABASE user_db;
    CREATE DATABASE product_db;
    CREATE DATABASE order_db;
    SQL

    cat > /opt/ecommerce/nginx.conf <<'NGINX'
    server {
        listen 80;
        server_name _;

        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;

        location = /api/users { proxy_pass http://user-service:8001/; }
        location /api/users/ { proxy_pass http://user-service:8001/; }
        location = /api/products/health { proxy_pass http://product-service:8002/health; }
        location = /api/products { proxy_pass http://product-service:8002/products; }
        location /api/products/ { proxy_pass http://product-service:8002/products/; }
        location = /api/orders/health { proxy_pass http://order-service:8003/health; }
        location = /api/orders { proxy_pass http://order-service:8003/orders; }
        location /api/orders/ { proxy_pass http://order-service:8003/orders/; }
        location / { proxy_pass http://frontend:3000; }
    }
    NGINX

    cat > /opt/ecommerce/compose.yaml <<'COMPOSE'
    services:
      postgres:
        image: postgres:16-alpine
        environment:
          POSTGRES_USER: $${POSTGRES_USER}
          POSTGRES_PASSWORD: $${POSTGRES_PASSWORD}
          POSTGRES_DB: postgres
        volumes:
          - postgres_data:/var/lib/postgresql/data
          - ./init/01-create-databases.sql:/docker-entrypoint-initdb.d/01-create-databases.sql:ro
        healthcheck:
          test: ["CMD-SHELL", "pg_isready -U $${POSTGRES_USER} -d postgres"]
          interval: 5s
          timeout: 5s
          retries: 10
          start_period: 10s
        restart: unless-stopped

      user-service:
        image: $${DOCKERHUB_USERNAME}/user-service:$${IMAGE_TAG}
        environment:
          DATABASE_URL: postgresql://$${POSTGRES_USER}:$${POSTGRES_PASSWORD}@postgres:5432/user_db
          JWT_SECRET: $${JWT_SECRET}
        depends_on:
          postgres:
            condition: service_healthy
        healthcheck:
          test: ["CMD", "python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8001/health', timeout=2)"]
          interval: 10s
          timeout: 5s
          retries: 5
          start_period: 20s
        restart: unless-stopped

      product-service:
        image: $${DOCKERHUB_USERNAME}/product-service:$${IMAGE_TAG}
        environment:
          DATABASE_URL: postgresql://$${POSTGRES_USER}:$${POSTGRES_PASSWORD}@postgres:5432/product_db
        depends_on:
          postgres:
            condition: service_healthy
        healthcheck:
          test: ["CMD", "python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8002/health', timeout=2)"]
          interval: 10s
          timeout: 5s
          retries: 5
          start_period: 20s
        restart: unless-stopped

      order-service:
        image: $${DOCKERHUB_USERNAME}/order-service:$${IMAGE_TAG}
        environment:
          DATABASE_URL: postgresql://$${POSTGRES_USER}:$${POSTGRES_PASSWORD}@postgres:5432/order_db
          JWT_SECRET: $${JWT_SECRET}
          PRODUCT_SERVICE_URL: http://product-service:8002
        depends_on:
          postgres:
            condition: service_healthy
          product-service:
            condition: service_healthy
        healthcheck:
          test: ["CMD", "python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8003/health', timeout=2)"]
          interval: 10s
          timeout: 5s
          retries: 5
          start_period: 20s
        restart: unless-stopped

      frontend:
        image: $${DOCKERHUB_USERNAME}/frontend:$${IMAGE_TAG}
        depends_on:
          user-service:
            condition: service_healthy
          product-service:
            condition: service_healthy
          order-service:
            condition: service_healthy
        healthcheck:
          test: ["CMD", "node", "-e", "require('http').get('http://' + process.env.HOSTNAME + ':3000', r => process.exit(r.statusCode === 200 ? 0 : 1)).on('error', () => process.exit(1))"]
          interval: 10s
          timeout: 5s
          retries: 5
          start_period: 30s
        restart: unless-stopped

      gateway:
        image: nginx:alpine
        ports:
          - "80:80"
        volumes:
          - ./nginx.conf:/etc/nginx/conf.d/default.conf:ro
        depends_on:
          user-service:
            condition: service_healthy
          product-service:
            condition: service_healthy
          order-service:
            condition: service_healthy
          frontend:
            condition: service_healthy
        healthcheck:
          test: ["CMD", "wget", "--quiet", "--tries=1", "--spider", "http://127.0.0.1/health"]
          interval: 10s
          timeout: 5s
          retries: 5
          start_period: 10s
        restart: unless-stopped

    volumes:
      postgres_data:
    COMPOSE

    cd /opt/ecommerce
    docker compose --env-file .env -f compose.yaml up --detach --wait --wait-timeout 300
  USERDATA
  )

  tag_specifications {
    resource_type = "instance"

    tags = {
      Name    = "${var.project_name}-app"
      Project = var.project_name
    }
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_autoscaling_group" "app" {
  name                      = "${var.project_name}-asg"
  min_size                  = 1
  desired_capacity          = 1
  max_size                  = 3
  vpc_zone_identifier       = aws_subnet.public[*].id
  target_group_arns         = [aws_lb_target_group.app.arn]
  health_check_type         = "ELB"
  health_check_grace_period = 600

  launch_template {
    id      = aws_launch_template.app.id
    version = aws_launch_template.app.latest_version
  }

  tag {
    key                 = "Name"
    value               = "${var.project_name}-app"
    propagate_at_launch = true
  }

  tag {
    key                 = "Project"
    value               = var.project_name
    propagate_at_launch = true
  }

  depends_on = [aws_lb_listener.http]

  lifecycle {
    ignore_changes = [desired_capacity]
  }
}

resource "aws_autoscaling_policy" "cpu_target_tracking" {
  name                   = "${var.project_name}-cpu-target-tracking"
  autoscaling_group_name = aws_autoscaling_group.app.name
  policy_type            = "TargetTrackingScaling"

  target_tracking_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }

    target_value = 50.0
  }
}
