locals {
  common_tags = {
    Project      = "terraform-cicd-production-lab"
    Environment  = "production"
    ManagedBy    = "terraform"
    ChangeTicket = var.change_ticket
  }
}

resource "azurerm_virtual_network" "production" {
  name                = "vnet-tfcicd3-prod"
  location            = var.location
  resource_group_name = var.resource_group_name
  address_space       = ["10.42.0.0/16"]
  tags                = local.common_tags
}

resource "azurerm_subnet" "app" {
  name                 = "snet-app"
  resource_group_name  = var.resource_group_name
  virtual_network_name = azurerm_virtual_network.production.name
  address_prefixes     = ["10.42.1.0/24"]
}

resource "azurerm_network_security_group" "production" {
  name                = "nsg-tfcicd3-prod"
  location            = var.location
  resource_group_name = var.resource_group_name
  tags                = local.common_tags
}

resource "azurerm_network_security_rule" "deny_internet_inbound" {
  name                        = "DenyInternetInbound"
  priority                    = 100
  direction                   = "Inbound"
  access                      = "Deny"
  protocol                    = "*"
  source_port_range           = "*"
  destination_port_range      = "*"
  source_address_prefix       = "Internet"
  destination_address_prefix  = "*"
  resource_group_name         = var.resource_group_name
  network_security_group_name = azurerm_network_security_group.production.name
}

resource "azurerm_subnet_network_security_group_association" "app" {
  subnet_id                 = azurerm_subnet.app.id
  network_security_group_id = azurerm_network_security_group.production.id
}
this_is_not_valid_terraform