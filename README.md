# DevOps_Final

## Project overview

A learning project for a three-tier e-commerce application. The Next.js
frontend is served through an Nginx gateway; the gateway routes API calls to
three FastAPI services. PostgreSQL stores each service's data in a separate
database. The same application can be run with Docker Compose, Kubernetes, or
the AWS infrastructure in `terraform/`.

```mermaid
flowchart LR
  Browser --> ALB["AWS Application Load Balancer"]
  ALB --> EC2["AWS Auto Scaling Group"]
  EC2 --> Gateway["Nginx gateway"]
  Browser --> LocalGateway["Local Compose gateway"]
  Gateway --> Frontend["Next.js frontend"]
  Gateway --> Users["FastAPI user-service"]
  Gateway --> Products["FastAPI product-service"]
  Gateway --> Orders["FastAPI order-service"]
  Users --> DB[("PostgreSQL\nuser_db")]
  Products --> DB2[("PostgreSQL\nproduct_db")]
  Orders --> DB3[("PostgreSQL\norder_db")]
  Orders --> Products

  Prometheus --> Users
  Prometheus --> Products
  Prometheus --> Orders
  Prometheus --> Exporters["node_exporter + cAdvisor"]
  Grafana --> Prometheus

  GitHub["GitHub Actions CI"] --> DockerHub
  GitHub -->|"OIDC + SSM Run Command"| EC2
  DockerHub --> EC2
  Terraform --> AWS["VPC, ALB, ASG"]
  AWS --> ALB
  AWS --> EC2
  K8s["Kubernetes manifests"] -. optional local deployment .-> Cluster["kind / Minikube"]
```

## Run locally with Docker Compose

1. Copy `.env.example` to `.env`. Replace the sample PostgreSQL password, JWT
   secret, and Grafana password with unique random values. Keep `.env` private;
   it is ignored by Git.
2. Build the application and start the services:

   ```bash
   docker compose up --build --detach --wait --wait-timeout 300
   docker compose ps
   ```

3. Open `http://localhost:8080` or check the API through the gateway:

   ```bash
   curl -fsS http://localhost:8080/api/users/health
   curl -fsS http://localhost:8080/api/products/health
   curl -fsS http://localhost:8080/api/orders/health
   ```

   Each API health endpoint responds with `{"status":"ok"}`. Grafana is at
   `http://localhost:3000`, Prometheus at `http://localhost:9090`.

Run the end-to-end suite while the Compose stack is up:

```bash
cd tests/e2e
npm ci
npx playwright install --with-deps chromium
PLAYWRIGHT_BASE_URL=http://127.0.0.1:8080 npm test
```

Run service unit tests with Python 3.12 and each service's requirements:

```bash
for service in user-service product-service order-service; do
  python3 -m venv "services/$service/.venv"
  (cd "services/$service" && .venv/bin/python -m pip install -r requirements.txt && .venv/bin/python -m pytest -q)
done
```

`docker compose down` stops the stack and keeps database/monitoring volumes.
`docker compose down --volumes` also permanently removes those volumes and their
data.

## Phase 7: Kubernetes

These manifests use the `ecommerce` namespace, a 5Gi PostgreSQL PVC, and Docker
Hub images accessible to the cluster. Private images need an image pull secret.
Before applying them:

1. Replace `your-dockerhub-username` in the four image references under
   `k8s/` with the Docker Hub account that owns the images published by CI.
2. Replace the placeholder values in `k8s/secret.yaml`. Use a URL-safe
   PostgreSQL password because the services build their database URLs from it.
   Do not commit real credentials.

Start a local Minikube cluster and enable its ingress controller and metrics
server:

```bash
minikube start --driver=docker --cpus=4 --memory=8192
minikube addons enable ingress
minikube addons enable metrics-server
kubectl apply -k k8s
kubectl wait --for=condition=available deployment --all -n ecommerce --timeout=5m
kubectl get pods,services,ingress,hpa -n ecommerce
```

Check the API through the Ingress without editing `/etc/hosts`:

```bash
curl --resolve shop.local:80:$(minikube ip) http://shop.local/api/users/health
curl --resolve shop.local:80:$(minikube ip) http://shop.local/api/products/health
curl --resolve shop.local:80:$(minikube ip) http://shop.local/api/orders/health
```

Each successful health request returns `{"status":"ok"}`. To open the site in a
browser, add the output of `minikube ip` followed by `shop.local` to your
machine's hosts file.

Watch the CPU-based HPAs, then generate product-list traffic for three minutes:

```bash
kubectl get hpa -n ecommerce -w
# In another terminal; install hey first with: go install github.com/rakyll/hey@latest
hey -z 180s -c 40 -H "Host: shop.local" http://$(minikube ip)/api/products
```

The three microservice HPAs target 60% of each pod's requested CPU, with 2–6
replicas. Scaling is not guaranteed by a fixed request count: `hey` must create
enough CPU load, and metrics-server must be reporting metrics (`kubectl top
pods -n ecommerce`). PostgreSQL and the frontend do not have HPAs.

Minikube runs locally and does not create AWS charges; it uses the host's CPU
and memory. Deploying these resources to a cloud Kubernetes cluster can incur
compute, storage, and load-balancer costs.

## Phase 8: Terraform on AWS

The Terraform configuration in `terraform/` creates a public VPC with two
subnets, an Application Load Balancer, and an Auto Scaling Group of `t3.micro`
EC2 instances. Each EC2 instance runs the Docker Compose application stack.

### Prepare credentials and inputs

1. In AWS Systems Manager Parameter Store, create two **SecureString**
   parameters, encrypted with the AWS-managed `alias/aws/ssm` key:
   - `/ecommerce/prod/db_password` — use at least 16 URL-safe characters
     (`A-Z`, `a-z`, `0-9`, `.`, `_`, `~`, or `-`).
   - `/ecommerce/prod/jwt_secret` — use a random secret of at least 32
     URL-safe characters.
   The EC2 instance role can read only these parameter names. The secret values
   are not embedded in Terraform user data or state.
2. Configure AWS CLI credentials locally with an IAM identity allowed to
   create the VPC, EC2, ELB, Auto Scaling, IAM role/profile, and related
   resources.
3. Create the image-tag parameter as a non-secret **String** before the first
   Terraform apply. It starts at `latest`; the CD workflow updates it to each
   successful commit SHA:

   ```bash
   aws ssm put-parameter \
     --name /ecommerce/prod/image_tag \
     --type String \
     --value latest \
     --overwrite \
     --region us-east-1
   ```

   Change the name or region if your Terraform variables use different values.
4. Ensure the four Docker Hub images (`user-service`, `product-service`,
   `order-service`, and `frontend`) are public. The bootstrap does not log in
   to Docker Hub.
5. Create an EC2 key pair in the region you will use, then create the ignored
   local file `terraform/terraform.tfvars` with your own values:

   ```hcl
   aws_region        = "us-east-1"
   dockerhub_username = "your-dockerhub-username"
   ssh_allowed_cidr  = "YOUR_PUBLIC_IPV4/32"
   ssh_key_name      = "your-existing-ec2-key-pair"
   ```

   Replace the example values. Keep `terraform.tfvars` and Terraform state
   private; both are excluded from Git.

### Plan and deploy

```bash
cd terraform
terraform init
terraform fmt -check
terraform validate
terraform plan
terraform apply
terraform output -raw alb_dns_name
```

Open `http://<alb_dns_name>` in a browser. The ALB forwards port 80 to the
gateway container, and its target group uses `/health` to check each EC2
instance. First boot takes a few minutes while the instance installs Docker,
retrieves the two SecureString values, pulls the images, and waits for Compose
health checks. Terraform also creates the GitHub OIDC deployment role and
outputs the values needed to configure it:

```bash
terraform output -raw autoscaling_group_name
terraform output -raw image_tag_parameter_name
terraform output -raw github_deploy_role_arn
```

### What the resources do

- **VPC, public subnets, internet gateway, route table:** provide two
  internet-routable networks in separate Availability Zones.
- **Security groups:** expose HTTP on the ALB to the internet; allow instance
  HTTP only from the ALB security group; restrict SSH to `ssh_allowed_cidr`.
- **ALB, target group, listener:** accept HTTP, check `/health`, and forward
  requests only to healthy instances.
- **Launch Template:** selects the latest Amazon Linux 2023 x86_64 AMI, sets
  `t3.micro`, attaches the SSH key and an instance role for the required SSM
  parameters and Systems Manager, and uses user data to install Docker/Compose
  and launch the app.
- **Auto Scaling Group:** keeps one instance initially, can grow to three, and
  registers its instances in the ALB target group.
- **Target-tracking policy:** when average instance CPU stays above the 50%
  target, Auto Scaling adds capacity; when CPU is below target and a scale-in
  is safe, it removes capacity. AWS adjusts gradually using its scaling
  cooldowns and instance warm-up, so it is not an instantaneous threshold.

**Important demo limitation:** every ASG instance runs its own PostgreSQL
container and local volume. If the ASG scales out, requests can reach separate
databases, so user/order data is not shared; instance replacement also loses
that instance's database volume. This is suitable only for demonstrating the
requested Terraform resources, not production. A real multi-instance design
needs a shared managed database (for example RDS) and stateless app instances.

## Phase 10: Security scanning and SonarQube

The GitHub Actions CI workflow builds each of the four application images for
Trivy scanning and scans the Terraform configuration. A **CRITICAL** finding
fails its scan job, and SARIF reports of the blocking findings are uploaded as
short-lived workflow artifacts. Image publishing waits for tests, E2E, and both
security jobs.

SonarQube analysis is optional. If `SONAR_HOST_URL` is configured as a GitHub
Actions variable and `SONAR_TOKEN` as a secret, CI runs the scan and waits for
the quality gate. To run SonarQube locally, first raise Linux's
`vm.max_map_count` if required by the host, then start the optional Compose
profile:

```bash
sudo sysctl -w vm.max_map_count=524288
docker compose --profile sonarqube up --detach --wait sonarqube
```

Open `http://localhost:9000`, sign in with the initial `admin` / `admin`
credentials, and change the password immediately. A GitHub-hosted CI runner
cannot access a SonarQube server bound to your local machine; configure a
reachable hosted server if you want CI analysis.

### Security review and hardening

- **Already in place:** application Dockerfiles use build/runtime stages and
  non-root users; the frontend uses `npm ci`; Terraform keeps database/JWT
  values in SSM SecureString and writes the instance `.env` with restrictive
  permissions; the EC2 role reads only named parameters; GitHub deploys with
  OIDC rather than stored AWS access keys; `.env` and Terraform state files are
  ignored by Git.
- **Images and workflows:** pin base images and GitHub Actions to immutable
  digests/commit SHAs, not moving tags. Rotate the scoped Docker Hub token and
  keep image publishing credentials in the protected GitHub Environment.
- **Containers:** add read-only root filesystems, drop Linux capabilities,
  enable `no-new-privileges`, and set CPU/memory limits where compatible with
  each service. Keep the existing non-root users.
- **AWS network:** the ALB currently accepts public HTTP only. Add ACM-backed
  HTTPS before handling real credentials. Instances are in public subnets;
  move them to private subnets, remove SSH ingress/key-pair access, and use
  Systems Manager Session Manager instead. Restrict broad outbound access with
  VPC endpoints or controlled egress when the project grows.
- **Current Trivy gate:** the first scan correctly failed on `AWS-0054` (no
  HTTPS listener) and `AWS-0104` (unrestricted egress from the ALB and instance
  security groups). These are known demo configuration risks, not scanner
  errors. Do not disable the CRITICAL gate; add HTTPS and controlled egress
  before expecting image publishing and CD to proceed.
- **Monitoring:** cAdvisor is privileged and mounts host filesystems. Keep it
  on trusted hosts and do not publish its port. Monitoring endpoints in the
  Compose file are localhost-bound where they have host ports.
- **Kubernetes:** `k8s/secret.yaml` contains placeholders only. Base64 is not
  encryption; use an external secret manager and enable encryption at rest
  before using real credentials.
- **Terraform state:** local state is not a suitable shared production
  backend. Use an encrypted, versioned remote backend with locking and tightly
  scoped access before team or production use.
- **ASG data model:** every EC2 instance has its own local PostgreSQL volume.
  Scaling beyond one instance does not share user/order data. Use a managed
  shared database such as RDS before treating the ASG as a real multi-instance
  service.

## Phase 11: Continuous deployment

`.github/workflows/cd.yml` runs only after a successful CI workflow triggered
by a push to `main`. Deployment is disabled until the repository variable
`AWS_DEPLOY_ENABLED` is set to `true`. It assumes the Terraform-created role
through GitHub OIDC, writes the successful commit SHA to the SSM image-tag
parameter, then uses SSM Run Command to pull and start that immutable image on
every in-service ASG instance. The command waits for Compose health checks and
attempts to restore the previous image tag if the new containers fail health
checks. Replacements launched later read the latest tag from SSM at boot.

After `terraform apply`, configure these **repository Actions variables** in
GitHub (Settings → Secrets and variables → Actions → Variables):

| Variable | Value |
| --- | --- |
| `AWS_DEPLOY_ENABLED` | `true` (set only after verifying the AWS setup) |
| `AWS_REGION` | The Terraform `aws_region`, for example `us-east-1` |
| `ASG_NAME` | `terraform output -raw autoscaling_group_name` |
| `IMAGE_TAG_PARAMETER_NAME` | `terraform output -raw image_tag_parameter_name` |
| `AWS_DEPLOY_ROLE_ARN` | `terraform output -raw github_deploy_role_arn` |

The existing CI publishing job also needs the `DOCKERHUB_USERNAME` GitHub
Environment with `DOCKERHUB_USERNAME` and `DOCKERHUB_TOKEN` secrets. For
SonarQube, add `SONAR_HOST_URL` as a variable and `SONAR_TOKEN` as a secret.
No AWS access-key secret is required.

This deployment updates containers in place so it does not intentionally
replace the host's PostgreSQL volume. It is not a substitute for shared
database storage: ASG scale-out still creates separate local databases, and a
replacement EC2 instance still has an empty volume. Re-run the workflow with a
known-good image SHA to recover if an in-place rollback itself fails.

## How the DevOps tools are used

- **Git and GitHub:** source control, pull requests, protected CI/CD workflows,
  repository variables, secrets, and downloadable test/security artifacts.
- **Docker and Docker Compose:** reproducible local services, health checks,
  dependencies, persistent development data, and optional monitoring/SonarQube.
- **Kubernetes:** namespace, service discovery, probes, resource limits,
  ingress, and CPU-based HPAs for the three microservices.
- **Terraform and AWS:** repeatable VPC, ALB, security groups, Launch Template,
  Auto Scaling Group, CPU target tracking, SSM parameters, and GitHub OIDC role.
- **GitHub Actions:** service tests, Playwright, image builds/publishing, Trivy,
  optional SonarQube analysis, and gated AWS deployment.
- **Playwright:** browser-level tests for browsing products, authentication,
  checkout/order placement, and gateway health routes.
- **Prometheus and Grafana:** service/host/container metrics, a provisioned
  dashboard, and a 5xx error-rate alert.
- **Trivy and SonarQube:** image and Terraform vulnerability/misconfiguration
  scanning, plus optional source analysis and quality-gate checks.
- **Nginx:** one entry point routes browser traffic to the frontend and API
  paths to the correct FastAPI service.

### Cost and cleanup

`t3.micro` may be free-tier eligible depending on your account and current AWS
terms, but the Application Load Balancer, public IPv4 addresses, and EBS root
volumes can still incur charges. Check current pricing for your region before
applying. Destroy the resources when finished:

```bash
cd terraform
terraform destroy
```

The SecureString parameters are created separately in Parameter Store and are
not deleted by `terraform destroy`; remove them separately if no longer needed.

## Phase 9: Prometheus and Grafana

Monitoring starts with the rest of the Compose stack. Copy `.env.example` to
`.env` if you have not already, then set a unique `GRAFANA_ADMIN_PASSWORD`.
Start or update the stack and wait for its health checks:

```bash
docker compose up --build --detach --wait --wait-timeout 300
```

Open Grafana at `http://localhost:3000` and sign in with
`GRAFANA_ADMIN_USER` and `GRAFANA_ADMIN_PASSWORD` from `.env`. The **E-commerce
Service Overview** dashboard is provisioned automatically. Prometheus is
available at `http://localhost:9090`; check **Status → Targets** to confirm all
six scrape targets are up.

Prometheus scrapes the three FastAPI `/metrics` endpoints, node_exporter host
metrics, and cAdvisor container metrics every 15 seconds. The dashboard shows
request rate, 5xx error rate, p95 request latency, host CPU, host memory, and
the number of containers in the Compose project. The
`HighServiceErrorRate` rule fires after a service
has returned 5xx responses for over 5% of requests for five minutes. It is
visible under Prometheus **Alerts**; notifications are not configured.

Node and container metrics require a Linux Docker host with host cgroups and
Docker Compose labels visible to the exporters. Rootless or nested Docker
setups may leave the container-count panel empty. cAdvisor is privileged and
reads host cgroups and Docker data, so keep these monitoring ports on localhost
and do not expose its endpoint to the internet. Prometheus and Grafana data use
named volumes; remove them along with the app stack only when you want to
discard monitoring history and settings:

```bash
docker compose down --volumes
```
