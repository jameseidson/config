XDG_CONFIG_HOME ?= $(HOME)/.config

USER_ITEMS := $(filter-out user/code-server,$(wildcard user/*))
SYS_FILES  := $(shell find system -type f | sort)

.PHONY: install install-user install-code-server install-system

install: install-user install-system

install-user: install-code-server
	@mkdir -p "$(XDG_CONFIG_HOME)"
	@set -e; for src in $(USER_ITEMS); do \
		ln -sfn "$(CURDIR)/$$src" "$(XDG_CONFIG_HOME)/$$(basename "$$src")"; \
	done

install-code-server: .env
	@python3 scripts/inject_env.py .env user/code-server/config.yaml "$(XDG_CONFIG_HOME)/code-server/config.yaml"

install-system:
	@set -e; for src in $(SYS_FILES); do \
		dst="/$${src#system/}"; \
		case "$$dst" in \
			/etc/sudoers.d/*) sudo visudo -cf "$$src" && sudo install -Dm0440 "$$src" "$$dst" ;; \
			/usr/local/bin/*) sudo install -Dm0755 "$$src" "$$dst" ;; \
			*) sudo install -Dm0644 "$$src" "$$dst" ;; \
		esac; \
	done
	sudo systemctl daemon-reload
	sudo systemctl enable --now drm-sleep.service
	sudo systemctl restart drm-sleep.service
