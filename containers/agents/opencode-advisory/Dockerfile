# syntax=docker/dockerfile:1
# opencode-advisory agent image (SST opencode + advisory command wiring)
ARG REGISTRY=ghcr.io/exgentic
ARG REGISTRY_SUFFIX=/
FROM ${REGISTRY}/core${REGISTRY_SUFFIX}agent-base-node:latest

ARG AGENT_VERSION=1.4.3
LABEL eval.type="agent"
LABEL eval.agent.name="opencode-advisory"
LABEL eval.agent.description="SST opencode with a configurable native advisory tool"
LABEL eval.agent.runtime="node"
LABEL eval.agent.url="https://github.com/sst/opencode"
LABEL eval.agent.version="${AGENT_VERSION}"
ENV EVAL_AGENT=opencode-advisory

RUN npm install -g opencode-ai@${AGENT_VERSION} @opencode-ai/plugin@${AGENT_VERSION}
# ripgrep: opencode's search tools run a system `rg` and, with none on PATH, download one from
# GitHub on first use. Ship a pinned static build with the agent so runs do not depend on a
# run-time download (it can fail or stall in sandboxes without egress, and it makes runs less
# reproducible); link it only where the base has no rg.
# Pinned static musl builds (ripgrep >= 16 publishes one for arm64 too), verified by SHA-256. Override
# RIPGREP_VERSION only together with both digests. The architecture is detected inside the RUN: $TARGETARCH
# is BuildKit-only and empty under classic Docker/buildah (see core/gosu), and must not default to amd64.
ARG RIPGREP_VERSION=16.0.0
ARG RIPGREP_SHA256_AMD64=54268ab4643c00a290a29b0086066d64b3f56236dd805ec64629a86f9bd29fd0
ARG RIPGREP_SHA256_ARM64=374f1886be881e8e8683d7107278f7af1b6017fda75eb97de71f5783f42b0110
RUN set -eu; \
    arch="$(dpkg --print-architecture 2>/dev/null || uname -m)"; \
    case "$arch" in \
      amd64|x86_64)  rgt=x86_64-unknown-linux-musl;  rgsum="${RIPGREP_SHA256_AMD64}" ;; \
      arm64|aarch64) rgt=aarch64-unknown-linux-musl; rgsum="${RIPGREP_SHA256_ARM64}" ;; \
      *) echo "unsupported architecture: $arch" >&2; exit 1 ;; \
    esac; \
    mkdir -p /opt/agent/rg /tmp/rg; \
    curl -fsSL --retry 3 "https://github.com/BurntSushi/ripgrep/releases/download/${RIPGREP_VERSION}/ripgrep-${RIPGREP_VERSION}-${rgt}.tar.gz" -o /tmp/rg.tgz; \
    echo "${rgsum}  /tmp/rg.tgz" | sha256sum -c -; \
    tar -xzf /tmp/rg.tgz -C /tmp/rg --strip-components=1; \
    install -m 0755 /tmp/rg/rg /opt/agent/rg/rg; \
    rm -rf /tmp/rg /tmp/rg.tgz; \
    /opt/agent/rg/rg --version >/dev/null

RUN apt-get update \
    && apt-get install -y --no-install-recommends python3 python3-venv \
    && rm -rf /var/lib/apt/lists/*

COPY advisory/service/requirements.txt /tmp/advisor-service-requirements.txt
RUN python3 -m venv /opt/agent/advisory/service/.venv \
    && /opt/agent/advisory/service/.venv/bin/pip install --no-cache-dir \
      -r /tmp/advisor-service-requirements.txt \
    && rm /tmp/advisor-service-requirements.txt

COPY advisory /opt/agent/advisory
RUN node --test \
      /opt/agent/advisory/context/session-context.test.mjs \
      /opt/agent/advisory/tools/advisory-http.test.mjs \
      /opt/agent/advisory/intervention/random-router.test.mjs \
      /opt/agent/advisory/intervention/openjev-policy.test.mjs \
      /opt/agent/advisory/intervention/sii-decision-policy.test.mjs \
      /opt/agent/advisory/intervention/fixed-policy.test.mjs
RUN chmod +x /opt/agent/advisory/service/start.sh

RUN cat > /opt/agent/install.sh <<'I' && chmod +x /opt/agent/install.sh && echo "${AGENT_VERSION}" > /opt/agent/VERSION
#!/bin/bash
set -euo pipefail
for b in node npm npx opencode; do [ -e /opt/agent/node/bin/$b ] && ln -sf /opt/agent/node/bin/$b /usr/local/bin/$b || true; done
command -v rg >/dev/null 2>&1 || ln -sf /opt/agent/rg/rg /usr/local/bin/rg
I

RUN cat > /run.sh <<'E' && chmod +x /run.sh
#!/bin/bash
set -euo pipefail
mkdir -p "$HOME/.config/opencode" "$HOME/.config/opencode/tools"
cp /opt/agent/advisory/tools/advisory.ts "$HOME/.config/opencode/tools/advisory.ts"
# opencode's runtime (a separate Bun-compiled binary) ignores NODE_PATH and
# resolves imports by walking node_modules upward from advisory.ts's own dir.
ln -sfn "$(npm root -g)" "$HOME/.config/opencode/tools/node_modules"
instructions=""
plugins=""
agent_config=""
opencode_agent_args=()
base_system_prompt="${EVAL_OPENCODE_BASE_SYSTEM_PROMPT:-}"
executor_prompt="${EVAL_EXECUTOR_SYSTEM_PROMPT:-}"
executor_variant="${EVAL_EXECUTOR_SYSTEM_PROMPT_VARIANT:-}"
executor_position="${EVAL_EXECUTOR_SYSTEM_PROMPT_POSITION:-append}"
model_context_limit="${EVAL_MODEL_CONTEXT_LIMIT:-}"
model_output_limit="${EVAL_MODEL_OUTPUT_LIMIT:-}"
model_limits=""
max_turns="${EVAL_EXECUTOR_MAX_TURNS:-0}"
case "$max_turns" in
  ''|*[!0-9]*)
    echo "opencode-advisory: EVAL_EXECUTOR_MAX_TURNS must be a non-negative integer" >&2
    exit 2
    ;;
esac
advisor_invocation_policy="${EVAL_ADVISOR_INVOCATION_POLICY:-self-initiated}"
advisor_router_port="${EVAL_ADVISOR_ROUTER_PORT:-8012}"
executor_base_url="${OPENAI_BASE_URL:-http://model:4000/v1}"
opencode_base_url="$executor_base_url"
if { [ "$advisor_invocation_policy" = random ] || [ "$advisor_invocation_policy" = openjev ] || [ "$advisor_invocation_policy" = fixed ] || [ "$advisor_invocation_policy" = sii-decision ]; } && \
   { [ -n "$executor_prompt" ] || [ -n "$executor_variant" ]; }; then
  echo "opencode-advisory: platform advisor invocation does not accept an executor system-prompt addition" >&2
  exit 2
fi
case "$executor_position" in
  append|prepend) ;;
  *) echo "opencode-advisory: EVAL_EXECUTOR_SYSTEM_PROMPT_POSITION must be append or prepend" >&2; exit 2;;
esac
if [ -n "$executor_prompt" ] && [ -n "$executor_variant" ]; then
  echo "opencode-advisory: choose either EVAL_EXECUTOR_SYSTEM_PROMPT or EVAL_EXECUTOR_SYSTEM_PROMPT_VARIANT" >&2
  exit 2
fi
if [ -n "$executor_variant" ]; then
  executor_prompt="$(python3 /opt/agent/advisory/resolve-config.py executor_system_prompts "$executor_variant")"
fi
if [ -n "$executor_prompt" ]; then
  printf '%s\n' "$executor_prompt" > "$HOME/.config/opencode/executor-system-prompt.txt"
  if [ "$executor_position" = prepend ]; then
    cp /opt/agent/advisory/plugins/prepend-executor-system-prompt.ts \
      "$HOME/.config/opencode/prepend-executor-system-prompt.ts"
    plugins=',"plugin":["./prepend-executor-system-prompt.ts"]'
  else
    instructions=',"instructions":["/home/agent/.config/opencode/executor-system-prompt.txt"]'
  fi
fi
if [ -n "$base_system_prompt" ]; then
  base_system_prompt_json="$(BASE_SYSTEM_PROMPT="$base_system_prompt" python3 -c 'import json, os; print(json.dumps(os.environ["BASE_SYSTEM_PROMPT"]))')"
  agent_config=',"agent":{"eval-base":{"mode":"primary","prompt":'"$base_system_prompt_json"'}}'
  opencode_agent_args=(--agent eval-base)
fi
# OpenCode's own agent.steps/maxSteps field (built into the opencode-ai
# binary itself, independent of the opencode-advisory intervention router)
# caps agentic iterations: at the limit, OpenCode forces a text-only wrap-up
# response (disables tools) rather than killing the process. Applies to
# every agent regardless of EVAL_ADVISOR_INVOCATION_POLICY, including
# self-initiated, where no intervention router runs. 0 (default) leaves it
# unset -- unbounded, same as upstream OpenCode's own default. Attach to
# whichever primary agent "opencode run" actually uses: the replacement
# "eval-base" agent when EVAL_OPENCODE_BASE_SYSTEM_PROMPT is set, otherwise
# OpenCode's own built-in default primary agent, "build" (confirmed via
# `opencode debug agent build` and a live run's llm-call log line
# `agent=build mode=primary`, both against opencode-ai 1.4.3 -- the exact
# version pinned above).
if [ "$max_turns" -gt 0 ]; then
  if [ -n "$base_system_prompt" ]; then
    agent_config=',"agent":{"eval-base":{"mode":"primary","prompt":'"$base_system_prompt_json"',"steps":'"$max_turns"'}}'
  else
    agent_config=',"agent":{"build":{"steps":'"$max_turns"'}}'
  fi
fi
if [ -n "$model_context_limit" ] || [ -n "$model_output_limit" ]; then
  case "$model_context_limit:$model_output_limit" in
    *[!0-9:]*|:|*:|0:*|*:0)
      echo "opencode-advisory: EVAL_MODEL_CONTEXT_LIMIT and EVAL_MODEL_OUTPUT_LIMIT must both be positive integers" >&2
      exit 2
      ;;
  esac
  if [ "$model_output_limit" -ge "$model_context_limit" ]; then
    echo "opencode-advisory: EVAL_MODEL_OUTPUT_LIMIT must be smaller than EVAL_MODEL_CONTEXT_LIMIT" >&2
    exit 2
  fi
  model_limits=',"limit":{"context":'"$model_context_limit"',"output":'"$model_output_limit"'}'
fi
# Static OpenAI `user` field -- INERT on the currently-pinned opencode-ai@1.4.3,
# kept only as a forward-compatible no-op pending a version bump. Investigated
# 2026-11-28, confirmed end-to-end (verbose run.sh dump + live Prometheus
# end_user label) that this version never actually forwards it:
#   - provider-level "body" (https://opencode.ai/config.json's
#     Config.ProviderEncoded.body): unrecognized by 1.4.3 --
#     `opencode debug config` hard-rejects it ("Unrecognized key: body
#     provider.eval-containers").
#   - "user" stuffed into the existing "options" object (this approach):
#     1.4.3's config schema tolerates the extra key (no validation error),
#     but @ai-sdk/openai-compatible's own OpenAICompatibleProviderSettings
#     interface (packages/openai-compatible/src/openai-compatible-provider.ts
#     in vercel/ai) only reads `headers`/`queryParams`/`baseURL`/`apiKey` --
#     anything else, including `user`, is silently dropped before the
#     request is built. Confirmed opencode.json renders the key correctly
#     (verified live); Prometheus's end_user label stayed unpopulated anyway.
#   Real fix requires bumping opencode-ai past the "user"/"body" rewrite in
#   packages/core/src/v1/config/provider-options.ts (anomalyco/opencode) --
#   pinned 1.4.3 predates it by many minor versions (current latest: 1.19.6).
#   That dedicated `COMPATIBLE_KEYS` set already includes "user", so this
#   exact placement (inside "options") should start working once bumped --
#   not re-plumbed speculatively; left as-is deliberately.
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
case "$advisor_invocation_policy" in
  self-initiated) ;;
  random|openjev|fixed|sii-decision)
    if [ "${EVAL_ADVISOR_CONTEXT_MODE:-agent-provided}" != full-session ]; then
      echo "opencode-advisory: platform advisor invocation requires EVAL_ADVISOR_CONTEXT_MODE=full-session" >&2
      exit 2
    fi
    export EVAL_ADVISOR_EXECUTOR_BASE_URL="$executor_base_url"
    node /opt/agent/advisory/intervention/random-router.mjs &
    advisor_router_pid=$!
    cleanup_router() {
      kill "$advisor_router_pid" 2>/dev/null || true
      wait "$advisor_router_pid" 2>/dev/null || true
    }
    trap cleanup_router EXIT
    for _ in $(seq 1 100); do
      kill -0 "$advisor_router_pid" 2>/dev/null || {
        echo "opencode-advisory: advisor intervention router exited during startup" >&2
        exit 2
      }
      if curl -fsS "http://127.0.0.1:${advisor_router_port}/health" >/dev/null 2>&1; then
        break
      fi
      sleep 0.05
    done
    if ! curl -fsS "http://127.0.0.1:${advisor_router_port}/health" >/dev/null 2>&1; then
      echo "opencode-advisory: advisor intervention router did not become ready" >&2
      exit 2
    fi
    opencode_base_url="http://127.0.0.1:${advisor_router_port}/v1"
    ;;
  *)
    echo "opencode-advisory: EVAL_ADVISOR_INVOCATION_POLICY must be self-initiated, random, openjev, fixed, or sii-decision" >&2
    exit 2
    ;;
esac
# Opt-in (EVAL_OPENCODE_HEADLESS_HARDENING=1, set by run-agent for
# terminal-bench-4.1 only), identical to the plain opencode agent so a
# baseline-vs-advisor comparison on that benchmark isn't confounded: a headless
# run has no one to answer an "ask" prompt, so a doom_loop would block forever
# (allow it). Off by default so other benchmarks keep opencode's stock behavior.
# (LSP downloads are disabled unconditionally, see below.)
permission_extra=""
run_log_flags=""
if [ "${EVAL_OPENCODE_HEADLESS_HARDENING:-}" = "1" ]; then
  permission_extra=',"doom_loop":"allow"'
  run_log_flags="--print-logs --log-level DEBUG"
fi
cat > "$HOME/.config/opencode/opencode.json" <<CONF
{"\$schema":"https://opencode.ai/config.json","model":"eval-containers/${EVAL_MODEL:-default}","small_model":"eval-containers/${EVAL_MODEL:-default}","disabled_providers":["anthropic","openai"],"provider":{"eval-containers":{"npm":"@ai-sdk/openai-compatible","name":"Eval Containers LiteLLM Proxy","options":{"baseURL":"${opencode_base_url}","apiKey":"${OPENAI_API_KEY:-sk-proxy}"${provider_options_extra}},"models":{"${EVAL_MODEL:-default}":{"name":"Eval Containers Proxy Model"${model_limits}}}}},"permission":{"edit":"allow","bash":"allow","webfetch":"allow","external_directory":"allow"${permission_extra}},"autoshare":false${agent_config}${instructions}${plugins}}
CONF

if [ -n "$base_system_prompt" ]; then
  if ! configured_base_system_prompt="$(OPENCODE_CONFIG_PATH="$HOME/.config/opencode/opencode.json" python3 -c 'import json, os; config=json.load(open(os.environ["OPENCODE_CONFIG_PATH"], encoding="utf-8")); print(config.get("agent", {}).get("eval-base", {}).get("prompt", ""), end="")')"; then
    echo "opencode-advisory: could not validate the replacement base system prompt configuration" >&2
    exit 2
  fi
  if [ "$configured_base_system_prompt" != "$base_system_prompt" ]; then
    echo "opencode-advisory: OpenCode did not resolve the requested replacement base system prompt" >&2
    exit 2
  fi
  base_system_prompt_sha256="$(BASE_SYSTEM_PROMPT="$base_system_prompt" python3 -c 'import hashlib, os; print(hashlib.sha256(os.environ["BASE_SYSTEM_PROMPT"].encode()).hexdigest())')"
  echo "opencode-advisory: replacement OpenCode base system prompt active (sha256=$base_system_prompt_sha256)" >&2
fi

export OPENAI_API_KEY="${OPENAI_API_KEY:-sk-proxy}"
export ANTHROPIC_API_KEY="${ANTHROPIC_API_KEY:-sk-proxy}"
export OPENCODE_DISABLE_AUTOUPDATE=1
export OPENCODE_DISABLE_MODELS_FETCH=1
# No run-time downloads: LSP servers auto-download on first touch of a file type, which fails in
# sandboxes without internet egress and, where egress exists, changes what the agent sees (LSP
# diagnostics are appended to edit results). Same as the plain opencode agent, so a baseline-vs-advisor
# comparison is not confounded. (Previously only set for terminal-bench via the opt-in above.)
export OPENCODE_DISABLE_LSP_DOWNLOAD=1
export ADVISORY_GATEWAY_URL="${ADVISORY_GATEWAY_URL:-http://advisor:8001}"

# `--` ends option parsing. DeepSWE's ink-grid-box-layout instruction starts with "- Update ..."; without it
# opencode-ai 1.4.3 treats the task prose as a flag, prints usage, and exits 1 without running. Verified with
# 1.4.3: `run -- --help` starts a run with "--help" as the message rather than showing help.
if [ "$advisor_invocation_policy" != self-initiated ]; then
  rc=0
  opencode run ${run_log_flags} --model "eval-containers/${EVAL_MODEL:-default}" "${opencode_agent_args[@]}" -- "$TASK" &
  opencode_pid=$!
  stop_platform_mode() {
    kill "$opencode_pid" 2>/dev/null || true
    cleanup_router
    exit 143
  }
  trap stop_platform_mode TERM INT
  wait "$opencode_pid" || rc=$?
  exit "$rc"
fi
exec opencode run ${run_log_flags} --model "eval-containers/${EVAL_MODEL:-default}" "${opencode_agent_args[@]}" -- "$TASK"
E

ENTRYPOINT ["/run.sh"]
