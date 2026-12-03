# Authentication against the Illumio Console Public REST API v3.
#
# Start credentials: API key of a service account with the Owner role, passed as
# TF_VAR_api_username / TF_VAR_api_secret (or in terraform.tfvars).
# Optionally, point credentials_dir to the .credentials directory of
# illumio-api-key-rotation: the newest terraform-sa-*.json found there takes
# precedence, so this project keeps working after that key was rotated.

variable "console_url" {
  description = "URL of the Illumio Console tenant, e.g. https://<subdomain>.illumio.ai"
  type        = string
}

variable "api_username" {
  description = "auth_username of the API key Terraform authenticates with (Owner role)"
  type        = string
  sensitive   = true
  default     = null
}

variable "api_secret" {
  description = "Secret for api_username"
  type        = string
  sensitive   = true
  default     = null
}

variable "credentials_dir" {
  description = "Optional directory with terraform-sa-*.json files (e.g. from illumio-api-key-rotation). If a file exists, it takes precedence over api_username and api_secret."
  type        = string
  default     = null
}

locals {
  api = "/api/public/v3"

  credential_files = var.credentials_dir != null ? sort(fileset(var.credentials_dir, "terraform-sa-*.json")) : []
  file_credentials = length(local.credential_files) > 0 ? jsondecode(file("${var.credentials_dir}/${local.credential_files[length(local.credential_files) - 1]}")) : null
  api_username     = local.file_credentials != null ? local.file_credentials.auth_username : var.api_username
  api_secret       = local.file_credentials != null ? local.file_credentials.secret : var.api_secret
}

provider "restapi" {
  uri      = var.console_url
  username = local.api_username
  password = local.api_secret
  # Take only the id from the POST response; the object is then read back with GET,
  # so server-only fields never end up in the managed data (no drift after create).
  create_returns_object = true
  write_returns_object  = false
  headers               = { "Content-Type" = "application/json", "Accept" = "application/json" }
}
