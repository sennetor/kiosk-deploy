#!/usr/bin/env bash
set -euo pipefail

# =============================================================================
# Sparky Kiosk — One-command deployment script
# =============================================================================

COMPOSE_FILE="docker-compose.yml"
ENV_FILE=".env"
ENV_EXAMPLE=".env.example"
CERTS_DIR="./certs"

# ---- Colours ----------------------------------------------------------------
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
info()  { echo -e "${CYAN}[INFO]${NC}  $*"; }
ok()    { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
fail()  { echo -e "${RED}[FAIL]${NC}  $*"; exit 1; }

# ---- 1. Prerequisites -------------------------------------------------------
info "Checking prerequisites..."

command -v docker >/dev/null 2>&1  || fail "Docker is not installed."
docker compose version >/dev/null 2>&1 || fail "Docker Compose v2 is not installed."

if ! docker info 2>/dev/null | grep -qi "nvidia\|gpu"; then
    warn "NVIDIA container runtime not detected. GPU services may fail."
fi

if command -v nvidia-smi >/dev/null 2>&1; then
    GPU_NAME=$(nvidia-smi --query-gpu=name --format=csv,noheader 2>/dev/null | head -1)
    ok "GPU detected: ${GPU_NAME:-unknown}"
else
    warn "nvidia-smi not found — cannot verify GPU."
fi

ARCH=$(uname -m)
if [ "$ARCH" != "aarch64" ] && [ "$ARCH" != "arm64" ]; then
    warn "Architecture is $ARCH — images are built for ARM64 (aarch64)."
fi

ok "Prerequisites OK"

# ---- 2. Docker Hub login ----------------------------------------------------
info "Authenticating with Docker Hub for private images..."
if ! docker info 2>/dev/null | grep -q "Username"; then
    docker login || fail "Docker login failed. You need a valid access token."
fi
ok "Docker authenticated"

# ---- 3. Generate .env -------------------------------------------------------
if [ ! -f "$ENV_FILE" ]; then
    info "No .env found — generating from ${ENV_EXAMPLE}..."
    cp "$ENV_EXAMPLE" "$ENV_FILE"

    read -rp "Docker Hub registry namespace [sparkykiosk]: " REG
    REG=${REG:-sparkykiosk}
    sed -i "s|^DOCKER_REGISTRY=.*|DOCKER_REGISTRY=${REG}|" "$ENV_FILE"

    read -rp "LLM model to use [llama3.2:3b]: " MODEL
    MODEL=${MODEL:-llama3.2:3b}
    sed -i "s|^LLM_MODEL=.*|LLM_MODEL=${MODEL}|" "$ENV_FILE"

    read -rp "Kiosk password (empty = no gate): " PASS
    if [ -n "$PASS" ]; then
        sed -i "s|^KIOSK_PASSWORD=.*|KIOSK_PASSWORD=${PASS}|" "$ENV_FILE"
    fi

    read -rp "Contact email (optional): " EMAIL
    if [ -n "$EMAIL" ]; then
        sed -i "s|^CONTACT_EMAIL=.*|CONTACT_EMAIL=${EMAIL}|" "$ENV_FILE"
    fi

    read -rp "HuggingFace token (for Parakeet model downloads): " HF
    if [ -n "$HF" ]; then
        sed -i "s|^HF_TOKEN=.*|HF_TOKEN=${HF}|" "$ENV_FILE"
    fi

    ok ".env generated — review/edit ${ENV_FILE} before continuing."
    read -rp "Press Enter to continue or Ctrl-C to abort..."
else
    ok "Using existing .env"
fi

# shellcheck disable=SC1091
source "$ENV_FILE"

# ---- 4. Optional self-signed SSL certs --------------------------------------
if [ -z "${SSL_CERT:-}" ] && [ -z "${SSL_KEY:-}" ]; then
    read -rp "Generate self-signed SSL certs? [y/N]: " GEN_SSL
    if [[ "$GEN_SSL" =~ ^[Yy]$ ]]; then
        mkdir -p "$CERTS_DIR"
        openssl req -x509 -newkey rsa:2048 -nodes \
            -keyout "${CERTS_DIR}/key.pem" \
            -out "${CERTS_DIR}/cert.pem" \
            -days 365 \
            -subj "/CN=kiosk.local" 2>/dev/null
        sed -i "s|^SSL_CERT=.*|SSL_CERT=/app/certs/cert.pem|" "$ENV_FILE"
        sed -i "s|^SSL_KEY=.*|SSL_KEY=/app/certs/key.pem|" "$ENV_FILE"
        ok "Self-signed certs generated in ${CERTS_DIR}/"
        # Re-source after changes
        source "$ENV_FILE"
    fi
fi

# ---- 5. Pull and start ------------------------------------------------------
info "Pulling images..."
docker compose pull

info "Starting services..."
docker compose up -d

# ---- 6. Pull LLM model into Ollama ------------------------------------------
info "Waiting for Ollama to become healthy..."
TRIES=0
MAX_TRIES=30
until docker exec kiosk-ollama curl -sf http://localhost:11434/ >/dev/null 2>&1; do
    TRIES=$((TRIES + 1))
    if [ "$TRIES" -ge "$MAX_TRIES" ]; then
        fail "Ollama did not become healthy after ${MAX_TRIES} attempts."
    fi
    sleep 2
done
ok "Ollama is healthy"

LLM_MODEL="${LLM_MODEL:-llama3.2:3b}"
info "Pulling LLM model: ${LLM_MODEL} (this may take a while)..."
docker exec kiosk-ollama ollama pull "${LLM_MODEL}"
ok "Model ${LLM_MODEL} ready"

# ---- 7. Status ---------------------------------------------------------------
echo ""
info "Service status:"
docker compose ps
echo ""

SPARKY_PORT="${SPARKY_PORT:-443}"
if [ -n "${SSL_CERT:-}" ]; then
    PROTO="https"
else
    PROTO="http"
fi

ok "Kiosk is running!"
echo ""
echo -e "  ${CYAN}Sparky UI${NC}:  ${PROTO}://localhost:${SPARKY_PORT}"
echo -e "  ${CYAN}ASR${NC}:        http://localhost:${ASR_PORT:-8080}/health"
echo -e "  ${CYAN}TTS${NC}:        http://localhost:${TTS_PORT:-8000}/health/live"
echo -e "  ${CYAN}Ollama${NC}:     http://localhost:${LLM_PORT:-11434}/"
echo ""
echo "  Logs:  docker compose logs -f"
echo "  Stop:  docker compose down"
echo ""
