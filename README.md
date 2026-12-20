0# DevOps_Final

## Project overview

A learning project for a three-tier e-commerce application. The Next.js
frontend is served through an Nginx gateway; the gateway routes API calls to
three FastAPI services. PostgreSQL stores each service's data in a separate
database. Run the application with Docker Compose or deploy it to a local
Minikube cluster. No cloud account is required for this architecture.

```mermaid
flowchart LR
  Browser --> LocalGateway["Compose Nginx gateway"]
  LocalGateway --> Frontend["Next.js frontend"]
  LocalGateway --> Users["FastAPI user-service"]
  LocalGateway --> Products["FastAPI product-service"]
  LocalGateway --> Orders["FastAPI order-service"]
  Browser --> Ingress["Minikube Ingress"]
  Ingress --> K8sFrontend["Frontend service"]
  Ingress --> Users
  Ingress --> Products
  Ingress --> Orders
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
  DockerHub --> Cluster["Local Minikube"]
  Ansible --> Cluster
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

These manifests use the `ecommerce` namespace, a 5Gi PostgreSQL PVC, and public
Docker Hub images. Private images need an image pull secret. Before applying:

1. The four image references use the Docker Hub namespace `kaleem830`; change
   them if you publish images under a different account.
2. Replace the placeholder values in `k8s/secret.yaml` locally. Use a URL-safe
   PostgreSQL password because the services build their database URLs from it.
   Do not commit real credentials.

Start a local Minikube cluster and enable its ingress controller and metrics
server:

```bash
minikube start --driver=docker --cpus=4 --memory=8192
minikube addons enable ingress
minikube addons enable metrics-server
minikube kubectl -- apply -k k8s
minikube kubectl -- wait --for=condition=available deployment --all -n ecommerce --timeout=5m
minikube kubectl -- get pods,services,ingress,hpa -n ecommerce
```

Check the API through the Ingress without editing `/etc/hosts`:

```bash
MINIKUBE_IP="$(minikube ip)"
curl --fail --show-error --resolve "shop.local:80:${MINIKUBE_IP}" http://shop.local/api/users/health
curl --fail --show-error --resolve "shop.local:80:${MINIKUBE_IP}" http://shop.local/api/products/health
curl --fail --show-error --resolve "shop.local:80:${MINIKUBE_IP}" http://shop.local/api/orders/health
curl --fail --show-error --resolve "shop.local:80:${MINIKUBE_IP}" http://shop.local/api/products
```

Each successful health request returns `{"status":"ok"}`; the products request
returns the seeded product list. To open the site in a browser, add the output
of `minikube ip` followed by `shop.local` to your machine's hosts file.

Watch the CPU-based HPAs, then generate product-list traffic for three minutes:

```bash
minikube kubectl -- get hpa -n ecommerce -w
# In another terminal; install hey first with: go install github.com/rakyll/hey@latest
hey -z 180s -c 40 -H "Host: shop.local" http://$(minikube ip)/api/products
```

The three microservice HPAs target 60% of each pod's requested CPU, with 2–6
replicas. Scaling is not guaranteed by a fixed request count: `hey` must create
enough CPU load, and metrics-server must be reporting metrics
(`minikube kubectl -- top pods -n ecommerce`). PostgreSQL and the frontend do
not have HPAs.

Minikube runs locally and uses the host's CPU, memory, and disk. It does not
provision cloud infrastructure.

## Phase 8: CI and local release automation

GitHub Actions runs the unit tests, Playwright end-to-end tests, Ansible syntax
check, and Trivy critical-vulnerability scans for the four application images.
On a successful push to `main`, it publishes each image to Docker Hub with both
the 40-character commit SHA and the `latest` tag.

Configure the GitHub Environment named `DOCKERHUB_USERNAME` with these secrets:

| Secret | Value |
| --- | --- |
| `DOCKERHUB_USERNAME` | Your Docker Hub username (`kaleem830`) |
| `DOCKERHUB_TOKEN` | A Docker Hub access token |

No AWS account, AWS access keys, or AWS deployment workflow are used.

After applying the Kubernetes manifests once, use Ansible from the repository
root to release the exact image version produced by a successful CI run:

```bash
sudo apt update
sudo apt install -y ansible
ansible-playbook --syntax-check ansible/deploy.yml
ansible-playbook ansible/deploy.yml -e "image_tag=YOUR_40_CHARACTER_COMMIT_SHA"
```

Ansible refuses to run unless the current context is Minikube and the supplied
tag is a full commit SHA. It first verifies that all four image tags exist in
Docker Hub, then updates the deployments and waits for each rollout to finish.
A manual release is continuous delivery with a human promotion step;
GitHub-hosted runners cannot directly reach Minikube running on your laptop.

## Phase 10: Security scanning and SonarQube

The GitHub Actions CI workflow builds each application image for Trivy
scanning. A **CRITICAL** vulnerability fails its scan job, and SARIF reports
are uploaded as short-lived workflow artifacts. Image publishing waits for
tests, E2E, Ansible syntax validation, and image security scans.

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
  non-root users; the frontend uses `npm ci`; `.env` is ignored by Git; CI
  scans application images for critical vulnerabilities before publishing.
- **Images and workflows:** pin base images and GitHub Actions to immutable
  digests/commit SHAs, not moving tags. Rotate the scoped Docker Hub token and
  keep image publishing credentials in the protected GitHub Environment.
- **Containers:** add read-only root filesystems, drop Linux capabilities,
  enable `no-new-privileges`, and set CPU/memory limits where compatible with
  each service. Keep the existing non-root users.
- **Monitoring:** cAdvisor is privileged and mounts host filesystems. Keep it
  on trusted hosts and do not publish its port. Monitoring endpoints in the
  Compose file are localhost-bound where they have host ports.
- **Kubernetes:** `k8s/secret.yaml` contains placeholders only. Base64 is not
  encryption; use an external secret manager and enable encryption at rest
  before using real credentials.

## Phase 11: Manual release to Minikube

The GitHub-hosted CI workflow builds and publishes immutable commit-SHA images
to Docker Hub. After CI succeeds on `main`, copy the full commit SHA from that
workflow run and execute the Ansible release command in Phase 8. This keeps
deployment local and avoids exposing your Minikube API or credentials to a
hosted runner.

## How the DevOps tools are used

- **Git and GitHub:** source control, pull requests, protected CI/CD workflows,
  repository variables, secrets, and downloadable test/security artifacts.
- **Docker and Docker Compose:** reproducible local services, health checks,
  dependencies, persistent development data, and optional monitoring/SonarQube.
- **Kubernetes:** namespace, service discovery, probes, resource limits,
  ingress, and CPU-based HPAs for the three microservices.
- **Ansible:** repeatable local release of tested Docker Hub images to
  Minikube, with a context check and rollout verification.
- **GitHub Actions:** service tests, Playwright, image builds/publishing, Trivy,
  Ansible syntax validation, and optional SonarQube analysis.
- **Playwright:** browser-level tests for browsing products, authentication,
  checkout/order placement, and gateway health routes.
- **Prometheus and Grafana:** service/host/container metrics, a provisioned
  dashboard, and a 5xx error-rate alert.
- **Trivy and SonarQube:** image vulnerability scanning, plus optional source
  analysis and quality-gate checks.
- **Nginx:** one entry point routes browser traffic to the frontend and API
  paths to the correct FastAPI service.

### Cost and cleanup

This local Minikube architecture does not create AWS charges. Minikube uses
your computer's CPU, memory, and disk. Stop it when finished with
`minikube stop`; `minikube delete` removes the local cluster and its data.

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
