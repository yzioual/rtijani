#! /bin/bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

source "$SCRIPT_DIR/installation.sh"
source "$SCRIPT_DIR/setup.sh"

main() {
	# Install docker, k3d, and kubectl
	install_tools
	log_info "All necessary tools were installed and ran successfully."

	# Create a k3d cluster and set up kubectl
	setup_k3d_and_kubectl
	log_info "Created k3d cluster, set up kubectl"

	# Write the NS, setup ArgoCD
	setup_argo_cd
	log_info "Argo CD is set up and the app is deployed"

	# Expose the Argo CD UI on localhost (the app is exposed by the k3d load balancer)
	setup_port_forwarding
	check_app_access

	# the end
	finish
}

main
