#!/usr/bin/env bash
# Create the Ollama API key in the macOS Keychain (first run only) and push it
# to Key Vault, where the VM picks it up.
#
# Usage: scripts/ollama-key.sh
set -euo pipefail
cd "$(dirname "$0")/../terraform"

KEY="$(security find-generic-password -s azure-network-lab -a ollama-api-key -w 2>/dev/null || true)"
if [[ -z "$KEY" ]]; then
  KEY="$(openssl rand -hex 32)"
  security add-generic-password -s azure-network-lab -a ollama-api-key -w "$KEY"
  echo "Created a new key in the Keychain"
fi

az keyvault secret set --vault-name "$(terraform output -raw key_vault_name)" \
  --name ollama-api-key --value "$KEY" -o none
echo "Pushed to Key Vault"
