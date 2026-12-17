#! /bin/bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/constants.sh"

log_info() {
	echo -e "${GREEN}[INFO]${NC} $1"
}

log_warn() {
	echo -e "${YELLOW}[WARN]${NC} $1"
}

log_error() {
	echo -e "${RED}[ERROR]${NC} $1"
}

command_exists() {
	command -v "$1" >/dev/null 2>&1
}

finish() {
	log_info "Setup completed successfully!"
	log_info "Access Argo CD UI at: https://localhost:$ARGOCD_PORT_LOCAL"
	log_info "Access the app at:    http://localhost:$APP_PORT"
	log_info "Username: admin"
	log_info "Run 'kubectl logs -f -n $ARGOCD_NS -l app.kubernetes.io/part-of=argocd' to see logs"
}
