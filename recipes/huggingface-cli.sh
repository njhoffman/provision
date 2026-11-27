#!/usr/bin/env bash
# huggingface-cli: Hugging Face hub client.
# https://huggingface.co/docs/huggingface_hub
#
# Login reads HUGGINGFACE_TOKEN (from ~/.secrets). Useful env: HF_HOME (default
# ~/.cache/huggingface), HF_HUB_OFFLINE=1, HF_HUB_DISABLE_TELEMETRY=1,
# HF_HUB_ENABLE_HF_TRANSFER=1 (needs hf_transfer); full list:
# https://huggingface.co/docs/huggingface_hub/package_reference/environment_variables
#
# Python: hf_hub_download(repo_id=..., filename=...); HfApi().create_repo / upload_file
#
# llama.cpp (https://github.com/ggml-org/llama.cpp): cmake --build build --config Release,
# then ./llama-server -m models/<model>.gguf -c 2048 and
#   curl -s localhost:8080/completion -H 'Content-Type: application/json' -d '{"prompt":"...","n_predict":128}'
# Other code models looked at: fauxpilot, bigcode starcoder + evaluation-harness, replit-code-v1-3b, quivr.

install() {
  uv tool install 'huggingface_hub[cli]'
}

configure() {
  if [[ -n ${HUGGINGFACE_TOKEN:-} ]]; then
    huggingface-cli login --token "$HUGGINGFACE_TOKEN"
  else
    echo "set HUGGINGFACE_TOKEN in ~/.secrets, then: huggingface-cli login --token \"\$HUGGINGFACE_TOKEN\""
  fi
}
