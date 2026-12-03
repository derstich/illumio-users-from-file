# Illumio Users from File (Terraform)

Creates **multiple Illumio Console users from a file** (CSV and/or `terraform.tfvars`) via the Illumio Console
Public REST API v3 (`POST /api/public/v3/users`), and keeps them in sync: changes in the file update the
users, removing a line removes the user.

The official provider `illumio/illumio-core` has no resource for Console users, so this configuration uses
the generic REST provider [`Mastercard/restapi`](https://registry.terraform.io/providers/Mastercard/restapi) (2.x).

Companion project for API key rotation: [illumio-api-key-rotation](https://github.com/derstich/illumio-api-key-rotation).

## What it does

| Change in the input | Effect in the Console |
|---|---|
| Add a user | `POST /users`. **Local** users receive an invitation e-mail. |
| Change `first_name`, `last_name` or `roles` | `PUT /users/{id}` |
| Someone changes name or roles in the Console | Detected on the next `plan` and reverted on `apply` |
| Change `type` (`local` ↔ `external`) | **Not** applied; the check `user_type` warns (see below) |
| **Remove a user from the input** | `DELETE /users/{id}` – **the user is removed in the Console** |

Users are keyed by e-mail address (case-insensitive). The e-mail address can't be changed via the API;
changing it in the input removes the old user and creates a new one.

## Requirements

- Terraform >= 1.5
- An API key of a service account with the **Owner** role (Illumio Console, *Access → Service Accounts*).
  The Console API runs on `https://<subdomain>.illumio.ai`, not on the PCE (`/api/v2/...`).

## Usage

```bash
cp terraform.tfvars.example terraform.tfvars   # set console_url and the users

export TF_VAR_api_username=api_xxxxxxxxxxxxxxxxx
export TF_VAR_api_secret=<secret>

terraform init
terraform plan      # always check what will be created, changed or REMOVED
terraform apply

terraform output users
```

### Input as HCL

```hcl
users = {
  "jane.doe@example.com" = {
    first_name = "Jane"
    last_name  = "Doe"
    roles      = [{ role = "admin" }]
  }
  "john.roe@example.com" = {
    first_name = "John"
    last_name  = "Roe"
    roles      = [{ role = "policy_viewer" }, { role = "label_manager" }]
  }
  "sso.user@example.com" = {
    first_name = "Sso"
    last_name  = "User"
    type       = "external"   # default: "local"
    roles      = [{ role = "auditor", scope = [] }]
  }
}
```

### Input as CSV

```hcl
users_csv_file = "users.csv"
```

```csv
email,first_name,last_name,roles,type
jane.doe@example.com,Jane,Doe,admin,
john.roe@example.com,John,Roe,policy_viewer;label_manager,
sso.user@example.com,Sso,User,auditor,external
```

- `roles`: role ids separated by `;`, always with global scope. Use the HCL map for scoped roles.
- `type` is optional (empty → `default_user_type`, default `local`).
- HCL and CSV can be combined; for the same e-mail address the HCL entry wins.
- `*.csv` is excluded via `.gitignore` (except `users.example.csv`), so real user lists stay local.

### Roles

Console role ids differ from the PCE (e.g. `viewer`, not `read_only`). On the tested tenant:
`owner`, `admin`, `viewer`, `policy_provisioner`, `policy_manager`, `policy_manager_limited`,
`policy_object_provisioner`, `policy_viewer`, `workload_manager`, `onboarding_admin`, `label_manager`,
`incident_responder`, `auditor`. List them for your tenant with `GET /api/public/v3/roles`.
An unknown role fails with `400 Unknown or restricted role id(s)`.

## Credentials

| Option | How |
|---|---|
| Environment variables (recommended) | `TF_VAR_api_username`, `TF_VAR_api_secret` |
| `terraform.tfvars` | `api_username`, `api_secret` (file is git-ignored) |
| Rotated key from [illumio-api-key-rotation](https://github.com/derstich/illumio-api-key-rotation) | `credentials_dir = "../illumio-api-key-rotation/.credentials"` – the newest `terraform-sa-*.json` there takes precedence |

## Adopting existing users

```bash
# 1. add the user with its current values to users / users.csv
# 2. import it (id from GET /api/public/v3/users?email=<address>)
terraform import 'restapi_object.user["jane.doe@example.com"]' /api/public/v3/users/<id>
terraform plan
```

After an import the state holds the complete server object once, so the first `plan` shows an in-place update.
The `apply` sends a `PUT` with the configured name and roles; if they match the Console, nothing changes.
Afterwards the plan is clean.

To stop managing a user **without** deleting it: `terraform state rm 'restapi_object.user["<email>"]'`
and remove it from the input.

## Changing the user type

`type` (`local` / `external`) is only set on creation, because it can only be changed via
`PUT /api/public/v3/users/{id}/type`. If the input differs from the Console, the plan shows the warning
`type differs from the Console for: ...`. Change the type in the Console, or remove the user from the input,
`apply`, and add it again.

## Behaviour of the API (tested)

- Local users get an invitation e-mail on creation. Some mail providers may drop or delay it; resend with
  `POST /api/public/v3/users/{id}/reinvite`.
- If passkeys and passwords are both turned off for the tenant, users are created as `external` regardless of `type`.
- Removed users stay in the Console as `deleted: true` (`GET /users?deleted=true`). Creating a user with the
  same e-mail address again **restores the old user with the same id**.
- A service account key can create, update and remove users (tested with an Owner service account).
- You can't remove or lock your own account, and users with `managed: true` (MSP) can't be changed (403).

## Important

- **Removing a user from the input removes it in the Console.** Always review `terraform plan` before `apply`,
  especially when you edit a CSV file.
- The state contains user data (names, e-mail addresses, roles). Keep `terraform.tfstate` private and
  never commit it (see `.gitignore`); use an encrypted remote backend for long-term use.
- `Mastercard/restapi` is pinned to `~> 2.0`.

## License

[MIT](LICENSE)
