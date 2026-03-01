#!/bin/bash

export DEBIAN_FRONTEND=noninteractive

echo "Startup script started..."

# Wait for network to stabilize
sleep 30

# Retry apt update until success
until apt-get update -y; do
  echo "apt update failed, retrying..."
  sleep 5
done

# Install apache
apt-get install -y apache2

# Enable and start apache
systemctl enable apache2
systemctl start apache2

# Create test page
echo "Hello from $(hostname)" > /var/www/html/index.html

echo "Startup script completed successfully."