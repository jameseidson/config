REPO_DIR := $(CURDIR)
SYS_DIR := $(REPO_DIR)/system
USER_DIR := $(REPO_DIR)/user
XDG_CONFIG_HOME ?= $(HOME)/.config

SYSTEM_CONFIGS := \
	etc/drm-sleep/config.toml \
	etc/ly/config.ini \
	etc/ly/blackhole-smooth-240x67.dur \
	etc/systemd/system/drm-sleep.service

SYSTEM_BINS := \
	usr/local/bin/drm-sleep \
	usr/local/bin/sleepnow

SUDOERS_REL := etc/sudoers.d/20-drm-sleep

.PHONY: install install-user install-system

install: install-user install-system

install-user:
	@mkdir -p "$(XDG_CONFIG_HOME)"
	@set -eu; \
	for src in "$(USER_DIR)"/*; do \
		[ -e "$$src" ] || continue; \
		name="$$(basename "$$src")"; \
		dst="$(XDG_CONFIG_HOME)/$$name"; \
		if [ -e "$$dst" ] && [ ! -L "$$dst" ]; then \
			echo "skip (real file/dir exists, remove or back up first): $$dst" >&2; \
			continue; \
		fi; \
		echo "link: $$dst -> $$src"; \
		ln -sfn "$$src" "$$dst"; \
	done

install-system:
	@set -eu; \
	for rel in $(SYSTEM_CONFIGS); do \
		src="$(SYS_DIR)/$$rel"; \
		if [ ! -f "$$src" ]; then echo "skip (missing): $$src" >&2; continue; fi; \
		echo "install (0644): /$$rel"; \
		sudo install -Dm0644 "$$src" "/$$rel"; \
	done; \
	for rel in $(SYSTEM_BINS); do \
		src="$(SYS_DIR)/$$rel"; \
		if [ ! -f "$$src" ]; then echo "skip (missing): $$src" >&2; continue; fi; \
		echo "install (0755): /$$rel"; \
		sudo install -Dm0755 "$$src" "/$$rel"; \
	done; \
	if [ -f "$(SYS_DIR)/$(SUDOERS_REL)" ]; then \
		echo "validate & install (0440): /$(SUDOERS_REL)"; \
		sudo visudo -cf "$(SYS_DIR)/$(SUDOERS_REL)"; \
		sudo install -Dm0440 "$(SYS_DIR)/$(SUDOERS_REL)" "/$(SUDOERS_REL)"; \
	fi
	@echo "reloading systemd and restarting drm-sleep.service"
	sudo systemctl daemon-reload
	sudo systemctl enable --now drm-sleep.service
	sudo systemctl restart drm-sleep.service
