output "postgres_fqdn" {
  description = "PostgreSQL Flexible Server hostname."
  value       = module.postgres.fqdn
}

output "postgres_database" {
  description = "Database name to run migrations against."
  value       = module.postgres.database_name
}

output "postgres_admin_login" {
  description = "Administrator login for migrations."
  value       = module.postgres.admin_login
}

output "db_password" {
  value     = module.postgres.admin_password
  sensitive = true
}

# output "postgres_admin_password" {
#   description = "Effective PostgreSQL administrator password."
#   value       = module.postgres.admin_password
#   sensitive   = true
# }

output "database_url" {
  description = "Full DSN for migrations and apps."
  value       = module.postgres.database_url
  sensitive   = true
}

output "blob_storage_account_name" {
  description = "Storage account that holds CMS uploads."
  value       = module.blob.storage_account_name
}

output "blob_container_name" {
  description = "AZURE_STORAGE_CONTAINER_NAME for local upload testing."
  value       = module.blob.container_name
}

output "blob_cdn_url" {
  description = "AZURE_STORAGE_CDN_URL for local upload testing. Blob endpoint until a CDN exists."
  value       = module.blob.container_url
}

output "acr_login_server" {
  description = "Registry host for image references."
  value       = module.acr.login_server
}

output "acr_name" {
  description = "ACR resource name for az acr commands."
  value       = module.acr.name
}

output "acr_repositories" {
  description = "Repository name per app."
  value       = local.acr_repos
}

output "acr_admin_username" {
  description = "Registry admin username."
  value       = module.acr.admin_username
}

output "acr_admin_password" {
  description = "Registry admin password."
  value       = module.acr.admin_password
  sensitive   = true
}

output "aca_environment_id" {
  description = "Container App Environment resource ID for container_app_environment_id."
  value       = module.aca.environment_id
}

output "aca_environment_name" {
  description = "Container App Environment name."
  value       = module.aca.environment_name
}

output "aca_default_domain" {
  description = "Environment default domain. App URLs are https://<app-name>.<default_domain>."
  value       = module.aca.default_domain
}

output "aca_log_analytics_workspace_id" {
  description = "Log Analytics workspace that receives Container Apps logs."
  value       = module.aca.log_analytics_workspace_id
}

output "vnet_name" {
  description = "Virtual network that holds every private endpoint target."
  value       = module.vnet.vnet_name
}

output "vnet_id" {
  description = "Virtual network ID, for peering or DNS work later."
  value       = module.vnet.vnet_id
}

output "aca_subnet_id" {
  description = "Subnet joined by the Container Apps environment."
  value       = module.vnet.aca_subnet_id
}

output "postgres_subnet_id" {
  description = "Delegated subnet used by PostgreSQL VNet integration."
  value       = module.vnet.postgres_subnet_id
}

output "bastion_subnet_id" {
  description = "Subnet that holds the bastion VM."
  value       = module.vnet.bastion_subnet_id
}

output "postgres_private_dns_zone" {
  description = "Private DNS zone the server's hostname resolves from inside the VNet."
  value       = module.vnet.postgres_dns_zone_name
}

output "aca_egress_ip" {
  description = "Static IP Container Apps uses for outbound traffic."
  value       = module.vnet.nat_public_ip
}

output "frontdoor_profile_id" {
  description = "Front Door profile resource ID. Null when enable_frontdoor is false."
  value       = one(module.frontdoor[*].profile_id)
}

output "frontdoor_fdid" {
  description = "X-Azure-FDID header value. Reject origin requests that do not carry it to keep traffic on Front Door."
  value       = one(module.frontdoor[*].profile_resource_guid)
}

output "frontdoor_endpoint_host_names" {
  description = "Default *.azurefd.net host name per endpoint, keyed landing/cms. Usable before custom domains exist."
  value       = one(module.frontdoor[*].endpoint_host_names)
}

output "frontdoor_custom_domain_validation" {
  description = "Custom domain host names and their _dnsauth validation tokens. Null when no custom domains are configured."
  value       = one(module.frontdoor[*].custom_domains)
}

output "bastion_public_ip" {
  description = "Public address of the bastion VM. Null when enable_bastion_vm is false."
  value       = one(module.bastion[*].public_ip_address)
}

output "bastion_ssh_command" {
  description = "SSH command for the bastion VM. Null when enable_bastion_vm is false."
  value       = one(module.bastion[*].ssh_command)
}

output "bastion_pgweb_tunnel_command" {
  description = "SSH tunnel to pgweb on the bastion, then open http://127.0.0.1:8081. Null when enable_bastion_vm is false."
  value       = one(module.bastion[*].pgweb_tunnel_command)
}

# output "headless_cms_name" {
#   description = "Container App name for az containerapp commands."
#   value       = module.cms.name
# }
#
# output "headless_cms_url" {
#   description = "Public CMS URL."
#   value       = module.cms.url
# }
#
# output "headless_cms_fqdn" {
#   description = "FQDN currently assigned to CMS ingress."
#   value       = module.cms.fqdn
# }
#
# output "headless_cms_image" {
#   description = "Image reference deployed to the CMS."
#   value       = module.cms.image
# }
#
# output "headless_cms_outbound_ip_addresses" {
#   description = "CMS egress IPs for the current revision. Diagnostics only."
#   value       = module.cms.outbound_ip_addresses
# }
#
# output "headless_cms_latest_revision_name" {
#   description = "Latest CMS revision name."
#   value       = module.cms.latest_revision_name
# }
#
# output "headless_cms_preview_secret" {
#   description = "Shared PREVIEW_SECRET for the frontend draft-mode route."
#   value       = module.cms.preview_secret
#   sensitive   = true
# }
#
# output "landing_name" {
#   description = "Container App name for az containerapp commands."
#   value       = module.landing.name
# }
#
# output "landing_url" {
#   description = "Public landing page URL."
#   value       = module.landing.url
# }
#
# output "landing_fqdn" {
#   description = "FQDN currently assigned to landing ingress."
#   value       = module.landing.fqdn
# }
#
# output "landing_image" {
#   description = "Image reference deployed to the landing page."
#   value       = module.landing.image
# }

