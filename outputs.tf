output "load_balancer_ip" {
  description = "Public IP address of the global HTTP load balancer."
  value       = google_compute_global_address.lb_ip.address
}

output "load_balancer_url" {
  description = "Convenience URL for accessing the application."
  value       = "http://${google_compute_global_address.lb_ip.address}"
}

output "service_account_email" {
  description = "Service account attached to the MIG instances."
  value       = google_service_account.vm.email
}

