output "profile_id" {
  description = "Front Door profile resource ID."
  value       = azurerm_cdn_frontdoor_profile.this.id
}

output "profile_resource_guid" {
  description = "X-Azure-FDID value the profile sends to origins. Use it to reject requests that bypass Front Door."
  value       = azurerm_cdn_frontdoor_profile.this.resource_guid
}

output "endpoint_host_names" {
  description = "Default *.azurefd.net hostname per endpoint, usable before any custom domain exists."
  value       = { for key, endpoint in azurerm_cdn_frontdoor_endpoint.this : key => endpoint.host_name }
}

output "custom_domains" {
  description = "Custom domains with the _dnsauth validation token. Create TXT _dnsauth.<host> with this value when the zone is not managed by Front Door."
  value = {
    for key, domain in azurerm_cdn_frontdoor_custom_domain.this : key => {
      host_name        = domain.host_name
      validation_token = domain.validation_token
    }
  }
}
