# CUDA-runtime image for GPU stages (trainer, smoke). 05-infrastructure.md §2.
# Non-root uid 1000, uv-installed deps incl. the `train` extra (torch/transformers/
# peft/bitsandbytes/accelerate), src/tuner installed. Never bakes data or credentials.
#
# Ubuntu 24.04's base CUDA runtime satisfies requires-python>=3.11 with its stock
# python3 (3.12) -- no deadsnakes/PPA needed, unlike the 22.04-based tags.
# CUDA line tracks the one the locked torch wheels bundle (uv.lock: nvidia-cuda-runtime
# 13.2.x). Driver floor and the start-up check that enforces it: 05 §3.
FROM nvidia/cuda:13.2.1-runtime-ubuntu24.04@sha256:4c17c2e7474ca1d470428b25e87e95756f51e7da3b663859894a03bc5a7ebdae

# Replaces the base's NVIDIA_REQUIRE_CUDA (cuda>=13.2 or driver windows 535/570/580/590) so
# the container refuses to start on exactly the drivers below the documented floor. Keep in
# step with the floor in 05 §3 and docs/00-getting-started.md (INF-U-020).
ENV NVIDIA_REQUIRE_CUDA="driver>=580"

RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
       python3 python3-venv python3-pip \
    && rm -rf /var/lib/apt/lists/*

# The nvidia/cuda:*-ubuntu24.04 base images ship a default non-root `ubuntu` user
# already sitting on uid/gid 1000 (Canonical's own Ubuntu 24.04 base-image policy) --
# a plain `useradd --uid 1000` fails outright ("UID 1000 is not unique", exit 4)
# against this specific base, unlike python:3.11-slim (base.Dockerfile), which ships
# no such user (T15/INF-S-020 finding: this build had never actually been run for
# real before T15). Remove it first so `tuner` can claim uid/gid 1000 instead --
# still exactly one non-root uid-1000 user in the final image, just renamed.
RUN userdel -r ubuntu \
    && useradd --create-home --uid 1000 --shell /usr/sbin/nologin tuner

WORKDIR /app

COPY pyproject.toml uv.lock README.md ./
COPY src/ src/
COPY scripts/ scripts/

RUN pip install --no-cache-dir --break-system-packages uv==0.13.7 \
    && uv sync --frozen --no-dev --extra train \
    && chown -R tuner:tuner /app

ENV PATH="/app/.venv/bin:${PATH}"
USER tuner

ENTRYPOINT ["tuner"]
