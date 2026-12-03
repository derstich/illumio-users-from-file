# Create Illumio Console users from a file via POST /api/public/v3/users.
#
# Users come from var.users (HCL map) and/or var.users_csv_file (CSV). Both are
# keyed by e-mail address; on duplicates the HCL entry wins.
#
# - Adding a user creates it. Local users receive an invitation e-mail.
# - Changing first_name, last_name or roles updates it (PUT /users/{id}).
# - type (local/external) is only set on creation. If it differs later, the
#   check "user_type" warns; change it in the Console or remove and re-add the user.
# - Removing a user from the input DELETES the user in the Console.
# - Existing users can be adopted with terraform import (see README).

variable "users" {
  description = "Users keyed by e-mail address"
  type = map(object({
    first_name = string
    last_name  = string
    type       = optional(string, "local")
    roles = list(object({
      role  = string
      scope = optional(list(object({ type = string, value = string })), [])
    }))
  }))
  default = {}

  validation {
    condition     = alltrue([for u in values(var.users) : contains(["local", "external"], u.type)])
    error_message = "type must be \"local\" or \"external\"."
  }
  validation {
    condition     = alltrue([for u in values(var.users) : length(u.roles) > 0])
    error_message = "Every user needs at least one role."
  }
}

variable "users_csv_file" {
  description = "Optional CSV file with columns email,first_name,last_name,roles[,type]. roles: role ids separated by ';' (global scope)."
  type        = string
  default     = null
}

variable "default_user_type" {
  description = "Type for CSV rows without a type column/value"
  type        = string
  default     = "local"
}

locals {
  csv_rows = var.users_csv_file != null ? csvdecode(file(var.users_csv_file)) : []

  csv_users = {
    for r in local.csv_rows : lower(trimspace(r.email)) => {
      first_name = trimspace(r.first_name)
      last_name  = trimspace(r.last_name)
      type       = trimspace(lookup(r, "type", "")) != "" ? trimspace(r.type) : var.default_user_type
      roles      = [for id in split(";", r.roles) : { role = trimspace(id), scope = [] } if trimspace(id) != ""]
    }
  }

  hcl_users = { for email, u in var.users : lower(trimspace(email)) => u }

  all_users = merge(local.csv_users, local.hcl_users)

  roles_and_scopes = {
    for email, u in local.all_users : email => [
      for r in u.roles : { role = { id = r.role }, scope = r.scope }
    ]
  }
}

resource "restapi_object" "user" {
  for_each = local.all_users

  path         = "${local.api}/users"
  id_attribute = "id"

  # Create body (AddUserRequest). Also used to detect drift against GET /users/{id}.
  data = jsonencode({
    first_name       = each.value.first_name
    last_name        = each.value.last_name
    email            = each.key
    type             = each.value.type
    roles_and_scopes = local.roles_and_scopes[each.key]
  })

  # Update body (UpdateUserRequest): email and type can't be updated, roles are wrapped in "items"
  update_method = "PUT"
  update_data = jsonencode({
    first_name       = each.value.first_name
    last_name        = each.value.last_name
    roles_and_scopes = { items = local.roles_and_scopes[each.key] }
  })

  # Fields only the server sets, plus type (only set on creation, see check below).
  # Ignoring them keeps drift detection for first_name, last_name, email and roles.
  ignore_changes_to = [
    "id", "display_name", "deleted", "locked", "managed", "avatar_id",
    "created_at", "created_by", "updated_by", "last_active_time", "last_user_activity",
    "effective_group", "roles_with_scope_count", "access_restriction", "type",
  ]

  lifecycle {
    precondition {
      condition     = length(local.roles_and_scopes[each.key]) > 0
      error_message = "User ${each.key} has no role."
    }
    precondition {
      condition     = contains(["local", "external"], each.value.type)
      error_message = "User ${each.key}: type must be \"local\" or \"external\"."
    }
  }
}

# type can only be changed via PUT /users/{id}/type, which this configuration
# doesn't call. Warn instead of silently re-creating the user.
check "user_type" {
  assert {
    condition = alltrue([
      for email, u in restapi_object.user : lookup(u.api_data, "type", local.all_users[email].type) == local.all_users[email].type
    ])
    error_message = "type differs from the Console for: ${join(", ", [for email, u in restapi_object.user : email if lookup(u.api_data, "type", local.all_users[email].type) != local.all_users[email].type])}. type is only set on creation: change it in the Console, or remove and re-add the user."
  }
}

output "users" {
  description = "Managed users keyed by e-mail address"
  value = {
    for email, u in restapi_object.user : email => {
      id    = u.id
      type  = local.all_users[email].type
      roles = [for r in local.all_users[email].roles : r.role]
    }
  }
}
