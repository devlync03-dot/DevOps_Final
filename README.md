# DevOps_Final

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
2. Ensure the four Docker Hub images (`user-service`, `product-service`,
   `order-service`, and `frontend`) are public. The bootstrap does not log in
   to Docker Hub.
3. Create an EC2 key pair in the region you will use, then create the ignored
   local file `terraform/terraform.tfvars` with your own values:

   ```hcl
   aws_region         = "us-east-1"
   dockerhub_username = "your-dockerhub-username"
   ssh_allowed_cidr   = "YOUR_PUBLIC_IPV4/32"
   ssh_key_name       = "your-existing-ec2-key-pair"
   image_tag          = "latest"
   ```

   Replace the example values. Keep `terraform.tfvars` and Terraform state
   private; both are excluded from Git.
4. Configure AWS credentials locally with an IAM identity allowed to create
   the VPC, EC2, ELB, Auto Scaling, IAM role/profile, and related resources.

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
health checks.

### What the resources do

- **VPC, public subnets, internet gateway, route table:** provide two
  internet-routable networks in separate Availability Zones.
- **Security groups:** expose HTTP on the ALB to the internet; allow instance
  HTTP only from the ALB security group; restrict SSH to `ssh_allowed_cidr`.
- **ALB, target group, listener:** accept HTTP, check `/health`, and forward
  requests only to healthy instances.
- **Launch Template:** selects the latest Amazon Linux 2023 x86_64 AMI, sets
  `t3.micro`, attaches the SSH key and least-privilege SSM read role, and uses
  user data to install Docker/Compose and launch the app.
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
