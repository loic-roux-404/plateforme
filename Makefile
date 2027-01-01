SHELL:=/usr/bin/env bash
MAKEFLAGS += --no-builtin-rules --no-builtin-variables
TESTING_X86_URL=https://github.com/loic-roux-404/kube-paas/releases/download/nixos-testing/nixos.qcow2
TARGET?=initial

#### Nix

# Bootstrap (darwin switch) lives in the ../secrets wrapper Makefile — the
# only place with the real darwin.yaml. PLATFORM_DIR pins the wrapper build
# to THIS working tree instead of its flake.lock pin.
bootstrap:
	@test -e secrets/Makefile || { echo "no secrets/ wrapper next to this repo — see docs/3-example.md" >&2; exit 1; }
	@$(MAKE) -C secrets PLATFORM_DIR=$(CURDIR) $@

nixos-local: build

# NixOS image build — output goes to IMAGE_DIR (default ./result), which is
# what terraform consumes as libvirt_qcow_source (see terragrunt/*/env.hcl).
# Keep the two in sync: env.hcl's find_in_parent_folders fails the apply if
# the image is not there.
IMAGE_DIR?=result

build:
	@nix build -o $(IMAGE_DIR) .#nixosConfigurations.$(TARGET).config.formats.qcow

pull-testing-x86:
	@rm -rf result && mkdir result
	@wget -q --show-progress -O result/nixos.qcow2 $(TESTING_X86_URL)

# Terragrunt deployment lives in the wrapper: make -C secrets tg LAYER=... ARGS=...
# (or cd secrets && nix run github:loic-roux-404/plateforme#paas -- tg <layer>/<env> ...).
# Unit templates: skeleton/.

ENV?=local

login:
	@$(MAKE) -C secrets login ENV=$(ENV)

cntb-login:
	@eval "$$(sops -d secrets/prod.yaml | yq -o shell '.contabo_credentials')" && \
	cntb config set-credentials \
		--oauth2-clientid "$$oauth2_client_id" \
		--oauth2-client-secret "$$oauth2_client_secret" \
		--oauth2-user "$$oauth2_user" \
		--oauth2-password "$$oauth2_pass"

skills-update:
	@npx skills update -y && npx skills add ./agent -a '*' -y

agents-update:
	@mkdir -p .github/agents .claude/agents .agents/agents
	@cp agent/agents/*.agent.md .github/agents/
	@cp agent/agents/*.agent.md .claude/agents/
	@cp agent/agents/*.agent.md .agents/agents/

.PHONY: fmt bootstrap nixos-local login cntb-login skills-update agents-update $(TERRAGRUNT_FILES)
