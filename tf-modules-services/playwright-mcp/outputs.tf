output "mcp_url" {
  description = "Cluster-internal Streamable HTTP MCP endpoint"
  value       = "http://${local.dns_name}:${local.mcp_port}/mcp"
}
