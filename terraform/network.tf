# ---------------------------------------------------------------------------
# VNet layout
#   10.10.0.0/16  vnet
#   ├─ 10.10.3.0/24  snet-aca  -> Container Apps environment (delegated to Microsoft.App)
#   └─ 10.10.2.0/24  snet-pe   -> Private endpoints (Key Vault, see keyvault.tf)
#
# The Container Apps environment lives in the VNet so it can reach Key Vault
# over its private endpoint (the vault's public side only admits admin_cidr).
# Inbound traffic doesn't come through the VNet: the environment's managed
# ingress has its own public IP, filtered by the app's IP allowlist.
# ---------------------------------------------------------------------------

resource "azurerm_virtual_network" "main" {
  name                = "vnet-${local.name}"
  location            = azurerm_resource_group.main.location
  resource_group_name = azurerm_resource_group.main.name
  address_space       = [var.vnet_address_space]
  tags                = var.tags
}

resource "azurerm_subnet" "aca" {
  name                 = "snet-aca"
  resource_group_name  = azurerm_resource_group.main.name
  virtual_network_name = azurerm_virtual_network.main.name
  address_prefixes     = [var.aca_subnet_prefix]

  # Workload-profiles environments need a subnet (/27 or larger) delegated to
  # Microsoft.App/environments; Azure places the environment's infrastructure in it.
  delegation {
    name = "aca"
    service_delegation {
      name    = "Microsoft.App/environments"
      actions = ["Microsoft.Network/virtualNetworks/subnets/join/action"]
    }
  }
}

resource "azurerm_subnet" "private_endpoints" {
  name                 = "snet-pe"
  resource_group_name  = azurerm_resource_group.main.name
  virtual_network_name = azurerm_virtual_network.main.name
  address_prefixes     = [var.private_endpoint_subnet_prefix]

  # Lets the NSG below apply to private endpoint traffic.
  private_endpoint_network_policies = "Enabled"
}

# --- NSG: private endpoint subnet -------------------------------------------
# Only the Container Apps subnet may reach the private endpoints on 443.

resource "azurerm_network_security_group" "private_endpoints" {
  name                = "nsg-pe-${local.name}"
  location            = azurerm_resource_group.main.location
  resource_group_name = azurerm_resource_group.main.name
  tags                = var.tags

  security_rule {
    name                       = "allow-https-from-aca-subnet"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "443"
    source_address_prefix      = var.aca_subnet_prefix
    destination_address_prefix = "*"
  }

  security_rule {
    name                       = "deny-all-other-vnet-inbound"
    priority                   = 4000
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = "VirtualNetwork"
    destination_address_prefix = "*"
  }
}

resource "azurerm_subnet_network_security_group_association" "private_endpoints" {
  subnet_id                 = azurerm_subnet.private_endpoints.id
  network_security_group_id = azurerm_network_security_group.private_endpoints.id
}
