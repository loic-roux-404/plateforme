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
# propagate to ./paas (terragrunt sources + nix refs)
export PLATFORM_DIR

.PHONY: bootstrap bootstrap-contabo update sync doctor build reset down tg

bootstrap:
	@nix --extra-experimental-features "nix-command flakes" \
	build $(PAAS_OVERRIDE) .#darwinConfigurations.$(VARIANT).system \
	&& sudo ./result/sw/bin/darwin-rebuild switch $(PAAS_OVERRIDE) --flake .#$(VARIANT)

bootstrap-contabo:
	@VARIANT=builder-x86 $(MAKE) bootstrap

# Bump the pinned plateforme rev, then sync the golden-source templates
# (skeleton/) into this wrapper. Run only after a green `make bootstrap`
# built from the working-tree override — keep the pin last-known-good.
update:
	@nix --extra-experimental-features "nix-command flakes" flake update plateforme
	@$(MAKE) sync

# Refresh deployment assets from the LOCKED plateforme's skeleton/ template:
# paas script + terragrunt structure always; env.hcl only when absent (yours
# is operator data — drift is reported, never clobbered); state never touched.
# PLATFORM_DIR set = sync from that checkout's working tree instead.
sync:
ifneq ($(strip $(PLATFORM_DIR)),)
	@$(PLATFORM_DIR)/skeleton/paas init "$$PWD"
else
	@rev=$$(jq -r .nodes.plateforme.locked.rev flake.lock); \
	tpl=$$(nix --extra-experimental-features "nix-command flakes" build --no-link --print-out-paths \
	  "github:loic-roux-404/plateforme/$$rev#paasCli"); \
	"$$tpl/paas" init "$$PWD"
endif

# Deploy-side delegation into ./paas (same pin contract):
#   make build / make reset / make doctor
#   make tg LAYER=cloud/local ARGS='apply -auto-approve'
build reset down:
	@./paas $@

tg:
	@./paas tg $(LAYER) $(ARGS)

# Your sops key + the deploy gates
doctor:
	@sops filestatus darwin.yaml
	@./paas doctor
