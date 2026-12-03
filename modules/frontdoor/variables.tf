variable "name_prefix" {
  description = "Prefix used to build the profile and endpoint names."
  type        = string
}

variable "suffix" {
  description = "Environment suffix used to build resource names."
  type        = string
}

variable "resource_group_name" {
  description = "Existing resource group that owns the Front Door profile."
  type        = string
}

variable "tags" {
  description = "Tags applied to the profile and endpoints."
  type        = map(string)
  default     = {}
}

variable "sku_name" {
  description = "Front Door SKU. Standard is enough for public Container Apps origins; Premium adds Private Link."
  type        = string
  default     = "Standard_AzureFrontDoor"

  validation {
    condition     = contains(["Standard_AzureFrontDoor", "Premium_AzureFrontDoor"], var.sku_name)
    error_message = "sku_name must be Standard_AzureFrontDoor or Premium_AzureFrontDoor."
  }
}

variable "response_timeout_seconds" {
  description = "Maximum origin response time in seconds before Front Door gives up."
  type        = number
  default     = 120

  validation {
    condition     = var.response_timeout_seconds >= 16 && var.response_timeout_seconds <= 240
    error_message = "response_timeout_seconds must be between 16 and 240."
  }
}

# One endpoint per app. Each endpoint gets its own default
# <name>.<dns-zone> hostname, so every app is reachable before DNS exists.
variable "endpoints" {
  description = "Front Door endpoints keyed by app name. Each endpoint routes /* to the single origin below."
  type = map(object({
    origin = object({
      host_name                      = string
      origin_host_header             = optional(string)
      http_port                      = optional(number, 80)
      https_port                     = optional(number, 443)
      priority                       = optional(number, 1)
      weight                         = optional(number, 1000)
      certificate_name_check_enabled = optional(bool, true)
    })

    # Omit for a single-origin group: Front Door only treats an origin as
    # healthy on HTTP 200 (Strapi's /_health answers 204), so a probe here can
    # mark a working origin unhealthy. Probe only when a real 200 endpoint
    # exists and the group has more than one origin.
    health_probe = optional(object({
      path                = optional(string, "/")
      protocol            = optional(string, "Https")
      interval_in_seconds = optional(number, 60)
      request_type        = optional(string, "HEAD")
    }))

    # Keyed by the public host name, e.g. "www.example.com". dns_zone_id is
    # optional: set it only when the zone lives in Azure DNS and Front Door
    # should manage the validation records.
    custom_domains = optional(map(object({
      host_name   = string
      dns_zone_id = optional(string)
    })), {})

    cache_enabled          = optional(bool, false)
    https_redirect_enabled = optional(bool, true)
    forwarding_protocol    = optional(string, "HttpsOnly")
    patterns_to_match      = optional(list(string), ["/*"])
    supported_protocols    = optional(list(string), ["Http", "Https"])
  }))

  validation {
    condition     = length(var.endpoints) > 0
    error_message = "At least one endpoint is required."
  }

  validation {
    condition = alltrue([
      for endpoint in values(var.endpoints) :
      endpoint.forwarding_protocol == "HttpsOnly" || endpoint.forwarding_protocol == "HttpOnly" || endpoint.forwarding_protocol == "MatchRequest"
    ])
    error_message = "forwarding_protocol must be HttpsOnly, HttpOnly or MatchRequest."
  }

  validation {
    condition = alltrue([
      for endpoint in values(var.endpoints) :
      !endpoint.https_redirect_enabled || contains(endpoint.supported_protocols, "Https")
    ])
    error_message = "https_redirect_enabled requires supported_protocols to include Https."
  }
}
