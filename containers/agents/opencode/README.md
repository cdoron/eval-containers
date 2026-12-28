# opencode

SST opencode: MIT open-source AI coding agent.

## At a glance

| Field | Value |
|-------|-------|
| Upstream | [sst/opencode](https://github.com/sst/opencode) |
| Version | `1.4.3` |
| Install mechanism | npm (`opencode-ai`) |
| Language runtime | Node.js 22 |

## What it does

opencode is SST's open-source terminal coding agent. It supports arbitrary providers declared in `opencode.json` through the Vercel AI SDK; Eval Containers uses `@ai-sdk/openai-compatible` to register the LiteLLM proxy as a `eval-containers` provider and disables the built-in `anthropic`/`openai` providers so nothing escapes the proxy.

## How Eval Containers runs it

The entrypoint writes `~/.config/opencode/opencode.json` with a `eval-containers` provider (`baseURL: $OPENAI_BASE_URL/v1`), allow-listed permissions for edit/bash/webfetch, `autoshare: false`, and both auto-update and model fetching disabled. It then runs `opencode run --model "eval-containers/$EVAL_MODEL" -- "$TASK"` (the `--` keeps a task prompt that starts with `-` from being parsed as a flag). Dummy `OPENAI_API_KEY` / `ANTHROPIC_API_KEY` are set to silence auth prompts.

## Run-time downloads

The image does not download anything while a task runs:

- **ripgrep**: OpenCode's search tools need a system `rg` (otherwise it downloads one on first use). The image ships a
  pinned, SHA-256-verified static build (`RIPGREP_VERSION`, musl, amd64 and arm64) at `/opt/agent/rg/rg`;
  `install.sh` links it into `/usr/local/bin` only when the benchmark base image has no `rg`, so a benchmark-provided
  one wins. Override the version only together with `RIPGREP_SHA256_AMD64` / `RIPGREP_SHA256_ARM64`.
- **LSP servers**: `OPENCODE_DISABLE_LSP_DOWNLOAD=1` is always set, so no language server is downloaded. Without LSP
  servers the agent does not receive compiler diagnostics after edits (a behaviour difference from stock OpenCode where
  egress allows the download).

## Version

Pinned to `1.4.3` via a single `ARG AGENT_VERSION` at image build time — it
drives the install, the `eval.agent.version` label, and `/opt/agent/VERSION`,
which the combination image reuses so it installs the same version. Immutable
per image; override at build with `build agent --agent-version <x>` per
[RULES.md](../RULES.md) rule 13.

## Files

- `Dockerfile` — builds the agent image
- `README.md` — this file
