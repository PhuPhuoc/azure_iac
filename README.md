# infra

Terraform for the phunggela CMS infrastructure: ACR, PostgreSQL Flexible
Server, Container Apps (Strapi + landing), Blob storage, and — in prod only — a
VNet with a bastion VM.

Each env is a root module under `environments/`, sharing `modules/`. Resource
suffix is fixed per env: `dev01`, `prod01`.

## Diagrams

dev — no VNet, everything over public endpoints:

```mermaid
flowchart LR
  user((User)) --> landing["ca-cms-landing-dev01<br/>Next.js :3000"]
  landing -- "PREVIEW_SECRET" --> cms["ca-cms-dev01<br/>Strapi :1337"]
  user --> cms
  acr[("ACR acrcmsdev01<br/>Basic, admin user")] -. image .-> landing
  acr -. image .-> cms
  cms -- "5432 sslmode=require" --> pg[("pg-cms-dev01<br/>public + firewall")]
  cms -- "SAS" --> blob[("stcmsmediadev01<br/>container uploads")]
```

prod — same set of services, but Postgres lives inside the VNet:

```mermaid
flowchart LR
  dev((Dev)) -- "ssh 22" --> bastion
  subgraph vnet["vnet-cms-prod01 · 10.60.0.0/16"]
    bastion["vm-bastion-cms-prod01<br/>psql · pg_dump · pgweb"]
    aca["cae-cms-prod01<br/>Container Apps + NAT"]
    pg[("pg-cms-prod01<br/>no public access")]
    bastion -- "5432" --> pg
    aca -- "5432 via private DNS" --> pg
  end
  dev -. "tunnel 8081" .-> bastion
  aca -- "SAS" --> blob[("stcmsmediaprod01<br/>uploads")]
  acr[("ACR acrcmsprod01")] -. image .-> aca
```

In prod `cms` is enabled; `landing` is still commented out in
`environments/prod/main.tf`.

## Network

dev: no VNet. Postgres has public access enabled, with the firewall open for
`allowed_client_ips` plus the `0.0.0.0` Azure services rule, because the
Container Apps here have no fixed egress IP to allow-list.

prod uses `vnet-cms-prod01` and no firewall rules at all:

| Subnet | CIDR | Used for |
| --- | --- | --- |
| `snet-aca-prod01` | 10.60.0.0/24 | Container Apps environment, attached to the NAT gateway |
| `snet-pg-prod01` | 10.60.1.0/28 | Postgres, delegated |
| `snet-bastion-prod01` | 10.60.2.0/27 | Bastion VM, port 22 only |

Postgres resolves through the private DNS zone
`cms-prod01.postgres.database.azure.com`. ACA egresses through NAT with a
static public IP (`aca_egress_ip`). ACR and Blob remain public endpoints.

## Media (Blob Storage) and CORS

The landing page is the only browser origin that reads media from the storage
account (`st<prefix>media<env>`): Strapi rewrites upload URLs to
`AZURE_STORAGE_CDN_URL`, i.e. the public container endpoint, so `<img>` tags hit
`*.blob.core.windows.net` directly.

Plain `<img>` tags ignore CORS, so Metrics/Marquee work without it. The
canvas/WebGL sections (Hero, Rolling Gallery, glyph logos) must set
`crossOrigin="anonymous"` and therefore need the blob service to answer with
`Access-Control-Allow-Origin`; otherwise the texture load fails and the canvas
draws an empty frame / "NO IMAGE" while the same URL opens fine in a new tab.

That rule is managed by `modules/blob` (`blob_properties.cors_rule`) and fed by
`cors_allowed_origins`:

| Env | Origin |
| --- | --- |
| both | `https://ca-<prefix>-landing-<env>.<aca-default-domain>` |
| dev | `http://localhost:3000` (local `next dev` against the dev account) |
| both | every entry in `blob_cors_extra_origins` in `terraform.tfvars` |

Azure matches the `Origin` header byte for byte, so entries have no trailing
slash and no path. **Add the public domain to `blob_cors_extra_origins` as soon
as DNS points at the landing app**, otherwise the production domain renders the
same "NO IMAGE" cards.

## Rotating credentials

The ACR admin password and the Postgres admin password rotate together, with both
Container Apps destroyed first. That order is what keeps the unknown-at-plan
password out of the app `secret` set (`Provider produced inconsistent final
plan`), so no phase split and no revision restart is needed:

```bash
make destroy-aca   # apps + CMS health-gate record only; secrets, DB, ACR survive
make rotate        # az acr credential renew, then a gated apply of random_password.postgres[0]
make check         # expect: 2 creates (apps), the health-gate record, nothing else
make apply
```

`destroy-aca` keeps every `random_password` in state, so Strapi's APP_KEYS,
JWT/admin/preview/encryption secrets survive it. Destroying `module.cms` instead
rotates those too (and logs every admin out).

`rotate` refuses to run while an app is still in state. Rotating with a live app
needs two phases — rotate the server, then push the password and restart the
revision — because a running revision keeps the password it started with.

The landing image bakes `NEXT_PUBLIC_API_URL` at build time. Once the CMS app is
recreated its FQDN changes to `ca-<prefix>-cms-<env>.<aca-default-domain>`, so
rebuild and push landing with the new URL (and bump `landing_image_tag`), or every
CMS-backed page and `/api/preview` fails. SMTP/Stripe secrets are rotated by
their providers and changed in `terraform.tfvars`, not by these targets.

## Run

```bash
cd environments/dev          # or prod
cp terraform.tfvars.example terraform.tfvars

# State backend (Azure Blob); dev does not pin the subscription in the backend
export ARM_ACCESS_KEY="<storage-account-key>"
export ARM_SUBSCRIPTION_ID="<subscription-id>"   # dev only

terraform init
terraform plan -out=tfplan
terraform apply tfplan
```

Read the plan before applying, especially for unexpected destroy/replace —
the bastion VM's `custom_data` is ForceNew, so adding a tool recreates the VM.

Prod, optional — split the DB role for CMS:

```bash
openssl rand -base64 24            # password for the cms_app role
scp environments/prod/bootstrap/cms-db-user.sql bastion:
ssh ubuntu@<bastion-ip> -- psql \
  "host=<postgres-fqdn> port=5432 dbname=cms user=cmsadmin sslmode=require" \
  -v app_password='<password-above>' -f cms-db-user.sql
```

Then set `database_username = "cms_app"` and `database_password` (a new
sensitive variable or `random_password`) in `environments/prod/main.tf`.
The script is idempotent: it creates the role if missing, resets the password,
and re-grants the schema (including tables restored from a dump by the admin
user).
