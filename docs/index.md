---
hide:
  - toc
---

# Plateforme

### Architecture

```mermaid
%%{init: {"flowchart": {"nodeSpacing": 30, "rankSpacing": 40}}}%%
flowchart LR
  ca["Certification authority<br/>Lets encrypt staging, production<br/>or custom pebble server"]
  github["github"]
  kubectl["kubectl"]
  nix["nix"]
  ghrel["github releases"]
  s3[("contabo images s3")]
  tf["Terraform"]
  gandi["gandi.net"]
  nb["NetBird Cloud<br/>private DNS + access groups"]

  subgraph ci["contabo instance<br/>Instance · Nix Os · SSH"]
    subgraph paas["PaaSA"]
      reflector["reflector<br/>make all certificates<br/>available in cluster<br/>deploy cert in<br/>all namespaces"]
      certmgr["cert-manager"]
      cacert["CA Cert"]
      apps["apps"]
      dex["dex"]
      helm["helm - rke2"]
      ingress["ingress nginx"]
      longhorn["storage class longhorn"]
      proxy["netbird-proxy pod<br/>admin UIs, mesh-only"]
    end
  end

  ca ---|"http01 challenge"| certmgr
  ca ==>|"if not prod"| cacert
  github ---|"abstract oauth2"| dex
  kubectl -.->|"auth via kubectl<br/>oidc login plugin"| dex
  reflector --- certmgr
  helm ==> certmgr
  helm ==> dex
  nix ==>|"build image and deploy"| ghrel
  ghrel ==> s3
  tf ==>|"deploy"| ci
  tf ==> paas
  tf ==> helm
  tf ==> ingress
  tf ==> longhorn
  tf -.->|"pull qcow"| s3
  tf -.-> gandi
  tf ---|"auth"| dex
  nb ---|"mesh DNS + ops/ci groups"| proxy
  proxy ---|"admin UIs"| apps
  tf ==> proxy
  %% Layout hint only: keeps apps out of column 0 so the cluster sits beside Terraform.
  tf --- apps
  linkStyle 20 stroke:transparent
```

- `──` solid line: communication path (runtime exchange)
- `┄┄▶` dashed arrow: dependency
- `══▶` thick arrow: deployment (UML «deploy»)

Original StarUML export: [archi.jpg](images/archi.jpg).

Admin UIs and kubectl ride the NetBird mesh (the `netbird-proxy` pod and the
node's `wt0` peer) — see [5. NetBird admin access](5-mesh-access.md).

The headless T3 Code + Claude Code environment, remote pairing, agent tools
and LiteLLM routing are documented in
[9. AI environment](9-ai-environment.md). The composition diagram and complete
input reference are in [10. Terraform modules](10-terraform-modules.md).

### Requirements

- Production: a [Contabo](https://contabo.com) subscription and a
  [Gandi](https://gandi.net) domain
- A [NetBird](https://netbird.io) account (mesh access for admin UIs and
  kubectl; `enable_mesh` must stay true)
- Local development: a macOS host with Nix (libvirt VM) — no Contabo/Gandi
  needed, see [1. Install](1-install.md)

> Note: You could easily adapt terraform to use another provider, it just needs to support `user_data` with a cloud-init compatible syntax.

## Applying

Follow the steps in [README.md](https://github.com/loic-roux-404/plateforme/blob/main/README.md)
to apply the infrastructure, or start at [1. Install](1-install.md).
