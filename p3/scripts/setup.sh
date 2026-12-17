#! /bin/bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/display.sh"

create_k3d_cluster() {
	if k3d cluster list | grep -q "$CLUSTER_NAME"; then
		log_info "Cluster '$CLUSTER_NAME' already exists"
		return 0
	fi

	log_info "Creating K3d cluster: $CLUSTER_NAME"
	# Publish the app port on the host through the k3d load balancer.
	# The playground Service is of type LoadBalancer on the same port, so
	# localhost:$APP_PORT keeps working when Argo CD replaces the pod (v1 -> v2).
	k3d cluster create "$CLUSTER_NAME" \
		--agents 2 \
		--servers 1 \
		--wait \
		--port "$APP_PORT:$APP_PORT@loadbalancer"

	log_info "K3d cluster created successfully"
}

setup_kubeconfig() {
	: "${CLUSTER_NAME:?CLUSTER_NAME must be set}"
	local context="k3d-${CLUSTER_NAME}"

	log_info "Setting up kubeconfig..."

	if ! kubectl config get-contexts -o name | grep -Fxq "$context"; then
		log_warn "Context ${context} not found, fetching it from k3d..."
		k3d kubeconfig merge "$CLUSTER_NAME" \
			--kubeconfig-merge-default \
			--kubeconfig-switch-context || return 1
	fi

	kubectl config use-context "$context" || return 1
	log_info "Using context: ${context}"
}

create_ns() {
	log_info "Creating namespaces..."

	for NS in "$ARGOCD_NS" "$DEV_NS"; do
		if kubectl get namespace "$NS" >/dev/null 2>&1; then
			log_info "Namespace '$NS' already exists"
		else
			log_info "Creating namespace '$NS'"
			kubectl create namespace "$NS"
		fi
	done
}

install_argocd() {
	if kubectl get namespace "$ARGOCD_NS" >/dev/null 2>&1 &&
		kubectl get deployment -n "$ARGOCD_NS" argocd-server >/dev/null 2>&1; then
		log_info "Argo CD is already installed"
		return 0
	fi

	log_info "Installing Argo CD..."

	kubectl apply --server-side -n "$ARGOCD_NS" -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml

	log_info "Argo CD manifests applied, and now waiting for Argo CD pods to be ready..."

	sleep 5 # Initial wait before checking pod status

	kubectl wait --for=condition=available deployment \
		-l app.kubernetes.io/part-of=argocd \
		-n "$ARGOCD_NS" \
		--timeout=300s || log_warn "Some pods may not be ready yet"

	log_info "Argo CD pods are ready (or timed out)"
}

verify_argocd_setup() {
	log_info "Verifying deployment..."

	log_info "Cluster nodes:"
	kubectl get nodes

	log_info "Namespaces:"
	kubectl get ns | grep -E "($ARGOCD_NS|$DEV_NS)"

	log_info "Argo CD pods:"
	kubectl get pods -n "$ARGOCD_NS" || log_warn "No pods found in $ARGOCD_NS"
}

setup_k3d_and_kubectl() {
	create_k3d_cluster
	setup_kubeconfig
}

get_argocd_password() {
	log_info "Retrieving Argo CD admin password..."

	ARGOCD_PASSWORD=$(kubectl -n "$ARGOCD_NS" get secret argocd-initial-admin-secret \
		-o jsonpath="{.data.password}" 2>/dev/null | base64 -d || echo "NOT_FOUND")

	if [ "$ARGOCD_PASSWORD" != "NOT_FOUND" ]; then
		log_info "Argo CD admin username: admin"
		log_info "Argo CD admin password: $ARGOCD_PASSWORD"
	else
		log_warn "Could not retrieve Argo CD admin password (may not be ready yet)"
	fi
}

apply_argocd_app() {
	log_info "Applying Argo CD Application..."

	local app_manifest
	app_manifest="$(cd "$SCRIPT_DIR/.." && pwd)/confs/application.yaml"

	if [ ! -f "$app_manifest" ]; then
		log_error "Application manifest not found at $app_manifest"
		return 1
	fi

	kubectl apply -f "$app_manifest"

	log_info "Argo CD Application applied"
}

wait_for_app() {
	log_info "Waiting for Argo CD to sync the app into '$DEV_NS'..."

	for _ in $(seq 1 60); do
		if kubectl get deployment playground -n "$DEV_NS" >/dev/null 2>&1; then
			break
		fi
		sleep 5
	done

	kubectl rollout status deployment/playground -n "$DEV_NS" --timeout=180s ||
		log_warn "Playground app is not ready yet"
}

setup_argo_cd() {
	create_ns
	install_argocd
	verify_argocd_setup
	get_argocd_password
	apply_argocd_app
	wait_for_app
}

setup_port_forwarding() {
	log_info "Setting up port-forwarding..."

	# Only the Argo CD UI uses a port-forward: its pod does not change during
	# the defense. The app is reached through the k3d load balancer instead.
	pkill -f "kubectl port-forward.*argocd-server" || true
	sleep 1

	kubectl port-forward \
		-n "$ARGOCD_NS" \
		svc/argocd-server "$ARGOCD_PORT_LOCAL:$ARGOCD_PORT" >/dev/null 2>&1 &
	local argocd_pf_pid=$!

	log_info "Argo CD UI:     https://localhost:$ARGOCD_PORT_LOCAL (PID: $argocd_pf_pid)"
	sleep 3

	if ! kill -0 "$argocd_pf_pid" 2>/dev/null; then
		log_warn "Argo CD port-forward stopped (is port $ARGOCD_PORT_LOCAL already in use?)"
	fi
}

check_app_access() {
	log_info "Checking the app at http://localhost:$APP_PORT ..."

	# ServiceLB needs a few seconds to open the port on the k3d nodes.
	for _ in $(seq 1 30); do
		if curl -fsS -m 3 "http://localhost:$APP_PORT/" 2>/dev/null; then
			echo
			log_info "Playground app: http://localhost:$APP_PORT"
			return 0
		fi
		sleep 2
	done

	log_warn "App not reachable on localhost:$APP_PORT yet (is svc/playground of type LoadBalancer in '$DEV_NS'?)"
}
