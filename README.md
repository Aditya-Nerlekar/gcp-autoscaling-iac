# GCP Autoscaling Web Tier (Terraform)

This Terraform project deploys a **scalable and secure web application tier** on Google Cloud Platform (GCP) using a **regional Managed Instance Group (MIG)** behind a **Global External HTTP Load Balancer**.

## Architecture overview

Components created:

- **Default VPC network** (existing): Uses the `default` network in your project.
- **Firewall rules**:
  - Allow **HTTP (80)** from the internet (`0.0.0.0/0`)
  - Allow **Load Balancer proxy + health checks** to instances on **HTTP (80)** (`130.211.0.0/22`, `35.191.0.0/16`)
  - Allow **SSH (22)** only from `var.ssh_allowed_ip`
- **Compute**:
  - Instance Template (Ubuntu 22.04, `e2-medium` by default)
  - Startup script installs and starts **Apache**, and shows the instance hostname on the homepage
  - External IP enabled on instances (per requirement)
- **Regional MIG**:
  - Auto-healing enabled using an HTTP health check
  - Named port `http:80`
- **Autoscaling**:
  - CPU-based scaling with target utilization **60%**
  - Cooldown period **60s**
  - Size range **min 1 / max 5** (configurable)
- **Global External HTTP Load Balancer**:
  - Global IP address
  - Backend service pointing to the MIG
  - URL map → target HTTP proxy → global forwarding rule
- **IAM security**:
  - Dedicated VM service account
  - Least-privilege binding: `roles/compute.viewer`

## ASCII architecture diagram

```
                    +-------------------------------+
                    |        Internet Users         |
                    +-------------------------------+
                                   |
                                   v
                    +-------------------------------+
                    | Global Forwarding Rule :80    |
                    |  -> Target HTTP Proxy         |
                    |  -> URL Map                   |
                    +-------------------------------+
                                   |
                                   v
                    +-------------------------------+
                    |  Backend Service (HTTP)       |
                    |  Health Check (HTTP /)        |
                    +-------------------------------+
                                   |
                                   v
                    +-------------------------------+
                    | Regional MIG (autoscaled)     |
                    |  - Autohealing (health check) |
                    |  - Named port http:80         |
                    +-------------------------------+
                                   |
                                   v
                    +-------------------------------+
                    | VM Instances (Ubuntu 22.04)   |
                    | Apache2 serves hostname page  |
                    +-------------------------------+
```

## How autoscaling works

- The **regional autoscaler** monitors average CPU utilization of the MIG.
- When average CPU exceeds **60%**, it adds instances (up to `max_replicas`).
- When average CPU falls, it removes instances (down to `min_replicas`).
- The **cooldown period** is **60 seconds** to reduce oscillation.

## How security is implemented

- **SSH restriction**: only `var.ssh_allowed_ip` can connect to TCP/22.
- **Load balancer health checks + proxy traffic**: only Google's documented ranges are allowed to reach TCP/80 in the dedicated firewall rule.
- **Least-privilege IAM**: VM instances use a dedicated service account with only `roles/compute.viewer` (demonstrated via `google_project_iam_member`).

## Prerequisites

- Terraform **>= 1.5**
- GCP credentials configured for Terraform:
  - Recommended: `gcloud auth application-default login`
  - Or set `GOOGLE_APPLICATION_CREDENTIALS` to a service account key JSON
- Permissions to create Compute Engine, Load Balancing, and IAM resources in the target project.

## Deployment steps

1. Go to the project directory:

   - `cd gcp-autoscaling-iac`

2. Create a `terraform.tfvars` file:

   - Copy `terraform.tfvars.example` to `terraform.tfvars`
   - Fill in `project_id`, `region`, `zone`, and `ssh_allowed_ip`

3. Run:

```bash
terraform init
terraform plan
terraform apply
```

After apply completes, Terraform prints:

- `load_balancer_ip`
- `load_balancer_url`

Open the URL in a browser to see the hostname served from an instance behind the load balancer.

