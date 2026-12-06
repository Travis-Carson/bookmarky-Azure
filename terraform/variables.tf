variable "subscription_id" {
  description = "Azure subscription ID to deploy into."
  type        = string
}

variable "prefix" {
  description = "Short name prefix for all resources (lowercase letters/numbers)."
  type        = string
  default     = "netlab"

  validation {
    condition     = can(regex("^[a-z0-9]{3,12}$", var.prefix))
    error_message = "prefix must be 3-12 lowercase letters or numbers."
  }
}

variable "location" {
  description = "Azure region."
  type        = string
  default     = "eastus2"
}

variable "admin_cidr" {
  description = "Your public IP range in CIDR form (e.g. 203.0.113.8/29). Only this range can reach the Ollama endpoint and the Key Vault firewall."
  type        = string
}

variable "vnet_address_space" {
  description = "Address space for the VNet."
  type        = string
  default     = "10.10.0.0/16"
}

variable "aca_subnet_prefix" {
  description = "Subnet delegated to the Container Apps environment (/27 or larger)."
  type        = string
  default     = "10.10.3.0/24"
}

variable "private_endpoint_subnet_prefix" {
  description = "Subnet for private endpoints (Key Vault)."
  type        = string
  default     = "10.10.2.0/24"
}

variable "min_replicas" {
  description = "1 keeps Ollama warm (billed while idle, at the lower idle rate). 0 scales to zero: near-free when unused, but the first request after idle waits a minute or more."
  type        = number
  default     = 1
}

variable "cors_allowed_origins" {
  description = "Browser origins allowed to call the endpoint (CORS), e.g. \"chrome-extension://<extension id>\". A * wildcard works at either end. Empty = browsers can't call it."
  type        = list(string)
  default     = ["chrome-extension://*", "moz-extension://*", "safari-web-extension://*"]
}

variable "ollama_model" {
  description = "Ollama model pulled when the container starts and served behind Caddy."
  type        = string
  default     = "nomic-embed-text"
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default = {
    project     = "azure-network-lab"
    environment = "test"
    managed_by  = "terraform"
  }
}
