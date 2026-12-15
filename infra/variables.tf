variable "subscription_id" {
  description = "Azure subscription receiving the production infrastructure"
  type        = string
}

variable "resource_group_name" {
  description = "Existing, dedicated resource group for production"
  type        = string
}

variable "location" {
  description = "Azure region"
  type        = string
  default     = "canadacentral"
}

variable "change_ticket" {
  description = "Change record visible on resources for auditing"
  type        = string
  default     = "LAB-0001"
}
