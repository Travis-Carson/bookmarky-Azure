# ---------------------------------------------------------------------------
# Key Vault holds the Ollama API key (AWS analogue: Secrets Manager).
# Terraform creates the vault but never sees the key:
#
#   You: macOS Keychain ── scripts/ollama-key.sh ──► secret "ollama-api-key"
#        ("Key Vault Secrets Officer", through the vault firewall: admin_cidr only)
#   Container App identity ── "Key Vault Secrets User" (containerapp.tf) ──►
#        Key Vault reference, over the private endpoint (privatelink.vaultcore.azure.net)
#
# Rotate: delete the Keychain item, rerun scripts/ollama-key.sh, then restart
# the app's revision (see README).
# ---------------------------------------------------------------------------

data "azurerm_client_config" "current" {}

resource "azurerm_key_vault" "main" {
  name                = "kv-${local.name}" # globally unique, 3-24 chars
  location            = azurerm_resource_group.main.location
  resource_group_name = azurerm_resource_group.main.name
  tenant_id           = data.azurerm_client_config.current.tenant_id
  sku_name            = "standard"
  tags                = var.tags

  # Azure RBAC for data-plane access, not the older "access policies" model.
  rbac_authorization_enabled = true

  # Soft delete is always on. Keep retention short and purge protection off so
  # this test vault can be destroyed and recreated (see provider features block).
  soft_delete_retention_days = 7
  purge_protection_enabled   = false

  # Public endpoint stays on, but its firewall only admits admin_cidr: that's
  # how Terraform and `az keyvault secret show` reach it from your laptop.
  # The Container App uses the private endpoint below.
  public_network_access_enabled = true
  network_acls {
    default_action = "Deny"
    bypass         = "None"
    ip_rules       = [var.admin_cidr]
  }
}

# --- RBAC ---------------------------------------------------------------------

# Whoever runs Terraform (you) can create, read and rotate secrets, so
# scripts/ollama-key.sh can push the key from your Keychain.
resource "azurerm_role_assignment" "kv_admin" {
  scope                = azurerm_key_vault.main.id
  role_definition_name = "Key Vault Secrets Officer"
  principal_id         = data.azurerm_client_config.current.object_id
}

locals {
  # Name of the secret scripts/ollama-key.sh writes and the Container App reads.
  ollama_api_key_secret = "ollama-api-key"
}

# --- Private endpoint + DNS ------------------------------------------------------

resource "azurerm_private_dns_zone" "keyvault" {
  name                = "privatelink.vaultcore.azure.net"
  resource_group_name = azurerm_resource_group.main.name
  tags                = var.tags
}

resource "azurerm_private_dns_zone_virtual_network_link" "keyvault" {
  name                  = "link-${azurerm_virtual_network.main.name}"
  resource_group_name   = azurerm_resource_group.main.name
  private_dns_zone_name = azurerm_private_dns_zone.keyvault.name
  virtual_network_id    = azurerm_virtual_network.main.id
  registration_enabled  = false
  tags                  = var.tags
}

resource "azurerm_private_endpoint" "keyvault" {
  name                = "pe-kv-${local.name}"
  location            = azurerm_resource_group.main.location
  resource_group_name = azurerm_resource_group.main.name
  subnet_id           = azurerm_subnet.private_endpoints.id
  tags                = var.tags

  private_service_connection {
    name                           = "psc-keyvault"
    private_connection_resource_id = azurerm_key_vault.main.id
    subresource_names              = ["vault"]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "keyvault-dns"
    private_dns_zone_ids = [azurerm_private_dns_zone.keyvault.id]
  }
}
