# Sparky Kiosk — Manual Setup Guide

## Overview

Sparky is a 4-service voice assistant kiosk that runs entirely on local hardware. This guide walks through manual setup on NVIDIA Jetson or GB10 (ARM64) machines.

```
┌──────────┐    ┌───────────┐    ┌──────────┐    ┌──────────┐
│  Sparky   │───▶│  Parakeet  │    │   XTTS   │    │  Ollama  │
│  (Web UI) │    │   (ASR)    │    │  (TTS)   │    │  (LLM)   │
│  :443     │    │  :8080     │    │  :8000   │    │ :11434   │
└──────────┘    └───────────┘    └──────────┘    └──────────┘
      │               ▲                ▲                ▲
      └───────────────┴────────────────┴────────────────┘
                    kiosk-network (Docker bridge)
```

---

## 1. Prerequisites

| Requirement | Minimum |
|-------------|---------|
| Architecture | ARM64 (aarch64) |
| GPU | NVIDIA with CUDA support |
| NVIDIA Driver | 535+ |
| Docker Engine | 24.0+ |
| NVIDIA Container Toolkit | Installed and configured |
| RAM | 32 GB recommended |
| Disk | 60 GB free (images + model caches) |

### Verify NVIDIA runtime

```bash
# GPU visible?
nvidia-smi

# Docker can see the GPU?
docker run --rm --gpus all nvidia/cuda:12.0-base nvidia-smi
```

If the second command fails, install the NVIDIA Container Toolkit:
```bash
# Add NVIDIA repo
curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey | \
  sudo gpg --dearmor -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
curl -s -L https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list | \
  sed 's#deb https://#deb [signed-by=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg] https://#g' | \
  sudo tee /etc/apt/sources.list.d/nvidia-container-toolkit.list
sudo apt-get update && sudo apt-get install -y nvidia-container-toolkit
sudo nvidia-ctk runtime configure --runtime=docker
sudo systemctl restart docker
```

---

## 2. Pull Private Images

```bash
# Login with the provided access token
docker login -u sennetor

# Pull all images
docker pull sennetor/sparky:v1.0-arm64
docker pull sennetor/parakeet-asr:v1.0-arm64
docker pull sennetor/xtts-server:v1.0-arm64
docker pull ollama/ollama:latest
```

Or use the included `pull.sh` script which does all of the above.

---

## 3. Network Setup

All services communicate over a Docker bridge network. Create it before starting containers if not using docker compose:

```bash
docker network create kiosk-network
```

Services use DNS names on this network:
- `parakeet` → ASR at port 8080
- `xtts` → TTS at port 8000
- `ollama` → LLM at port 11434
- `sparky` → Web UI at port 3000

---

## 4. Ollama — LLM Service

### Start Ollama

```bash
docker run -d \
  --name kiosk-ollama \
  --gpus all \
  --network kiosk-network \
  -p 11434:11434 \
  -v ollama-data:/root/.ollama \
  -e OLLAMA_HOST=0.0.0.0:11434 \
  -e CUDA_VISIBLE_DEVICES=0 \
  --restart unless-stopped \
  ollama/ollama:latest
```

### Recommended Ollama Settings

Set these as environment variables on the Ollama container:

| Variable | Recommended | Purpose |
|----------|-------------|---------|
| `OLLAMA_HOST` | `0.0.0.0:11434` | Listen on all interfaces (required for Docker networking) |
| `CUDA_VISIBLE_DEVICES` | `0` | Which GPU to use. On multi-GPU, spread across devices |
| `OLLAMA_NUM_PARALLEL` | `1` | Concurrent requests. Keep at 1 for kiosk (single user) |
| `OLLAMA_MAX_LOADED_MODELS` | `1` | Models in VRAM. 1 is enough for kiosk use |
| `OLLAMA_FLASH_ATTENTION` | `1` | Enable flash attention for faster inference (if supported) |
| `OLLAMA_KEEP_ALIVE` | `24h` | Keep model loaded in VRAM (avoids reload latency) |

Example with all settings:
```bash
docker run -d \
  --name kiosk-ollama \
  --gpus all \
  --network kiosk-network \
  -p 11434:11434 \
  -v ollama-data:/root/.ollama \
  -e OLLAMA_HOST=0.0.0.0:11434 \
  -e OLLAMA_NUM_PARALLEL=1 \
  -e OLLAMA_MAX_LOADED_MODELS=1 \
  -e OLLAMA_FLASH_ATTENTION=1 \
  -e OLLAMA_KEEP_ALIVE=24h \
  -e CUDA_VISIBLE_DEVICES=0 \
  --restart unless-stopped \
  ollama/ollama:latest
```

### Pull a Model

Wait for Ollama to start, then pull a model:

```bash
# Wait until healthy
until curl -sf http://localhost:11434/ >/dev/null 2>&1; do sleep 2; done

# Pull the model
docker exec kiosk-ollama ollama pull llama3.2:3b
```

### Recommended Models

Sparky uses Ollama's `/api/chat` endpoint with streaming. The system prompt is designed for very short responses (under 300 chars). Pick a model based on your hardware:

| Model | Size | VRAM | Speed | Best For |
|-------|------|------|-------|----------|
| **`llama3.2:3b`** | 2.0 GB | ~3 GB | Very fast | **Default. Best balance for kiosk.** Sub-second TTFT on GB10. |
| `llama3.2:1b` | 1.3 GB | ~2 GB | Fastest | Low-VRAM devices. Slightly less coherent. |
| `gemma3:4b` | 3.3 GB | ~4 GB | Fast | Good alternative. Strong instruction following. |
| `phi4-mini:3.8b` | 2.5 GB | ~4 GB | Fast | Strong reasoning for its size. |
| `mistral:7b` | 4.1 GB | ~6 GB | Moderate | Higher quality, but slower TTFT. |
| `llama3.1:8b` | 4.7 GB | ~7 GB | Moderate | Best quality, needs more VRAM. |

**For kiosk use, `llama3.2:3b` is strongly recommended.** Conversational quality is good, TTFT is sub-second, and it leaves VRAM headroom for ASR + TTS.

To switch models:
```bash
docker exec kiosk-ollama ollama pull gemma3:4b
# Then set LLM_MODEL=gemma3:4b in your .env or Sparky environment
```

### Ollama Tuning via Sparky

Sparky sends these Ollama options per request (configurable in the Settings UI):

| Parameter | Default | Notes |
|-----------|---------|-------|
| `temperature` | `0.7` | Lower (0.3) = more consistent. Higher (0.9) = more creative. |
| `num_predict` | `60` | Max tokens per response. Keep low for kiosk — responses should be quick. |

These are set at the Sparky application level, not in Ollama config.

---

## 5. Parakeet — ASR Service

```bash
docker run -d \
  --name kiosk-parakeet \
  --gpus all \
  --network kiosk-network \
  -p 8080:8080 \
  -v parakeet-models:/root/.cache/torch \
  -v parakeet-hf:/root/.cache/huggingface \
  -e CUDA_VISIBLE_DEVICES=0 \
  -e HF_TOKEN=your_huggingface_token \
  -e PARAKEET_MAX_SPEAKERS=4 \
  -e PARAKEET_LATENCY_MS=80 \
  --restart unless-stopped \
  sennetor/parakeet-asr:v1.0-arm64
```

**Notes:**
- First startup downloads the Whisper model (~3 GB). Subsequent starts use the cached volume.
- `HF_TOKEN` is needed if models are gated on HuggingFace. Get one at https://huggingface.co/settings/tokens
- Healthcheck: `curl http://localhost:8080/health`
- Start period is long (~2 min) due to model loading.

---

## 6. XTTS — TTS Service

```bash
docker run -d \
  --name kiosk-xtts \
  --gpus all \
  --network kiosk-network \
  -p 8000:8000 \
  -v xtts-models:/root/.local/share/tts \
  -e CUDA_VISIBLE_DEVICES=0 \
  -e COQUI_TOS_AGREED=1 \
  --restart unless-stopped \
  sennetor/xtts-server:v1.0-arm64
```

**Notes:**
- `COQUI_TOS_AGREED=1` is required to accept the Coqui TTS terms of service.
- First startup downloads the XTTS v2 model (~2 GB).
- Healthcheck: `curl http://localhost:8000/health/live`
- The default voice ID is `4294c29f0413`. Custom voices can be added via the XTTS voice management API.

---

## 7. Sparky — Web UI & Orchestrator

### Generate SSL Certs (required for browser microphone access)

Browsers require HTTPS for microphone access. Generate self-signed certs:

```bash
mkdir -p certs
openssl req -x509 -newkey rsa:2048 -nodes \
  -keyout certs/key.pem \
  -out certs/cert.pem \
  -days 365 \
  -subj "/CN=kiosk.local"
```

### Start Sparky

```bash
docker run -d \
  --name kiosk-sparky \
  --network kiosk-network \
  -p 443:3000 \
  -v $(pwd)/certs:/app/certs:ro \
  -v sparky-data:/app/data \
  -e ASR_URL=ws://parakeet:8080/ws/transcribe \
  -e LLM_URL=http://ollama:11434 \
  -e TTS_URL=http://xtts:8000 \
  -e LLM_MODEL=llama3.2:3b \
  -e TTS_VOICE_ID=4294c29f0413 \
  -e HOST=0.0.0.0 \
  -e PORT=3000 \
  -e SSL_CERT=/app/certs/cert.pem \
  -e SSL_KEY=/app/certs/key.pem \
  -e KIOSK_PASSWORD="" \
  -e CONTACT_EMAIL="" \
  -e MAX_HISTORY=20 \
  --restart unless-stopped \
  sennetor/sparky:v1.0-arm64
```

**Notes:**
- `ASR_URL`, `LLM_URL`, `TTS_URL` use Docker DNS names — not `localhost`.
- Set `KIOSK_PASSWORD` to gate access. Leave empty to skip the password screen.
- Set `SYSTEM_PROMPT` to override the default assistant persona.
- Healthcheck: `curl http://localhost:3000/health` (use HTTP even if SSL is on — healthcheck is internal).

---

## 8. Verify Everything

```bash
# Check all containers are running
docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"

# Check health endpoints
curl -s http://localhost:11434/         # Ollama: "Ollama is running"
curl -s http://localhost:8080/health    # Parakeet: {"status":"ok",...}
curl -s http://localhost:8000/health/live  # XTTS: health response
curl -sk https://localhost:443/health   # Sparky: {"status":"ok",...}

# Open in browser
# https://<machine-ip>
# (accept self-signed cert warning)
```

### Test the pipeline

1. Open `https://<machine-ip>` in Chrome/Edge (mic requires HTTPS)
2. Accept the self-signed certificate warning
3. If a password is set, enter it
4. Say **"Sparky"** to wake the assistant
5. Ask a question and verify you hear a spoken response

---

## 9. Startup Order

Services should start in this order:

1. **Ollama** — pull the LLM model after it's healthy
2. **Parakeet** — needs GPU, ~2 min model load
3. **XTTS** — needs GPU, ~2 min model load
4. **Sparky** — waits for all three backends

With `docker compose`, the `depends_on` + `service_healthy` conditions handle this automatically. For manual `docker run`, start them in order and wait for each healthcheck.

---

## 10. GPU Memory Budget

On a single GPU, all four services share VRAM. Approximate usage:

| Service | VRAM (approx) |
|---------|---------------|
| Ollama (llama3.2:3b) | ~3 GB |
| Parakeet (Whisper) | ~2 GB |
| XTTS v2 | ~2 GB |
| **Total** | **~7 GB** |

This fits comfortably on the GB10's GPU. If using a larger LLM (7B+), monitor with:
```bash
watch -n1 nvidia-smi
```

On multi-GPU systems, spread services across GPUs using `CUDA_VISIBLE_DEVICES`:
```
Ollama:   CUDA_VISIBLE_DEVICES=0
Parakeet: CUDA_VISIBLE_DEVICES=1
XTTS:     CUDA_VISIBLE_DEVICES=1
```

---

## Troubleshooting

| Problem | Solution |
|---------|----------|
| Container exits immediately | Check `docker logs <name>`. Usually missing GPU access. |
| "CUDA out of memory" | Use a smaller LLM model, or spread across GPUs. |
| Sparky shows "degraded" health | One of the backends isn't healthy yet. Wait for model loading. |
| Browser won't enable mic | Must use HTTPS. Generate SSL certs (step 7). |
| Slow first response | Model is loading into VRAM. Set `OLLAMA_KEEP_ALIVE=24h` to keep it warm. |
| Parakeet model download fails | Check `HF_TOKEN` is set and valid. Some models are gated. |
| "Connection refused" from Sparky | Backends must be on the same Docker network. Check `docker network inspect kiosk-network`. |
| Want to change the LLM | `docker exec kiosk-ollama ollama pull <model>`, then set `LLM_MODEL` env on Sparky and restart it. |
