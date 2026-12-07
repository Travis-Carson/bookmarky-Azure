# ---------------------------------------------------------------------------
# Ollama on Azure Container Apps (AWS analogue: App Runner / ECS Fargate with
# the load balancer built in).
#
#   your /29 ──HTTPS──► Container Apps ingress (managed TLS cert, IP allowlist)
#                          │ :8080 plain HTTP
#                          ▼
#   one replica:   caddy :8080 (API key + endpoint allowlist) ──► ollama 127.0.0.1:11434
#                  (sidecars share the replica's network, like containers in a pod)
#
# The API key is a Key Vault reference: Container Apps reads the secret with a
# user-assigned identity over the vault's private endpoint and injects it into
# Caddy as OLLAMA_API_KEY. Stock images only, no registry: the Caddyfile is
# passed in an environment variable and the model is pulled when Ollama starts.
# ---------------------------------------------------------------------------

# --- Identity that reads the key ------------------------------------------------
# User-assigned (not system-assigned) so it exists, and has its role, before the
# app is created: Container Apps checks the Key Vault reference at creation.

resource "azurerm_user_assigned_identity" "ollama" {
  name                = "id-ollama-${local.name}"
  location            = azurerm_resource_group.main.location
  resource_group_name = azurerm_resource_group.main.name
  tags                = var.tags
}

resource "azurerm_role_assignment" "ollama_kv_secrets" {
  scope                = azurerm_key_vault.main.id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.ollama.principal_id
}

# New role assignments take a minute or two to reach Key Vault's data plane.
resource "time_sleep" "ollama_kv_rbac" {
  create_duration = "90s"
  depends_on      = [azurerm_role_assignment.ollama_kv_secrets]
}

# --- Environment ------------------------------------------------------------------
# Workload-profiles environment (Consumption profile: pay per use) in snet-aca.
# External: the managed ingress gets a public IP. Azure creates its load
# balancer and proxies in a managed resource group named ME_<env>_<rg>_<region>.

resource "azurerm_container_app_environment" "main" {
  name                           = "cae-${local.name}"
  location                       = azurerm_resource_group.main.location
  resource_group_name            = azurerm_resource_group.main.name
  infrastructure_subnet_id       = azurerm_subnet.aca.id
  internal_load_balancer_enabled = false
  tags                           = var.tags

  workload_profile {
    name                  = "Consumption"
    workload_profile_type = "Consumption"
  }

  # The environment resolves the vault's hostname through the VNet, so the
  # private DNS zone must be linked before the app first reads the secret.
  depends_on = [
    azurerm_private_endpoint.keyvault,
    azurerm_private_dns_zone_virtual_network_link.keyvault,
  ]
}

# --- The app ------------------------------------------------------------------------

resource "azurerm_container_app" "ollama" {
  name                         = "ca-ollama-${local.name}"
  resource_group_name          = azurerm_resource_group.main.name
  container_app_environment_id = azurerm_container_app_environment.main.id
  revision_mode                = "Single"
  workload_profile_name        = "Consumption"
  tags                         = var.tags

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.ollama.id]
  }

  # Versionless reference: Container Apps picks up new versions (rotation)
  # within ~30 minutes; running replicas see them after a restart.
  secret {
    name                = "ollama-api-key"
    key_vault_secret_id = "${azurerm_key_vault.main.vault_uri}secrets/${local.ollama_api_key_secret}"
    identity            = azurerm_user_assigned_identity.ollama.id
  }

  ingress {
    external_enabled           = true
    target_port                = 8080 # Caddy
    transport                  = "auto"
    allow_insecure_connections = false # HTTP is redirected to HTTPS

    ip_security_restriction {
      name             = "home"
      description      = "admin_cidr: the only source allowed in"
      action           = "Allow"
      ip_address_range = var.admin_cidr
    }

    traffic_weight {
      latest_revision = true
      percentage      = 100
    }
  }

  template {
    # min 1 keeps the model warm. 0 = scale to zero (≈ free when idle), but the
    # first request after idle waits for the image + model (a minute or more).
    min_replicas = var.min_replicas
    max_replicas = 1

    # Consumption profile: CPU/memory across all containers must be a valid
    # pair (1 vCPU : 2 GiB). Here 2 vCPU / 4 GiB in total.
    container {
      name   = "ollama"
      image  = "docker.io/ollama/ollama:latest"
      cpu    = 1.75
      memory = "3.5Gi"

      # Start the server, wait for it, pull the model (into ephemeral storage,
      # so once per replica start), then keep the server in the foreground.
      command = ["/bin/sh", "-c"]
      args    = ["ollama serve & until ollama list >/dev/null 2>&1; do sleep 1; done; ollama pull \"$OLLAMA_MODEL\"; wait"]

      env {
        # Loopback only: just Caddy, in the same replica, can reach Ollama.
        name  = "OLLAMA_HOST"
        value = "127.0.0.1:11434"
      }
      env {
        name  = "OLLAMA_MODEL"
        value = var.ollama_model
      }
    }

    container {
      name   = "caddy"
      image  = "docker.io/library/caddy:2"
      cpu    = 0.25
      memory = "0.5Gi"

      # Stock image: write the Caddyfile and the API docs (Swagger UI page +
      # OpenAPI spec, served at /docs) from env vars, then run Caddy.
      command = ["/bin/sh", "-c"]
      args = [join(" && ", [
        "mkdir -p /srv",
        "printf '%s' \"$CADDYFILE\" > /etc/caddy/Caddyfile",
        "printf '%s' \"$SWAGGER_HTML\" > /srv/swagger.html",
        "printf '%s' \"$OPENAPI_SPEC\" > /srv/openapi.yaml",
        "exec caddy run --config /etc/caddy/Caddyfile --adapter caddyfile",
      ])]

      env {
        name  = "CADDYFILE"
        value = file("${path.module}/../app/Caddyfile")
      }
      env {
        name  = "SWAGGER_HTML"
        value = file("${path.module}/../docs/swagger.html")
      }
      env {
        name  = "OPENAPI_SPEC"
        value = file("${path.module}/../docs/openapi.yaml")
      }
      env {
        name  = "OLLAMA_UPSTREAM"
        value = "127.0.0.1:11434"
      }
      env {
        # One anchored regex for Caddy's header_regexp matcher, e.g.
        # ["chrome-extension://*"] -> ^(chrome-extension://[^/]*)$
        name  = "CORS_ORIGIN_REGEX"
        value = local.cors_origin_regex
      }
      env {
        name        = "OLLAMA_API_KEY"
        secret_name = "ollama-api-key"
      }

      # Probes (≈ ECS/ALB health checks). Ollama listens on loopback only, so
      # these go to Caddy; /healthz proxies to Ollama, so "ready" means both
      # are up. A revision that never gets ready doesn't take traffic.

      # ≈ health check grace period: allow up to ~100s to come up.
      startup_probe {
        transport               = "HTTP"
        port                    = 8080
        path                    = "/healthz"
        interval_seconds        = 10
        failure_count_threshold = 10
      }

      # ≈ ALB target group health check: only route traffic when this passes.
      readiness_probe {
        transport               = "HTTP"
        port                    = 8080
        path                    = "/healthz"
        interval_seconds        = 10
        failure_count_threshold = 3
      }

      # ≈ ECS container health check: restart Caddy if it stops accepting
      # connections. TCP only, so an Ollama hiccup doesn't restart Caddy.
      liveness_probe {
        transport               = "TCP"
        port                    = 8080
        interval_seconds        = 10
        failure_count_threshold = 3
      }
    }
  }

  depends_on = [time_sleep.ollama_kv_rbac]
}
