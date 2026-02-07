# Sparky Kiosk — Deployment

A self-contained voice assistant kiosk powered by local AI. Four services orchestrated with Docker Compose, designed for NVIDIA Jetson / GB10 (ARM64) hardware.

## Architecture

| Service | Image | Port | Purpose |
|---------|-------|------|---------|
| **Sparky** | `sparky` | 443 (→3000) | Web UI + conversation orchestrator |
| **Parakeet** | `parakeet-asr` | 8080 | Real-time speech-to-text (NVIDIA NeMo) |
| **XTTS** | `xtts-server` | 8000 | Text-to-speech (Coqui XTTS) |
| **Ollama** | `ollama/ollama` | 11434 | LLM inference |

All services communicate over a Docker bridge network using DNS service names.

## Quick Start

### Prerequisites

- NVIDIA GPU with driver installed
- Docker Engine with [NVIDIA Container Toolkit](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/install-guide.html)
- Docker Compose v2
- Docker Hub access token (provided to you for private image access)
- ARM64 (aarch64) architecture

### Deploy

```bash
git clone https://github.com/sparkykiosk/kiosk-deploy.git
cd kiosk-deploy
./deploy.sh
```

The script will:
1. Verify prerequisites (Docker, GPU, architecture)
2. Authenticate with Docker Hub
3. Generate `.env` interactively from `.env.example`
4. Optionally create self-signed SSL certificates
5. Pull all images and start services
6. Download the LLM model into Ollama
7. Print health status and access URLs

### Manual Setup

```bash
cp .env.example .env
# Edit .env with your values
docker login
docker compose pull
docker compose up -d
# Wait for Ollama, then pull the model:
docker exec kiosk-ollama ollama pull llama3.2:3b
```

## Configuration

All settings are in `.env`. See `.env.example` for the full reference.

| Variable | Default | Description |
|----------|---------|-------------|
| `DOCKER_REGISTRY` | `sparkykiosk` | Docker Hub namespace |
| `LLM_MODEL` | `llama3.2:3b` | Ollama model name |
| `TTS_VOICE_ID` | `4294c29f0413` | XTTS speaker ID |
| `KIOSK_PASSWORD` | *(empty)* | Password gate (empty = disabled) |
| `CONTACT_EMAIL` | *(empty)* | Feedback email shown on gate page |
| `HF_TOKEN` | *(empty)* | HuggingFace token for Parakeet models |
| `SSL_CERT` / `SSL_KEY` | *(empty)* | Paths to TLS cert/key inside container |
| `SYSTEM_PROMPT` | *(built-in)* | Override the assistant persona |
| `*_CUDA_DEVICES` | `0` | GPU assignment per service |
| `*_PORT` | varies | Host port mappings |

### SSL / HTTPS

Place your certificate and key in `./certs/` (mounted read-only into the Sparky container). Set `SSL_CERT` and `SSL_KEY` in `.env` to paths like `/app/certs/cert.pem`. The deploy script can also generate self-signed certs for you.

## Operations

```bash
# View logs
docker compose logs -f
docker compose logs -f sparky

# Restart a single service
docker compose restart sparky

# Stop everything
docker compose down

# Stop and remove volumes (model caches will need re-download)
docker compose down -v

# Update images
docker compose pull && docker compose up -d
```

## Troubleshooting

| Symptom | Fix |
|---------|-----|
| `service_healthy` timeout | GPU models take 1–3 min to load. Check `docker compose logs <service>`. |
| Ollama model pull fails | Ensure internet access. Try `docker exec kiosk-ollama ollama pull <model>` manually. |
| "No GPU" errors | Verify `nvidia-smi` works on host and NVIDIA Container Toolkit is installed. |
| Browser mic blocked | HTTPS is required for microphone access. Use SSL certs or the self-signed option. |
| Password gate not showing | `KIOSK_PASSWORD` is empty — the gate is skipped. Set a password in `.env`. |
