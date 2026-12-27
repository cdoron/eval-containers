# syntax=docker/dockerfile:1
# opencode agent image (SST)
ARG REGISTRY=ghcr.io/exgentic
ARG REGISTRY_SUFFIX=/
FROM ${REGISTRY}/core${REGISTRY_SUFFIX}agent-base-node:latest
ARG AGENT_VERSION=1.4.3
LABEL eval.type="agent"
LABEL eval.agent.name="opencode"
LABEL eval.agent.description="SST opencode open-source AI coding agent"
LABEL eval.agent.runtime="node"
LABEL eval.agent.url="https://github.com/sst/opencode"
LABEL eval.agent.version="${AGENT_VERSION}"
ENV EVAL_AGENT=opencode
RUN npm install -g opencode-ai@${AGENT_VERSION}
# ripgrep: opencode's search tools run a system `rg` and, with none on PATH, download one from
# GitHub on first use. Ship a pinned static build with the agent so runs do not depend on a
# run-time download (it can fail or stall in sandboxes without egress, and it makes runs less
# reproducible); link it only where the base has no rg.
ARG TARGETARCH
ARG RIPGREP_VERSION=14.1.1
RUN set -eu; \
    case "${TARGETARCH:-amd64}" in \
      amd64) rgt=x86_64-unknown-linux-musl ;; \
      arm64) rgt=aarch64-unknown-linux-gnu ;; \
      *) echo "unsupported TARGETARCH ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    mkdir -p /opt/agent/rg /tmp/rg; \
    curl -fsSL --retry 3 "https://github.com/BurntSushi/ripgrep/releases/download/${RIPGREP_VERSION}/ripgrep-${RIPGREP_VERSION}-${rgt}.tar.gz" -o /tmp/rg.tgz; \
    tar -xzf /tmp/rg.tgz -C /tmp/rg --strip-components=1; \
    install -m 0755 /tmp/rg/rg /opt/agent/rg/rg; \
    rm -rf /tmp/rg /tmp/rg.tgz; \
    /opt/agent/rg/rg --version | head -1
RUN cat > /opt/agent/install.sh <<'I' && chmod +x /opt/agent/install.sh && echo "${AGENT_VERSION}" > /opt/agent/VERSION
#!/bin/bash
set -euo pipefail
for b in node npm npx opencode; do [ -e /opt/agent/node/bin/$b ] && ln -sf /opt/agent/node/bin/$b /usr/local/bin/$b || true; done
command -v rg >/dev/null 2>&1 || ln -sf /opt/agent/rg/rg /usr/local/bin/rg
I

RUN cat > /run.sh <<'E' && chmod +x /run.sh
#!/bin/bash
set -euo pipefail
mkdir -p "$HOME/.config/opencode"
# Static OpenAI `user` field -- INERT on the currently-pinned opencode-ai@1.4.3,
# kept only as a forward-compatible no-op pending a version bump. See the
# matching comment in ../opencode-advisory/Dockerfile for the full
# investigation (confirmed end-to-end via live Prometheus end_user label
# that this version never forwards it, regardless of placement) and why this
# exact placement should start working once opencode-ai is bumped past the
# "user" rewrite in packages/core/src/v1/config/provider-options.ts
# (anomalyco/opencode) -- not re-plumbed speculatively; left as-is
# deliberately.
provider_options_extra=""
if [ -n "${EVAL_MODEL_USER:-}" ]; then
  case "$EVAL_MODEL_USER" in
    *[!A-Za-z0-9_.-]*)
      echo "EVAL_MODEL_USER contains invalid characters" >&2
      exit 2
      ;;
  esac
  provider_options_extra=',"user":"'"$EVAL_MODEL_USER"'"'
fi
# Opt-in (EVAL_OPENCODE_HEADLESS_HARDENING=1, set by run-agent for
# terminal-bench-4.1 only): a headless run has no one to answer an "ask"
# permission prompt, so a doom_loop (3x identical repeated tool call) would
# block forever -- allow it outright. LSP servers auto-download on first touch
# of a file type, and task sandboxes without general internet egress would hang
# on that instead of failing fast -- disable it. Off by default so the other
# benchmarks sharing this image keep opencode's stock behavior.
permission_extra=""
run_log_flags=""
if [ "${EVAL_OPENCODE_HEADLESS_HARDENING:-}" = "1" ]; then
  permission_extra=',"doom_loop":"allow"'
  run_log_flags="--print-logs --log-level DEBUG"
  export OPENCODE_DISABLE_LSP_DOWNLOAD=1
fi
cat > "$HOME/.config/opencode/opencode.json" <<CONF
{"\$schema":"https://opencode.ai/config.json","model":"eval-containers/${EVAL_MODEL:-default}","small_model":"eval-containers/${EVAL_MODEL:-default}","disabled_providers":["anthropic","openai"],"provider":{"eval-containers":{"npm":"@ai-sdk/openai-compatible","name":"Eval Containers LiteLLM Proxy","options":{"baseURL":"${OPENAI_BASE_URL:-http://model:4000/v1}","apiKey":"${OPENAI_API_KEY:-sk-proxy}"${provider_options_extra}},"models":{"${EVAL_MODEL:-default}":{"name":"Eval Containers Proxy Model"}}}},"permission":{"edit":"allow","bash":"allow","webfetch":"allow","external_directory":"allow"${permission_extra}},"autoshare":false}
CONF
export OPENAI_API_KEY="${OPENAI_API_KEY:-sk-proxy}"
export ANTHROPIC_API_KEY="${ANTHROPIC_API_KEY:-sk-proxy}"
export OPENCODE_DISABLE_AUTOUPDATE=1
export OPENCODE_DISABLE_MODELS_FETCH=1
# No run-time downloads: LSP servers auto-download on first touch of a file type, which fails in
# sandboxes without internet egress and, where egress exists, changes what the agent sees (LSP
# diagnostics are appended to edit results). (Previously only set for terminal-bench via the opt-in above.)
export OPENCODE_DISABLE_LSP_DOWNLOAD=1
# `--` ends option parsing. DeepSWE's ink-grid-box-layout instruction starts
# with "- Update ..."; without it opencode-ai 1.4.3 treats the task prose as a
# flag, prints usage, and exits 1 without running. Verified with 1.4.3: `run
# -- --help` starts a run with "--help" as the message rather than showing help.
exec opencode run ${run_log_flags} --model "eval-containers/${EVAL_MODEL:-default}" -- "$TASK"
E

ENTRYPOINT ["/run.sh"]
