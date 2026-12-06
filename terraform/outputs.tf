output "resource_group" {
  value = azurerm_resource_group.main.name
}

output "ollama_url" {
  description = "Public HTTPS endpoint (managed certificate). Only admin_cidr gets in; send Authorization: Bearer <key>."
  value       = "https://${azurerm_container_app.ollama.ingress[0].fqdn}"
}

output "container_app_name" {
  value = azurerm_container_app.ollama.name
}

output "container_app_outbound_ips" {
  value = azurerm_container_app.ollama.outbound_ip_addresses
}

output "key_vault_name" {
  value = azurerm_key_vault.main.name
}
