#!/usr/bin/env bash
# One-time setup for a brand-new Azure subscription:
#   1. Log in and pick the subscription
#   2. Register the resource providers this project uses
#   3. Create a storage account for Terraform remote state
#   4. Write terraform/backend.hcl and a starter terraform/terraform.tfvars
#
# Usage: scripts/bootstrap-azure.sh [location]
set -euo pipefail

LOCATION="${1:-eastus2}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TF_DIR="$ROOT/terraform"

if ! az account show >/dev/null 2>&1; then
  az login
fi

echo "Subscriptions available:"
az account list --query "[].{name:name, id:id, default:isDefault}" -o table
read -r -p "Subscription ID to use (blank = current default): " SUB
if [[ -n "$SUB" ]]; then az account set --subscription "$SUB"; fi
SUB="$(az account show --query id -o tsv)"
echo "Using subscription $SUB"

echo "Registering resource providers (can take a few minutes on a new subscription)..."
for ns in Microsoft.Network Microsoft.Storage Microsoft.KeyVault Microsoft.App; do
  az provider register --namespace "$ns" --wait >/dev/null
  echo "  $ns registered"
done

# --- Terraform state storage ---------------------------------------------------
STATE_RG="rg-tfstate"
# Storage account names: 3-24 lowercase alphanumerics, globally unique.
SUFFIX="$(echo -n "$SUB" | shasum | cut -c1-8)"
STATE_SA="sttfstate${SUFFIX}"
STATE_CONTAINER="tfstate"

az group create -n "$STATE_RG" -l "$LOCATION" --tags managed_by=bootstrap-script -o none
az storage account create \
  -n "$STATE_SA" -g "$STATE_RG" -l "$LOCATION" \
  --sku Standard_LRS --kind StorageV2 \
  --min-tls-version TLS1_2 --allow-blob-public-access false \
  -o none
az storage account blob-service-properties update \
  --account-name "$STATE_SA" -g "$STATE_RG" \
  --enable-versioning true --enable-delete-retention true --delete-retention-days 7 \
  -o none
az storage container create -n "$STATE_CONTAINER" --account-name "$STATE_SA" --auth-mode login -o none 2>/dev/null \
  || az storage container create -n "$STATE_CONTAINER" --account-name "$STATE_SA" --auth-mode key -o none

cat > "$TF_DIR/backend.hcl" <<EOF
resource_group_name  = "$STATE_RG"
storage_account_name = "$STATE_SA"
container_name       = "$STATE_CONTAINER"
key                  = "azure-network-lab.tfstate"
EOF
echo "Wrote $TF_DIR/backend.hcl"

if [[ ! -f "$TF_DIR/terraform.tfvars" ]]; then
  MYIP="$(curl -fsS https://api.ipify.org || true)"
  cat > "$TF_DIR/terraform.tfvars" <<EOF
subscription_id = "$SUB"
location        = "$LOCATION"
admin_cidr      = "${MYIP:-0.0.0.0}/32"
EOF
  echo "Wrote $TF_DIR/terraform.tfvars (admin_cidr = ${MYIP:-UNKNOWN}/32 — check it)"
fi

echo
echo "Next:"
echo "  cd terraform"
echo "  terraform init -backend-config=backend.hcl"
echo "  terraform plan -out tfplan && terraform apply tfplan"
