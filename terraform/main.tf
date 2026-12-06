resource "random_string" "suffix" {
  length  = 5
  special = false
  upper   = false
}

locals {
  name = "${var.prefix}-${random_string.suffix.result}"

  # Browser origins for Caddy's CORS check, as one anchored regex: dots are
  # literal, * matches within the host part. Empty list -> ^$ (matches nothing).
  cors_origin_regex = length(var.cors_allowed_origins) == 0 ? "^$" : format("^(%s)$", join("|", [
    for o in var.cors_allowed_origins : replace(replace(o, ".", "\\."), "*", "[^/]*")
  ]))
}

resource "azurerm_resource_group" "main" {
  name     = "rg-${local.name}"
  location = var.location
  tags     = var.tags
}
