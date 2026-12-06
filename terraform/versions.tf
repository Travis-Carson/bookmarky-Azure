terraform {
  required_version = ">= 1.6"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
    time = {
      source  = "hashicorp/time"
      version = "~> 0.12"
    }
  }

  # Partial config: values come from backend.hcl, written by scripts/bootstrap-azure.sh.
  #   terraform init -backend-config=backend.hcl
  # To use local state instead, comment this block out.
  backend "azurerm" {}
}

provider "azurerm" {
  features {
    key_vault {
      # Test project: free the vault name on destroy so it can be recreated,
      # and recover a soft-deleted vault of the same name instead of failing.
      purge_soft_delete_on_destroy    = true
      recover_soft_deleted_key_vaults = true
    }
    resource_group {
      # Test project: allow `terraform destroy` even if something was added by hand.
      prevent_deletion_if_contains_resources = false
    }
  }
  subscription_id = var.subscription_id
}
