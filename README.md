# infra

Terraform for the phunggela CMS infrastructure: ACR, PostgreSQL Flexible
Server, Container Apps (Strapi + landing), Blob storage, and — in prod only — a
VNet with a bastion VM.

Each env is a root module under `environments/`, sharing `modules/`. Resource
suffix is fixed per env: `dev01`, `prod01`.

## Diagrams

Rendered from `docs/diagrams/*.d2` (D2, https://d2lang.com). The `.d2` is the
source of truth; the `.svg` next to it is generated — edit the `.d2`, run
`make diagrams`, commit both. `make diagrams-check` parse-checks them.
`make diagrams-share` writes a 2x `.png` and a one-page `.pdf` next to each
diagram for chat and print; those are build output and are git-ignored.

dev — no VNet, everything over public endpoints:

![dev](docs/diagrams/dev.svg)

prod — same services, Postgres moved inside the VNet:

![prod](docs/diagrams/prod.svg)

In prod both `cms` and `landing` are enabled. The diagram shows the Azure Front
Door Standard front (Cloudflare is not deployed); both apps keep public ingress,
so their `*.azurecontainerapps.io` URLs continue to work. The bastion VM is
wired but off (`enable_bastion_vm = false`) and is not drawn; turn it on for
`psql`/`pg_dump` when there is no other way into `snet-pg-prod01`.

## Azure Front Door Standard

`module.frontdoor` (`enable_frontdoor = true`) adds one profile and one endpoint
per app in prod: `fde-landing-phungela-prod01` and `fde-cms-phungela-prod01`.
Each endpoint routes `/*` to the app's public Container Apps FQDN, so the change
is additive: no Container App is recreated, restarted, or switched to internal
ingress.

After apply, `frontdoor_endpoint_host_names` gives the two
`*.z03.azurefd.net` host names. Test the origin path through Front Door there
before touching DNS. Custom domains are opt-in with
`frontdoor_landing_custom_domains` / `frontdoor_cms_custom_domains`; without an
Azure DNS zone, create the `_dnsauth` TXT from
`frontdoor_custom_domain_validation` and a CNAME to the endpoint host.

Notes:

- Health probes are disabled per endpoint. A Front Door probe only accepts
  HTTP 200, and Strapi's `/_health` answers 204, so a probe would mark a healthy
  origin unhealthy. With one origin per group a probe adds no failover value.
- Caching is disabled. Strapi admin/API and the Next.js server routes must not
  be cached at the edge; enable it per route later if static assets need it.
- Standard does not support Private Link origins, so the origins stay public.
  To enforce the Front Door path use `frontdoor_fdid` in an app-side check, and
  optionally allow only `AzureFrontDoor.Backend` on Container Apps ingress — do
  that as a separate change, it restarts the apps.
- Base fee is $35/month plus request and data transfer; see
  `docs/prod-costs.md`.

## Network

dev: no VNet. Postgres has public access enabled, with the firewall open for
`allowed_client_ips` plus the `0.0.0.0` Azure services rule, because the
Container Apps here have no fixed egress IP to allow-list.

prod uses `vnet-phungela-prod01` (10.60.0.0/16) and no firewall rules at all:

| Subnet | CIDR | Used for |
| --- | --- | --- |
| `snet-aca-prod01` | 10.60.0.0/24 | Container Apps environment, attached to the NAT gateway |
| `snet-pg-prod01` | 10.60.1.0/28 | Postgres, delegated |
| `snet-bastion-prod01` | 10.60.2.0/27 | Bastion VM, port 22 only |

Postgres resolves through the private DNS zone
`phungela-prod01.postgres.database.azure.com`. ACA egresses through NAT with a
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
| prod | `https://<frontdoor-landing-endpoint>.z03.azurefd.net`, read from `module.frontdoor.endpoint_host_names["landing"]` when `enable_frontdoor` is true |
| dev | `http://localhost:3000` (local `next dev` against the dev account) |
| both | every entry in `blob_cors_extra_origins` in `terraform.tfvars` |

Azure matches the `Origin` header byte for byte, so entries have no trailing
slash and no path. The Front Door origin is derived, never hard-coded: endpoint
host names carry a generated suffix and would go stale after a rebuild. **Add
each custom domain mapped to the landing endpoint to
`blob_cors_extra_origins` as soon as DNS points at it**, otherwise that domain
renders the same "NO IMAGE" cards while `*.azurefd.net` keeps working.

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
