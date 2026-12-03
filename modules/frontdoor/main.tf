locals {
  # Flatten every endpoint's custom domains into one map so each domain becomes
  # a single resource, keyed "<endpoint>/<host>".
  custom_domains = merge([
    for endpoint_key, endpoint in var.endpoints : {
      for domain_key, domain in endpoint.custom_domains :
      "${endpoint_key}/${domain_key}" => {
        endpoint_key = endpoint_key
        host_name    = domain.host_name
        dns_zone_id  = domain.dns_zone_id
      }
    }
  ]...)

  custom_domain_ids_by_endpoint = {
    for endpoint_key in keys(var.endpoints) : endpoint_key => [
      for key, domain in local.custom_domains :
      azurerm_cdn_frontdoor_custom_domain.this[key].id
      if domain.endpoint_key == endpoint_key
    ]
  }
}

resource "azurerm_cdn_frontdoor_profile" "this" {
  name                     = "afd-${var.name_prefix}-${var.suffix}"
  resource_group_name      = var.resource_group_name
  sku_name                 = var.sku_name
  response_timeout_seconds = var.response_timeout_seconds

  tags = var.tags
}

resource "azurerm_cdn_frontdoor_endpoint" "this" {
  for_each = var.endpoints

  name                     = "fde-${each.key}-${var.name_prefix}-${var.suffix}"
  cdn_frontdoor_profile_id = azurerm_cdn_frontdoor_profile.this.id

  tags = var.tags
}

resource "azurerm_cdn_frontdoor_origin_group" "this" {
  for_each = var.endpoints

  name                     = "fdog-${each.key}-${var.suffix}"
  cdn_frontdoor_profile_id = azurerm_cdn_frontdoor_profile.this.id

  load_balancing {
    additional_latency_in_milliseconds = 0
    sample_size                        = 4
    successful_samples_required        = 3
  }

  dynamic "health_probe" {
    for_each = each.value.health_probe == null ? [] : [each.value.health_probe]

    content {
      path                = health_probe.value.path
      protocol            = health_probe.value.protocol
      interval_in_seconds = health_probe.value.interval_in_seconds
      request_type        = health_probe.value.request_type
    }
  }
}

resource "azurerm_cdn_frontdoor_origin" "this" {
  for_each = var.endpoints

  name                          = "fdo-${each.key}-${var.suffix}"
  cdn_frontdoor_origin_group_id = azurerm_cdn_frontdoor_origin_group.this[each.key].id

  host_name          = each.value.origin.host_name
  origin_host_header = coalesce(each.value.origin.origin_host_header, each.value.origin.host_name)
  http_port          = each.value.origin.http_port
  https_port         = each.value.origin.https_port
  priority           = each.value.origin.priority
  weight             = each.value.origin.weight

  # Container Apps serve a certificate for their own *.azurecontainerapps.io
  # name, so the default host header and name check verify end to end.
  certificate_name_check_enabled = each.value.origin.certificate_name_check_enabled
  enabled                        = true
}

resource "azurerm_cdn_frontdoor_custom_domain" "this" {
  for_each = local.custom_domains

  name                     = substr("fdc-${replace(replace(each.key, "/", "-"), ".", "-")}", 0, 90)
  cdn_frontdoor_profile_id = azurerm_cdn_frontdoor_profile.this.id
  dns_zone_id              = each.value.dns_zone_id
  host_name                = each.value.host_name

  tls {
    certificate_type = "ManagedCertificate"
    minimum_version  = "TLS12"
  }
}

resource "azurerm_cdn_frontdoor_route" "this" {
  for_each = var.endpoints

  name                          = "fdr-${each.key}-${var.suffix}"
  cdn_frontdoor_endpoint_id     = azurerm_cdn_frontdoor_endpoint.this[each.key].id
  cdn_frontdoor_origin_group_id = azurerm_cdn_frontdoor_origin_group.this[each.key].id
  cdn_frontdoor_origin_ids      = [azurerm_cdn_frontdoor_origin.this[each.key].id]

  cdn_frontdoor_custom_domain_ids = local.custom_domain_ids_by_endpoint[each.key]
  link_to_default_domain          = true

  enabled                = true
  forwarding_protocol    = each.value.forwarding_protocol
  https_redirect_enabled = each.value.https_redirect_enabled
  patterns_to_match      = each.value.patterns_to_match
  supported_protocols    = each.value.supported_protocols

  dynamic "cache" {
    for_each = each.value.cache_enabled ? [1] : []

    content {
      query_string_caching_behavior = "IgnoreQueryString"
      compression_enabled           = true
    }
  }
}

resource "azurerm_cdn_frontdoor_custom_domain_association" "this" {
  for_each = local.custom_domains

  cdn_frontdoor_custom_domain_id = azurerm_cdn_frontdoor_custom_domain.this[each.key].id
  cdn_frontdoor_route_ids        = [azurerm_cdn_frontdoor_route.this[each.value.endpoint_key].id]
}
