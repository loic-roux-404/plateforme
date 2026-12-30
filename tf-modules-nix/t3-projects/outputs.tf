output "projects" {
  description = "T3 project id per environment/repository key (\"<env>/<owner>/<repo>\")."
  value       = { for k, p in t3_project.repo : k => p.project_id }
}
