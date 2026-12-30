# Default install directory
PREFIX ?= $(HOME)/.local
SHARE_DIR := $(PREFIX)/share/bash-libs
BASH_LIB_DIR ?= $(SHARE_DIR)
REPO_DIR := $(shell pwd)

# Use symlinks unless the user specifies otherwise
USE_SYMLINKS ?= 1

# Find all *.bash files in the lib dir
SCRIPTS := $(notdir $(wildcard lib/*.bash))
INSTALLED_SCRIPTS := $(addprefix $(BASH_LIB_DIR)/, $(SCRIPTS))

#### INSTALL TARGETS ####
ifeq ($(USE_SYMLINKS),1)
    INSTALL_CMD = ln -s $(realpath $<) $@ && echo "Linked $@ -> $(realpath $<)" || echo "Skipped linking $@ to $(realpath $<)"
else
    INSTALL_CMD = cp -n $< $@ && echo "Copied $(realpath $<) to $@" || echo "Error copying $(realpath $<)  to $@"
endif

.PHONY: install install-scripts

install: install-scripts

install-scripts: $(INSTALLED_SCRIPTS)
	@echo "Installed into $(BASH_LIB_DIR)."
ifeq ($(filter environment,$(origin BASH_LIB_DIR)),)
	@echo "Set BASH_LIB_DIR=$(BASH_LIB_DIR) in your environment."
endif

$(BASH_LIB_DIR)/%.bash: lib/%.bash | $(BASH_LIB_DIR)
	@$(INSTALL_CMD)

$(BASH_LIB_DIR):
	@mkdir -p $(BASH_LIB_DIR)

#### UNINSTALL TARGETS ####
.PHONY: uninstall uninstall-scripts

uninstall: uninstall-scripts

# Uninstall scripts only if they are symlinks pointing to the repo
uninstall-scripts:
	@for script in $(SCRIPTS); do \
		installed_script="$(BASH_LIB_DIR)/$$script"; \
		if [ "$(USE_SYMLINKS)" -eq 1 ]; then \
			if [ -L "$$installed_script" ]; then \
				link_target=$$(readlink "$$installed_script"); \
				if [ "$$link_target" = "$(REPO_DIR)/lib/$$script" ]; then \
					rm -f "$$installed_script"; \
					echo "Removed $$installed_script"; \
				else \
					echo "Skipped $$installed_script (symlink points elsewhere: $$link_target)"; \
				fi; \
			elif [ -e "$$installed_script" ]; then \
				echo "Skipped $$installed_script (not a symlink)"; \
			fi; \
		else \
			if [ -L "$$installed_script" ]; then \
				echo "Skipped $$installed_script (is a symlink, expected regular file)"; \
			elif [ -e "$$installed_script" ]; then \
				rm -f "$$installed_script"; \
				echo "Removed $$installed_script"; \
			fi; \
		fi; \
	done
