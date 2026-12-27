SHELL:=/usr/bin/env bash
MAKEFLAGS += --no-builtin-rules --no-builtin-variables
VARIANT?=builder

# Dev-loop guard: point PLATFORM_DIR at a plateforme checkout to build its
# working tree instead of the lockfile pin. Unset (default) = pin.
# The wrapper lock is your last-known-good bootstrap; `make update` bumps it
# after a green `make bootstrap`.
#
#   make bootstrap                                    # lockfile pin
#   PLATFORM_DIR=../plateforme make bootstrap         # sibling checkout
PLATFORM_DIR?=
ifneq ($(strip $(PLATFORM_DIR)),)
ifeq ($(shell test -f $(PLATFORM_DIR)/flake.nix && echo yes),)
$(error PLATFORM_DIR="$(PLATFORM_DIR)" has no flake.nix — not a plateforme checkout)
endif
PAAS_OVERRIDE:=--override-input plateforme path:$(PLATFORM_DIR)
endif
# propagate to the paas script (terragrunt sources + nix refs)
export PLATFORM_DIR

# paas runs from the plateforme flake app — the wrapper keeps no script copy.
# Pin: the locked rev (flake.lock) once initialized; default branch before the
# first lock exists. PLATFORM_DIR = that checkout's working tree instead.
ifeq ($(strip $(PLATFORM_DIR)),)
PAAS_REF = $(shell test -f flake.lock && jq -r '"github:loic-roux-404/plateforme/" + .nodes.plateforme.locked.rev' flake.lock || echo github:loic-roux-404/plateforme)
else
PAAS_REF = git+file://$(PLATFORM_DIR)
endif
PAAS = nix --extra-experimental-features "nix-command flakes" run $(PAAS_REF)\#paas --

.PHONY: bootstrap update sync doctor build reset down tg login

bootstrap:
	@nix --extra-experimental-features "nix-command flakes" \
	build $(PAAS_OVERRIDE) .#darwinConfigurations.$(VARIANT).system \
	&& sudo ./result/sw/bin/darwin-rebuild switch $(PAAS_OVERRIDE) --flake .#$(VARIANT)

# Bump the pinned plateforme rev, then sync the golden-source templates
# (skeleton/) into this wrapper. Run only after a green `make bootstrap`
# built from the working-tree override — keep the pin last-known-good.
update:
	@nix --extra-experimental-features "nix-command flakes" flake update plateforme
	@$(MAKE) sync

# Refresh deployment assets from the LOCKED plateforme's skeleton/ template:
# terragrunt structure always; env.hcl only when absent (yours is operator
# data — drift is reported, never clobbered); state never touched. Also
# removes any legacy ./paas script copy (the flake app is the entrypoint).
# PLATFORM_DIR set = sync from that checkout's working tree instead.
sync:
	@$(PAAS) init "$$PWD"

# Deploy-side delegation into the paas flake app (same pin contract):
#   make build / make reset / make doctor / make login
#   make tg LAYER=cloud/local ARGS='apply -auto-approve'
build reset down:
	@$(PAAS) $@

tg:
	@$(PAAS) tg $(LAYER) $(ARGS)

login:
	@$(PAAS) login $(ENV)

# Your sops key + the deploy gates
doctor:
	@sops filestatus darwin.yaml
	@$(PAAS) doctor
