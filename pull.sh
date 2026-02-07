#!/usr/bin/env bash
set -euo pipefail

# =============================================================================
# Sparky Kiosk — Image Pull Script
# Transfer this file to a target machine, then run: ./pull.sh
# =============================================================================

REGISTRY="sennetor"
TAG="v1.0-arm64"

IMAGES=(
    "${REGISTRY}/sparky:${TAG}"
    "${REGISTRY}/parakeet-asr:${TAG}"
    "${REGISTRY}/xtts-server:${TAG}"
    "ollama/ollama:latest"
)

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
info()  { echo -e "${CYAN}[INFO]${NC}  $*"; }
ok()    { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
fail()  { echo -e "${RED}[FAIL]${NC}  $*"; exit 1; }

# ---- Preflight checks -------------------------------------------------------
command -v docker >/dev/null 2>&1 || fail "Docker is not installed."

ARCH=$(uname -m)
if [ "$ARCH" != "aarch64" ] && [ "$ARCH" != "arm64" ]; then
    warn "Architecture is ${ARCH}. Custom images are built for ARM64 (aarch64)."
    read -rp "Continue anyway? [y/N]: " CONT
    [[ "$CONT" =~ ^[Yy]$ ]] || exit 0
fi

# ---- Docker Hub login (needed for private images) ---------------------------
info "Private images require Docker Hub authentication."
info "You'll need the access token provided to you."
echo ""
if docker info 2>/dev/null | grep -q "Username"; then
    ok "Already logged in to Docker Hub"
else
    docker login || fail "Docker login failed."
fi
echo ""

# ---- Pull images -------------------------------------------------------------
FAILED=()
for IMAGE in "${IMAGES[@]}"; do
    info "Pulling ${IMAGE} ..."
    if docker pull "${IMAGE}"; then
        ok "${IMAGE}"
    else
        warn "Failed to pull ${IMAGE}"
        FAILED+=("${IMAGE}")
    fi
    echo ""
done

# ---- Summary -----------------------------------------------------------------
echo ""
echo "=========================================="
if [ ${#FAILED[@]} -eq 0 ]; then
    ok "All images pulled successfully!"
else
    warn "Failed to pull ${#FAILED[@]} image(s):"
    for F in "${FAILED[@]}"; do
        echo "  - ${F}"
    done
fi
echo ""

info "Images on disk:"
docker images --format "  {{.Repository}}:{{.Tag}}\t{{.Size}}" | grep -E "(sennetor|ollama)" || true
echo ""

echo "Next steps:"
echo "  1. Clone the kiosk-deploy repo (or copy docker-compose.yml + .env.example)"
echo "  2. cp .env.example .env  — edit configuration"
echo "  3. docker compose up -d"
echo "  4. docker exec kiosk-ollama ollama pull llama3.2:3b"
echo ""
