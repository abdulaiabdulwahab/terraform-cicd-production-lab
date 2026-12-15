output "virtual_network_id" {
  description = "The production VNet resource ID"
  value       = azurerm_virtual_network.production.id
}

output "subnet_id" {
  description = "The application subnet ID"
  value       = azurerm_subnet.app.id
}

output "network_security_group_id" {
  description = "The NSG resource ID"
  value       = azurerm_network_security_group.production.id
}
