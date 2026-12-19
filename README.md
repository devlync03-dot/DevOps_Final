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
