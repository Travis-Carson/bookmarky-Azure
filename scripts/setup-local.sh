#!/usr/bin/env bash
# Installs the local tooling on macOS with Homebrew: Terraform, Azure CLI, Docker.
set -euo pipefail

if ! command -v brew >/dev/null; then
  echo "Homebrew is required: https://brew.sh" >&2
  exit 1
fi

brew tap hashicorp/tap
brew install hashicorp/tap/terraform azure-cli

if ! command -v docker >/dev/null; then
  # Docker Desktop (free for personal/small business use; check licensing for your org).
  # Alternative: `brew install colima docker docker-compose && colima start`
  brew install --cask docker
  echo "Open Docker Desktop once to finish setup."
fi

if [[ ! -f "$HOME/.ssh/id_ed25519.pub" ]]; then
  echo "Creating SSH key ~/.ssh/id_ed25519 for VM login"
  ssh-keygen -t ed25519 -f "$HOME/.ssh/id_ed25519" -N "" -C "azure-network-lab"
fi

terraform version | head -1
az version --query '"azure-cli"' -o tsv
