# azure-network-lab

An Ollama embedding service (`nomic-embed-text`) on **Azure Container Apps**,
reachable from your home network only, behind HTTPS and an API key that you own.

```
 your home IP range (admin_cidr)
        │ HTTPS (managed, publicly trusted certificate)
        ▼
 Container Apps ingress ── IP allowlist ── (built-in load balancer, managed by Azure)
        │ :8080
┌─ vnet 10.10.0.0/16 ─────────────────────────────────────────────────────┐
│  snet-aca 10.10.3.0/24 (delegated to Microsoft.App)                     │
│   ┌─ replica ──────────────────────────────────────────┐                │
│   │ caddy :8080 (API key, endpoint allowlist)          │                │
│   │   └─► ollama 127.0.0.1:11434 (nomic-embed-text)    │                │
│   └────────────────────────────────────────────────────┘                │
│        │ Key Vault reference (user-assigned identity), 443              │
│        ▼                                                                │
│  snet-pe 10.10.2.0/24 (nsg-pe: 443 from snet-aca only)                  │
│   Private endpoint ─► Key Vault (secret "ollama-api-key";               │
│                       public side admits admin_cidr only)               │
└─────────────────────────────────────────────────────────────────────────┘
  Private DNS zone privatelink.vaultcore.azure.net linked to the vnet
```

| Piece | What |
|---|---|
| `terraform/network.tf` | VNet, Container Apps subnet, private endpoint subnet + NSG |
| `terraform/containerapp.tf` | Identity, Container Apps environment, the app (ollama + caddy) |
| `terraform/keyvault.tf` | Key Vault (RBAC, firewall, private endpoint + DNS) holding the API key |
| `app/Caddyfile` | API key check and endpoint allowlist (used in Azure and locally) |
| `app/docker-compose.yml` | Local test of the same two containers |
| `scripts/` | Tool install, one-time Azure bootstrap, `ollama-key.sh` (Keychain → Key Vault) |
| `docs/` | OpenAPI spec and the Swagger UI page Caddy serves at `/docs` |

There's no VM, load balancer, SSH or cloud-init: Azure runs the containers,
the HTTPS endpoint and its certificate.

## How it's secured

1. **IP allowlist** on the Container Apps ingress: only `admin_cidr` gets in.
2. **HTTPS** with a certificate Azure manages (`*.azurecontainerapps.io`). No
   CA files to install; plain HTTP is redirected.
3. **API key:** Caddy requires `Authorization: Bearer <key>` (401 otherwise) and
   answers 503 to everything if no key is configured.
4. **Endpoint allowlist:** `/api/embed`, `/api/embeddings`, `/v1/embeddings`,
   `/api/tags`, `/api/version`, `/api/show`. Model pull/delete return 404.
5. **Ollama listens on 127.0.0.1 only:** just Caddy, in the same replica, reaches it.

**The API key is yours.** It lives in your macOS Keychain; `scripts/ollama-key.sh`
pushes it to Key Vault. The app reads it as a Key Vault reference with its
managed identity over the private endpoint. Terraform never sees the key.

## 1. Install tools (macOS)

```sh
scripts/setup-local.sh      # terraform, azure-cli, docker
```

## 2. Bootstrap the subscription (once)

```sh
scripts/bootstrap-azure.sh eastus2
```

Logs in, registers resource providers, creates `rg-tfstate` + a storage account
for Terraform state, and writes `terraform/backend.hcl` and `terraform/terraform.tfvars`.

Set `admin_cidr` in `terraform.tfvars` to the range you connect from. Some ISPs
use several addresses; check with
`for i in 1 2 3 4 5; do curl -s https://api.ipify.org; echo; done`.

## 3. Deploy

The app reads the key from Key Vault when it's created, so on a fresh deploy
create the vault first, push the key, then deploy the rest:

```sh
cd terraform
terraform init -backend-config=backend.hcl
terraform apply -target=azurerm_role_assignment.kv_admin    # vault + your access
../scripts/ollama-key.sh                                     # Keychain -> Key Vault
terraform plan -out tfplan && terraform apply tfplan
```

The first start pulls the Ollama image and the model, so give it a few minutes.

## 4. Use it

```sh
curl -H "Authorization: Bearer $(security find-generic-password -s azure-network-lab -a ollama-api-key -w)" \
  $(terraform -chdir=terraform output -raw ollama_url)/api/embed \
  -d '{"model":"nomic-embed-text","input":"hello world"}'
```

OpenAI-compatible clients: base URL `<ollama_url>/v1`, API key from the Keychain.

API docs: open `<ollama_url>/docs` in a browser (Swagger UI, served by Caddy).
Click **Authorize**, paste the key, then "Try it out" on any endpoint. The page
and the spec need no key, but are still behind the IP allowlist. The spec is
[docs/openapi.yaml](docs/openapi.yaml) (OpenAPI 3); it can also be imported into
Postman or Insomnia.

## Day to day

| Task | How |
|---|---|
| Show the key | `security find-generic-password -s azure-network-lab -a ollama-api-key -w` |
| Rotate the key | `security delete-generic-password -s azure-network-lab -a ollama-api-key`, `scripts/ollama-key.sh`, then restart (below) |
| Restart (picks up a new key) | `az containerapp revision restart -g <rg> -n <app> --revision $(az containerapp show -g <rg> -n <app> --query properties.latestRevisionName -o tsv)` |
| Logs | `az containerapp logs show -g <rg> -n <app> --container ollama --follow` (or `--container caddy`) |
| Shell in a container | `az containerapp exec -g <rg> -n <app> --container ollama` |
| Home IP range changed | Update `admin_cidr`, `terraform apply` (ingress allowlist + vault firewall) |
| Save money when idle | `min_replicas = 0` in `terraform.tfvars` (first request after idle waits a minute or more) |

`<rg>` and `<app>`: `terraform output resource_group` and `terraform output container_app_name`.

Changing `app/Caddyfile` and applying creates a new revision; Container Apps
switches traffic once it's running.

## Run locally

```sh
cd app
cp .env.example .env
docker compose up -d
docker compose exec ollama ollama pull nomic-embed-text
curl -H "Authorization: Bearer change-me-local-only" http://localhost:8080/api/tags
```

## Cost and teardown

Rough cost with `min_replicas = 1` (2 vCPU / 4 GiB always on, at the cheaper
idle rate when not serving): on the order of $50–150/mo depending on use, minus
the Container Apps monthly free grant. With `min_replicas = 0`, close to $0 when
unused. Private endpoint ~$7/mo, Key Vault and state storage pennies. Check the
Azure pricing calculator for your region.

```sh
cd terraform && terraform destroy
```

The Keychain item and `rg-tfstate` are not managed by Terraform. Delete them by
hand if you're done for good: `az group delete -n rg-tfstate`, and
`security delete-generic-password -s azure-network-lab -a ollama-api-key`.


OLLAMA TEST

GET URL: `terraform -chdir=terraform output -raw ollama_url`


curl -X POST `URL`/api/embed \
  -H "Authorization: Bearer SECRET" \
  -H "Content-Type: application/json" \
  -d '{"model": "nomic-embed-text", "input": "hello world"}'