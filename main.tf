locals {
  network_name = "default"
  instance_tag = "web"
}

# Reference the existing default VPC network (required).
data "google_compute_network" "default" {
  name = local.network_name
}

#
# Enable required APIs (keeps "one command" apply behavior).
#
# Enable the Compute Engine API (needed for networking/compute/LB resources).
resource "google_project_service" "compute" {
  project            = var.project_id
  service            = "compute.googleapis.com"
  disable_on_destroy = false
}

# Enable the IAM API (needed for service accounts and IAM bindings).
resource "google_project_service" "iam" {
  project            = var.project_id
  service            = "iam.googleapis.com"
  disable_on_destroy = false
}

#
# IAM: service account for VMs with least privilege (compute.viewer).
#
# Dedicated service account attached to instances in the MIG.
resource "google_service_account" "vm" {
  depends_on   = [google_project_service.iam]
  account_id   = "web-mig-vm-sa"
  display_name = "Service account for web MIG instances"
}

# Least-privilege IAM binding: grant compute.viewer to the VM service account.
resource "google_project_iam_member" "vm_compute_viewer" {
  depends_on = [google_project_service.iam]
  project    = var.project_id
  role       = "roles/compute.viewer"
  member     = "serviceAccount:${google_service_account.vm.email}"
}

#
# Networking: firewall rules in default VPC.
#
# Allow HTTP from the internet (as requested).
resource "google_compute_firewall" "allow_http_internet" {
  depends_on = [google_project_service.compute]
  name       = "allow-http-internet"
  network    = data.google_compute_network.default.self_link

  direction = "INGRESS"

  allow {
    protocol = "tcp"
    ports    = ["80"]
  }

  source_ranges = ["0.0.0.0/0"]
  target_tags   = [local.instance_tag]
}

# Allow Google Cloud Load Balancer proxy + health check ranges to reach instances on HTTP.
resource "google_compute_firewall" "allow_lb_healthcheck" {
  depends_on = [google_project_service.compute]
  name       = "allow-lb-healthcheck"
  network    = data.google_compute_network.default.self_link

  direction = "INGRESS"

  allow {
    protocol = "tcp"
    ports    = ["80"]
  }

  # External HTTP(S) Load Balancer health checks + proxy ranges.
  source_ranges = [
    "130.211.0.0/22",
    "35.191.0.0/16",
  ]

  target_tags = [local.instance_tag]
}

# Restrict SSH to a configurable CIDR.
resource "google_compute_firewall" "allow_ssh_restricted" {
  depends_on = [google_project_service.compute]
  name       = "allow-ssh-restricted"
  network    = data.google_compute_network.default.self_link

  direction = "INGRESS"

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }

  source_ranges = [var.ssh_allowed_ip]
  target_tags   = [local.instance_tag]
}

#
# Compute: instance template (Ubuntu 22.04, e2-medium by default) with Apache via startup script.
#
# Look up the current Ubuntu 22.04 LTS image from Canonical's public image project.
data "google_compute_image" "ubuntu_2204" {
  family  = "ubuntu-2204-lts"
  project = "ubuntu-os-cloud"
}

# Instance template used by the MIG (includes startup script and external IP).
resource "google_compute_instance_template" "web" {
  depends_on = [
    google_project_service.compute,
    google_service_account.vm,
    google_project_iam_member.vm_compute_viewer,
  ]

  lifecycle {
    create_before_destroy = true
  }

  name_prefix  = "web-template-"
  machine_type = var.machine_type

  tags = [local.instance_tag]

  disk {
    auto_delete  = true
    boot         = true
    disk_size_gb = 10
    disk_type    = "pd-balanced"
    source_image = data.google_compute_image.ubuntu_2204.self_link
  }

  network_interface {
    network = data.google_compute_network.default.self_link

    # Enable external IP (required).
    access_config {}
  }

  service_account {
    email  = google_service_account.vm.email
    scopes = ["https://www.googleapis.com/auth/compute.readonly"]
  }

  metadata_startup_script = file("${path.module}/startup.sh")
}

#
# Health check used by both load balancer and MIG auto-healing.
#
# HTTP health check against "/" on port 80.
resource "google_compute_health_check" "http" {
  depends_on = [google_project_service.compute]
  name       = "web-http-healthcheck"

  timeout_sec        = 5
  check_interval_sec = 5

  healthy_threshold   = 2
  unhealthy_threshold = 2

  http_health_check {
    port         = 80
    request_path = "/"
  }
}

#
# GCP can return "resourceNotReady" briefly after creating a health check.
# This small wait makes the deployment reliably one-shot with `terraform apply`.
#
resource "time_sleep" "after_health_check" {
  depends_on      = [google_compute_health_check.http]
  create_duration = "30s"
}

#
# Managed Instance Group (regional) with auto-healing and named ports.
#
# Regional MIG manager that creates/updates VMs from the instance template.
resource "google_compute_region_instance_group_manager" "web" {
  depends_on = [google_project_service.compute]
  name       = "web-mig"
  region     = var.region

  base_instance_name = "web"

  distribution_policy_zones = [var.zone]

  version {
    instance_template = google_compute_instance_template.web.self_link
  }

  named_port {
    name = "http"
    port = 80
  }

  auto_healing_policies {
    health_check      = google_compute_health_check.http.id
    initial_delay_sec = 60
  }
}

#
# Autoscaling based on CPU utilization.
#
# Regional autoscaler that scales the MIG based on average CPU.
resource "google_compute_region_autoscaler" "web" {
  depends_on = [google_project_service.compute]
  name       = "web-mig-autoscaler"
  region     = var.region
  target     = google_compute_region_instance_group_manager.web.id

  autoscaling_policy {
    min_replicas    = var.min_replicas
    max_replicas    = var.max_replicas
    cooldown_period = 60

    cpu_utilization {
      target = 0.6
    }
  }
}

#
# Global External HTTP Load Balancer
# Internet -> Forwarding Rule -> Target HTTP Proxy -> URL Map -> Backend Service -> MIG
#
# Reserve a global external IP for the load balancer.
resource "google_compute_global_address" "lb_ip" {
  depends_on = [google_project_service.compute]
  name       = "web-lb-ip"
}

# Backend service that points to the MIG and uses the HTTP health check.
resource "google_compute_backend_service" "web" {
  name       = "web-backend-service"

  protocol              = "HTTP"
  port_name             = "http"
  load_balancing_scheme = "EXTERNAL"

  depends_on = [
    google_project_service.compute,
    time_sleep.after_health_check,
  ]

  health_checks = [google_compute_health_check.http.id]

  backend {
    group           = google_compute_region_instance_group_manager.web.instance_group
    balancing_mode  = "UTILIZATION"
    capacity_scaler = 1.0
  }
}

# URL map routing all traffic to the backend service.
resource "google_compute_url_map" "web" {
  depends_on      = [google_project_service.compute]
  name            = "web-url-map"
  default_service = google_compute_backend_service.web.id
}

# Target HTTP proxy used by the global forwarding rule.
resource "google_compute_target_http_proxy" "web" {
  depends_on = [google_project_service.compute]
  name       = "web-http-proxy"
  url_map    = google_compute_url_map.web.id
}

# Global forwarding rule that exposes HTTP (80) to the internet.
resource "google_compute_global_forwarding_rule" "web" {
  depends_on = [google_project_service.compute]
  name       = "web-http-forwarding-rule"

  ip_address = google_compute_global_address.lb_ip.address
  port_range = "80"
  target     = google_compute_target_http_proxy.web.id
}

