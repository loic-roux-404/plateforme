# Plan-level proof of the declarative topology: direction expansion,
# per-direction access, the schema gates and the inbound ceiling allowlist.
# No machine is reached (mock provider; preconditions evaluate at plan).
mock_provider "t3" {}

variables {
  environments = {
    contabo-master-0 = {
      name     = "contabo-master-0"
      url      = "https://t3.mesh.paas.example.com"
      exposure = "public"
    }
    windows-8-phone = {
      name     = "Windows 8 Phone"
      url      = "https://mac.mesh.paas.example.com" # peers reach it through its mesh front
      exposure = "public"
      api_url  = "http://127.0.0.1:3773" # Terraform runs on it: loopback
    }
  }
  tokens = {
    contabo-master-0 = "test-token-node"
    windows-8-phone  = "test-token-mac"
  }
  inbound_ceilings = {
    contabo-master-0 = { "Windows 8 Phone" = "full-access" }
    windows-8-phone  = { "contabo-master-0" = "full-access" }
  }
  machine_links = {
    contabo-phone = {
      source          = "contabo-master-0"
      target          = "windows-8-phone"
      direction       = "bidirectional"
      outbound_access = "full-access"
      inbound_access  = "full-access"
    }
  }
}

run "bidirectional_derives_two_independent_edges" {
  command = plan
  assert {
    condition     = length(output.links) == 2
    error_message = "bidirectional must derive one edge per direction"
  }
  assert {
    condition     = output.links["contabo-phone/outbound"].source == "contabo-master-0" && output.links["contabo-phone/outbound"].target == "windows-8-phone"
    error_message = "outbound edge must run source -> target"
  }
  assert {
    condition     = output.links["contabo-phone/inbound"].source == "windows-8-phone" && output.links["contabo-phone/inbound"].target == "contabo-master-0"
    error_message = "inbound edge must run target -> source (the reverse link)"
  }
  assert {
    condition     = output.links["contabo-phone/outbound"].url == "https://mac.mesh.paas.example.com" && output.links["contabo-phone/inbound"].url == "https://t3.mesh.paas.example.com"
    error_message = "each edge must link to the target's own URL"
  }
}

run "per_direction_access_is_independent" {
  command = plan
  variables {
    machine_links = {
      contabo-phone = {
        source          = "contabo-master-0"
        target          = "windows-8-phone"
        direction       = "bidirectional"
        outbound_access = "read-only"
        inbound_access  = "full-access"
      }
    }
  }
  assert {
    condition     = output.links["contabo-phone/outbound"].access == "read-only" && output.links["contabo-phone/inbound"].access == "full-access"
    error_message = "each direction must keep its own access level"
  }
}

run "single_direction_derives_one_edge" {
  command = plan
  variables {
    machine_links = {
      contabo-phone = {
        source    = "contabo-master-0"
        target    = "windows-8-phone"
        direction = "outbound"
      }
    }
  }
  assert {
    condition     = length(output.links) == 1 && output.links["contabo-phone/outbound"].source == "contabo-master-0"
    error_message = "outbound-only must derive exactly the forward edge"
  }
}

run "inbound_only_is_the_reverse_link" {
  command = plan
  variables {
    machine_links = {
      contabo-phone = {
        source    = "contabo-master-0"
        target    = "windows-8-phone"
        direction = "inbound"
      }
    }
  }
  assert {
    condition     = length(output.links) == 1 && output.links["contabo-phone/inbound"].source == "windows-8-phone"
    error_message = "inbound-only must derive exactly the reverse edge"
  }
}

run "rejects_unknown_environment" {
  command = plan
  variables {
    machine_links = {
      bad = {
        source = "contabo-master-0"
        target = "no-such-node"
      }
    }
  }
  expect_failures = [var.machine_links]
}

run "rejects_self_link" {
  command = plan
  variables {
    machine_links = {
      bad = {
        source = "contabo-master-0"
        target = "contabo-master-0"
      }
    }
  }
  expect_failures = [var.machine_links]
}

run "rejects_bad_access" {
  command = plan
  variables {
    machine_links = {
      bad = {
        source          = "contabo-master-0"
        target          = "windows-8-phone"
        outbound_access = "root"
      }
    }
  }
  expect_failures = [var.machine_links]
}

run "rejects_bad_direction" {
  command = plan
  variables {
    machine_links = {
      bad = {
        source    = "contabo-master-0"
        target    = "windows-8-phone"
        direction = "both"
      }
    }
  }
  expect_failures = [var.machine_links]
}

run "rejects_missing_token" {
  command = plan
  variables {
    environments = {
      node = {
        name = "node"
        url  = "https://t3.mesh.paas.example.com"
      }
    }
    tokens           = { node = "" }
    inbound_ceilings = {}
    machine_links    = {}
  }
  expect_failures = [var.tokens]
}

run "rejects_bad_exposure" {
  command = plan
  variables {
    environments = {
      node = {
        name     = "node"
        url      = "https://t3.mesh.paas.example.com"
        exposure = "mesh"
      }
    }
    tokens           = { node = "t" }
    inbound_ceilings = {}
    machine_links    = {}
  }
  expect_failures = [var.environments]
}

run "rejects_exposure_url_mismatch" {
  command = plan
  variables {
    environments = {
      node = {
        name     = "node"
        url      = "http://127.0.0.1:3773"
        exposure = "public"
      }
    }
    tokens           = { node = "t" }
    inbound_ceilings = {}
    machine_links    = {}
  }
  expect_failures = [var.environments]
}

run "rejects_unlisted_inbound_peer" {
  command = plan
  variables {
    inbound_ceilings = {
      contabo-master-0 = { "Windows 8 Phone" = "full-access" }
      windows-8-phone  = {}
    }
  }
  expect_failures = [t3_peer_link.edge]
}

run "rejects_access_above_ceiling" {
  command = plan
  variables {
    inbound_ceilings = {
      contabo-master-0 = { "Windows 8 Phone" = "full-access" }
      windows-8-phone  = { "contabo-master-0" = "read-only" }
    }
  }
  expect_failures = [t3_peer_link.edge]
}

run "empty_ceilings_refuse_every_inbound_link" {
  command = plan
  variables {
    inbound_ceilings = {}
  }
  expect_failures = [t3_peer_link.edge]
}

run "github_token_per_environment" {
  command = plan
  variables {
    github_tokens = {
      contabo-master-0 = "ghp-node"
      windows-8-phone  = "ghp-mac"
    }
  }
  assert {
    condition     = length(t3_github_token.github) == 2
    error_message = "one GitHub token resource per environment slug"
  }
  assert {
    condition     = t3_github_token.github["contabo-master-0"].environment == "contabo-master-0" && t3_github_token.github["windows-8-phone"].environment == "windows-8-phone"
    error_message = "each token must target its own environment"
  }
}

run "no_github_tokens_by_default" {
  command = plan
  assert {
    condition     = length(t3_github_token.github) == 0
    error_message = "empty github_tokens must manage no token"
  }
}

run "rejects_github_token_unknown_environment" {
  command = plan
  variables {
    github_tokens = { no-such-node = "ghp-x" }
  }
  expect_failures = [var.github_tokens]
}

run "rejects_empty_github_token" {
  command = plan
  variables {
    github_tokens = { contabo-master-0 = "" }
  }
  expect_failures = [var.github_tokens]
}

# Org-repo fan-out (nested t3-projects module). The github provider is mocked;
# repository lists are overridden per run, so no GitHub call happens.
mock_provider "github" {}

run "empty_org_list_creates_no_projects" {
  command = plan
  assert {
    condition     = length(output.projects) == 0
    error_message = "the empty default org list must create no projects"
  }
}

run "org_list_registers_repos_on_every_environment" {
  command = plan
  variables {
    github_orgs  = ["org-404"]
    github_token = "ghp-test"
    workspace_roots = {
      contabo-master-0 = "/home/admin/github.com"
      windows-8-phone  = "/Users/operator/github.com"
    }
  }
  override_data {
    target          = module.projects[0].data.github_repositories.org["org-404"]
    values          = { full_names = ["org-404/alpha"] }
    override_during = plan
  }
  # project_id is computed: mock it so the output map is known at plan.
  override_resource {
    target          = module.projects[0].t3_project.repo
    values          = { project_id = "mock-project-id" }
    override_during = plan
  }
  assert {
    condition     = length(output.projects) == 2
    error_message = "one repository on two environments must derive two projects"
  }
}

run "org_list_without_token_refused" {
  command = plan
  variables {
    github_orgs = ["org-404"]
    workspace_roots = {
      contabo-master-0 = "/home/admin/github.com"
      windows-8-phone  = "/Users/operator/github.com"
    }
  }
  expect_failures = [var.github_orgs]
}

run "org_list_missing_workspace_root_refused" {
  command = plan
  variables {
    github_orgs     = ["org-404"]
    github_token    = "ghp-test"
    workspace_roots = { contabo-master-0 = "/home/admin/github.com" }
  }
  expect_failures = [var.github_orgs]
}